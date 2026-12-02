// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The Android video path: frames from the core go to `AMediaCodec`, which
//! decodes straight into the stream view's surface. Nothing is copied into
//! the JVM and nothing is drawn by the app: the system compositor shows the
//! decoder's buffers as they are.
//!
//! Two threads per stream. `video-in` owns the decoder's state (the Mac's
//! `decode` queue, `VideoDecoder.swift`): it waits for a keyframe after a
//! fresh decoder or an error, cuts the parameter sets into their own
//! codec-config buffer, and feeds each frame. `video-out` blocks on the
//! decoder's output and shows only the newest picture: an older one still
//! waiting is released unshown, so a burst after a stall never queues up on
//! screen (the Mac's "latest wins").
//!
//! The low-latency settings are asked for in three steps, because some
//! decoders refuse a key they don't know at `configure`: the standard
//! `low-latency` key (Android 11) with the vendor keys (Qualcomm, MediaTek,
//! HiSilicon, Exynos), then the standard key alone, then nothing.

use crate::{annexb, DecoderInfo};
use ndk::media::media_codec::{DequeuedInputBufferResult, DequeuedOutputBufferInfoResult, MediaCodec, MediaCodecDirection};
use ndk::media::media_format::MediaFormat;
use ndk::native_window::NativeWindow;
use remote_core::ffi::{RemoteClient, VideoFrame, VideoOutput};
use remote_core::msg::{Codec, Msg};
use std::collections::VecDeque;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// `BUFFER_FLAG_KEY_FRAME` and `BUFFER_FLAG_CODEC_CONFIG`.
const FLAG_KEY: u32 = 1;
const FLAG_CONFIG: u32 = 2;
/// At most one keyframe request per this long (the Mac's 500 ms).
const KEY_REQUEST_GAP: Duration = Duration::from_millis(500);
/// Frames fed with no picture out before asking for a keyframe. Decoders
/// hold one to three frames, so this is well past a normal pipeline.
const NO_PICTURE_LIMIT: u64 = 8;
/// How long `video-in` waits for a free input buffer before it calls the
/// decoder stuck and starts a new one.
const INPUT_WAIT: Duration = Duration::from_millis(100);
/// The largest frame an input buffer takes; a bigger one resets the decoder
/// with room for it.
const MAX_INPUT: i32 = 4 << 20;

enum Cmd {
    Frame(VideoFrame),
    Codec(Codec),
    Reconnected,
    Window(NativeWindow),
    Stop,
}

/// What both threads count, read by [`Decoder::info`].
#[derive(Default)]
struct Stats {
    name: Mutex<String>,
    low_latency: Mutex<String>,
    shown: AtomicU64,
    skipped: AtomicU64,
    errors: AtomicU64,
    decode_us: Mutex<VecDeque<u32>>,
}

/// Frames fed and not yet out: the presentation time we gave each one, its id
/// and when its last packet arrived (session clock, µs).
type InFlight = Mutex<VecDeque<(u64, u32, u64)>>;

pub struct Decoder {
    tx: mpsc::Sender<Cmd>,
    stats: Arc<Stats>,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Decoder {
    pub fn start(client: Arc<RemoteClient>, window: u64, name: String) -> Result<Arc<Decoder>, String> {
        let window = take_window(window).ok_or("no window")?;
        let stats = Arc::new(Stats::default());
        let (tx, rx) = mpsc::channel();
        let st = stats.clone();
        let thread = std::thread::Builder::new()
            .name("video-in".into())
            .spawn(move || Input::new(client, window, name, st).run(rx))
            .map_err(|e| e.to_string())?;
        Ok(Arc::new(Decoder { tx, stats, thread: Mutex::new(Some(thread)) }))
    }

    pub fn set_codec(&self, codec: Codec) {
        let _ = self.tx.send(Cmd::Codec(codec));
    }

    pub fn reconnected(&self) {
        let _ = self.tx.send(Cmd::Reconnected);
    }

    pub fn set_window(&self, window: u64) {
        if let Some(w) = take_window(window) {
            let _ = self.tx.send(Cmd::Window(w));
        }
    }

    pub fn info(&self) -> DecoderInfo {
        let s = &self.stats;
        let mut d: Vec<u32> = s.decode_us.lock().unwrap().iter().copied().collect();
        d.sort_unstable();
        DecoderInfo {
            name: s.name.lock().unwrap().clone(),
            low_latency: s.low_latency.lock().unwrap().clone(),
            frames_shown: s.shown.load(Ordering::Relaxed),
            frames_skipped: s.skipped.load(Ordering::Relaxed),
            decode_errors: s.errors.load(Ordering::Relaxed),
            decode_us_p50: d.get(d.len() / 2).copied().unwrap_or(0),
        }
    }

    /// Stops both threads and releases the decoder; returns once it has, so
    /// the surface can go.
    pub fn stop(&self) {
        let _ = self.tx.send(Cmd::Stop);
        if let Some(t) = self.thread.lock().unwrap().take() {
            let _ = t.join();
        }
    }
}

impl VideoOutput for Decoder {
    fn frame(&self, frame: VideoFrame) {
        let _ = self.tx.send(Cmd::Frame(frame));
    }

    /// The core already asks the host for a recovery frame; the next frame
    /// that arrives says whether it can be decoded.
    fn lost(&self, _frame_id: u32) {}
}

/// `window` is an `ANativeWindow*` with a reference we now own
/// (`NativeBridge.windowFromSurface`).
fn take_window(window: u64) -> Option<NativeWindow> {
    // SAFETY: the app passes a pointer from ANativeWindow_fromSurface, which
    // acquired a reference for us; NativeWindow releases it on drop.
    NonNull::new(window as usize as *mut _).map(|p| unsafe { NativeWindow::from_ptr(p) })
}

/// The decoder, shared by the two threads.
struct Shared(MediaCodec);
// SAFETY: AMediaCodec guards its own state; the standard way to drive it,
// and what MediaCodec's documentation describes, is input on one thread and
// output on another. Configure, start, stop and release happen on `video-in`
// only while `video-out` is not running.
unsafe impl Send for Shared {}
unsafe impl Sync for Shared {}

/// A running decoder and its output thread.
struct Running {
    codec: Arc<Shared>,
    mime: &'static str,
    stop: Arc<AtomicBool>,
    out: Option<JoinHandle<()>>,
}

impl Drop for Running {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.out.take() {
            let _ = t.join();
        }
        let _ = self.codec.0.stop();
    }
}

/// `video-in`'s state (the Mac's queue-confined state).
struct Input {
    client: Arc<RemoteClient>,
    window: NativeWindow,
    name: String,
    stats: Arc<Stats>,
    codec: Option<Codec>,
    dec: Option<Running>,
    in_flight: Arc<InFlight>,
    pts: u64,
    need_key: bool,
    last_key_request: Option<Instant>,
    fed_since_picture: u64,
    shown_at_feed: u64,
    max_input: i32,
}

impl Input {
    fn new(client: Arc<RemoteClient>, window: NativeWindow, name: String, stats: Arc<Stats>) -> Input {
        Input {
            client,
            window,
            name,
            stats,
            codec: None,
            dec: None,
            in_flight: Default::default(),
            pts: 0,
            need_key: true,
            last_key_request: None,
            fed_since_picture: 0,
            shown_at_feed: 0,
            max_input: MAX_INPUT,
        }
    }

    fn run(mut self, rx: mpsc::Receiver<Cmd>) {
        while let Ok(cmd) = rx.recv() {
            match cmd {
                Cmd::Frame(f) => self.decode(f),
                Cmd::Codec(c) => {
                    if self.codec != Some(c) {
                        self.dec = None;
                        self.need_key = true;
                    }
                    self.codec = Some(c);
                }
                Cmd::Reconnected => self.need_key = true,
                Cmd::Window(w) => {
                    // Switch the running decoder over when it can; otherwise a
                    // new one starts on the next keyframe.
                    if self.dec.as_ref().is_some_and(|d| d.codec.0.set_output_surface(&w).is_err()) {
                        self.reset();
                    }
                    self.window = w;
                }
                Cmd::Stop => break,
            }
        }
        self.dec = None;
    }

    fn request_keyframe(&mut self) {
        if self.last_key_request.is_none_or(|t| t.elapsed() >= KEY_REQUEST_GAP) {
            self.last_key_request = Some(Instant::now());
            self.client.send_control(Msg::KeyframeRequest);
        }
    }

    /// Drop the decoder after an error: a new one has no references, so it
    /// needs a keyframe, and asks for it now.
    fn reset(&mut self) {
        self.stats.errors.fetch_add(1, Ordering::Relaxed);
        self.dec = None;
        self.need_key = true;
        self.last_key_request = None;
        self.request_keyframe();
    }

    fn decode(&mut self, f: VideoFrame) {
        if !f.decodable {
            return;
        }
        if self.need_key && !f.keyframe {
            self.request_keyframe();
            return;
        }
        let codec = *self.codec.get_or_insert_with(|| annexb::sniff(&f.data));
        if self.dec.as_ref().is_none_or(|d| d.mime != annexb::mime(codec)) {
            self.dec = None;
            match self.open(codec) {
                Some(d) => self.dec = Some(d),
                None => return self.reset(),
            }
        }
        let (config, picture) = if f.keyframe { annexb::cut(&f.data, codec) } else { (Vec::new(), f.data.clone()) };
        if !config.is_empty() && !self.feed(&config, FLAG_CONFIG) {
            return self.reset();
        }
        self.pts += 1;
        self.in_flight.lock().unwrap().push_back((self.pts, f.frame_id, f.last_arrival_us));
        if !self.feed(&picture, if f.keyframe { FLAG_KEY } else { 0 }) {
            self.in_flight.lock().unwrap().pop_back();
            return self.reset();
        }
        self.need_key = false;

        // The watchdog: frames going in and no picture coming out.
        let shown = self.stats.shown.load(Ordering::Relaxed) + self.stats.skipped.load(Ordering::Relaxed);
        if shown != self.shown_at_feed {
            self.shown_at_feed = shown;
            self.fed_since_picture = 0;
        } else {
            self.fed_since_picture += 1;
            if self.fed_since_picture >= NO_PICTURE_LIMIT {
                tracing::info!("{} frames gave no picture: asking for a keyframe", self.fed_since_picture);
                self.fed_since_picture = 0;
                self.need_key = true;
                self.last_key_request = None;
                self.request_keyframe();
            }
        }
    }

    /// One input buffer: wait for a free one, copy, queue. False on an error
    /// or a decoder that stopped taking input.
    fn feed(&mut self, bytes: &[u8], flags: u32) -> bool {
        let Some(d) = &self.dec else { return false };
        let codec = &d.codec.0;
        let deadline = Instant::now() + INPUT_WAIT;
        loop {
            match codec.dequeue_input_buffer(Duration::from_millis(10)) {
                Ok(DequeuedInputBufferResult::Buffer(mut buf)) => {
                    let dst = buf.buffer_mut();
                    if dst.len() < bytes.len() {
                        tracing::warn!("frame of {} bytes, input buffer {}", bytes.len(), dst.len());
                        self.max_input = self.max_input.max(bytes.len() as i32 * 2);
                        // Hand the buffer back empty before the decoder goes.
                        let _ = codec.queue_input_buffer(buf, 0, 0, 0, 0);
                        return false;
                    }
                    for (d, s) in dst.iter_mut().zip(bytes) {
                        d.write(*s);
                    }
                    let pts = if flags == FLAG_CONFIG { 0 } else { self.pts };
                    return match codec.queue_input_buffer(buf, 0, bytes.len(), pts, flags) {
                        Ok(()) => true,
                        Err(e) => {
                            tracing::error!("queue input: {e:?}");
                            false
                        }
                    };
                }
                Ok(DequeuedInputBufferResult::TryAgainLater) if Instant::now() < deadline => continue,
                Ok(DequeuedInputBufferResult::TryAgainLater) => {
                    tracing::warn!("decoder took no input for {INPUT_WAIT:?}");
                    return false;
                }
                Err(e) => {
                    tracing::error!("dequeue input: {e:?}");
                    return false;
                }
            }
        }
    }

    /// A new decoder for `codec`, configured onto the window, with its
    /// output thread running.
    fn open(&mut self, codec: Codec) -> Option<Running> {
        let mime = annexb::mime(codec);
        let named = (!self.name.is_empty()).then(|| MediaCodec::from_codec_name(&self.name)).flatten();
        // The decoder the app picked may not take this codec (a mid-stream
        // switch to AV1): fall back to the system's default for it.
        let codec_matches = named.is_some() && self.name_takes(mime);
        let mc = if codec_matches { named } else { MediaCodec::from_decoder_type(mime) };
        let Some(mc) = mc else {
            tracing::error!("no decoder for {mime}");
            return None;
        };
        let mut accepted = None;
        for (step, keys) in [(0, "low-latency, vendor"), (1, "low-latency"), (2, "")] {
            let format = self.format(mime, step);
            match mc.configure(&format, Some(&self.window), MediaCodecDirection::Decoder) {
                Ok(()) => {
                    accepted = Some(keys);
                    break;
                }
                Err(e) => tracing::info!("configure with [{keys}] refused: {e:?}"),
            }
        }
        let accepted = accepted?;
        if let Err(e) = mc.start() {
            tracing::error!("start: {e:?}");
            return None;
        }
        let name = mc.name().unwrap_or_default();
        tracing::info!("decoding {mime} with {name}, low latency: [{accepted}]");
        *self.stats.name.lock().unwrap() = name;
        *self.stats.low_latency.lock().unwrap() = accepted.into();

        let codec = Arc::new(Shared(mc));
        let stop = Arc::new(AtomicBool::new(false));
        let out = Output { codec: codec.clone(), stop: stop.clone(), client: self.client.clone(), stats: self.stats.clone(), in_flight: self.in_flight.clone() };
        self.in_flight.lock().unwrap().clear();
        let out = std::thread::Builder::new().name("video-out".into()).spawn(move || out.run()).ok()?;
        Some(Running { codec, mime, stop, out: Some(out) })
    }

    /// Whether the app's decoder is for `mime`: its names carry the codec
    /// ("c2.qti.hevc.decoder", "OMX.MTK.VIDEO.DECODER.AVC").
    fn name_takes(&self, mime: &str) -> bool {
        let n = self.name.to_ascii_lowercase();
        match mime {
            "video/hevc" => n.contains("hevc") || n.contains("h265"),
            "video/avc" => n.contains("avc") || n.contains("h264"),
            "video/av01" => n.contains("av1") || n.contains("av01"),
            _ => false,
        }
    }

    fn format(&self, mime: &str, step: u8) -> MediaFormat {
        let mut f = MediaFormat::new();
        f.set_str("mime", mime);
        // The real size comes with the parameter sets; these only have to be valid.
        f.set_i32("width", 1920);
        f.set_i32("height", 1080);
        f.set_i32("max-input-size", self.max_input);
        if step < 2 {
            f.set_i32("low-latency", 1);
            f.set_i32("priority", 0);
        }
        if step == 0 {
            f.set_i32("operating-rate", i16::MAX as i32);
            f.set_i32("vendor.qti-ext-dec-low-latency.enable", 1);
            f.set_i32("vendor.qti-ext-dec-picture-order.enable", 1);
            f.set_i32("vendor.low-latency.enable", 1);
            f.set_i32("vendor.hisi-ext-low-latency-video-dec.video-scene-for-low-latency-req", 1);
            f.set_i32("vendor.hisi-ext-low-latency-video-dec.video-scene-for-low-latency-rdy", -1);
            f.set_i32("vendor.rtc-ext-dec-low-latency.enable", 1);
        }
        f
    }
}

/// `video-out`: newest picture to the screen, receiver reports to the host.
struct Output {
    codec: Arc<Shared>,
    stop: Arc<AtomicBool>,
    client: Arc<RemoteClient>,
    stats: Arc<Stats>,
    in_flight: Arc<InFlight>,
}

impl Output {
    fn run(self) {
        let codec = &self.codec.0;
        while !self.stop.load(Ordering::Relaxed) {
            let mut newest = match codec.dequeue_output_buffer(Duration::from_millis(20)) {
                Ok(DequeuedOutputBufferInfoResult::Buffer(b)) => b,
                Ok(_) => continue,
                Err(e) => {
                    // video-in sees the same error on its next frame and resets.
                    tracing::error!("dequeue output: {e:?}");
                    std::thread::sleep(Duration::from_millis(5));
                    continue;
                }
            };
            // Anything already decoded behind it is newer: show only the last.
            loop {
                match codec.dequeue_output_buffer(Duration::ZERO) {
                    Ok(DequeuedOutputBufferInfoResult::Buffer(b)) => {
                        let _ = codec.release_output_buffer(std::mem::replace(&mut newest, b), false);
                        self.stats.skipped.fetch_add(1, Ordering::Relaxed);
                    }
                    Ok(DequeuedOutputBufferInfoResult::TryAgainLater) | Err(_) => break,
                    Ok(_) => continue,
                }
            }
            let pts = newest.info().presentation_time_us() as u64;
            let ready = self.client.session_clock_us();
            if codec.release_output_buffer(newest, true).is_err() {
                continue;
            }
            self.stats.shown.fetch_add(1, Ordering::Relaxed);
            self.report(pts, ready);
        }
    }

    /// The receiver report for the picture with presentation time `pts`:
    /// decode is last packet → decoded. When it reaches the screen isn't
    /// known here yet (that needs Android 13's frame timelines), so present
    /// is reported as 0.
    fn report(&self, pts: u64, ready: Option<u64>) {
        let mut found = None;
        {
            let mut q = self.in_flight.lock().unwrap();
            while let Some(&(p, id, arrival)) = q.front() {
                if p > pts {
                    break;
                }
                q.pop_front();
                if p == pts {
                    found = Some((id, arrival));
                }
            }
        }
        let (Some((id, arrival)), Some(ready)) = (found, ready) else { return };
        let decode_us = ready.saturating_sub(arrival).min(u32::MAX as u64) as u32;
        self.client.send_receiver_report(id, decode_us, 0);
        let mut d = self.stats.decode_us.lock().unwrap();
        if d.len() >= 120 {
            d.pop_front();
        }
        d.push_back(decode_us);
    }
}
