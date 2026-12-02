// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The media loop for one display: capture on its own thread,
//! encode on the media thread, frames to core.
//!
//! - **Frames only on damage**, at most one per frame interval; damage that comes while
//!   a frame is encoding is merged into the next (the latest picture wins).
//! - **The rate** is core's congestion-controlled budget (`LinkStatus::budget`), read
//!   before every frame. An encoder that can't change its rate per frame is re-opened
//!   on a lasting change (`policy::RateFollower`).
//! - **One high-quality refresh** 150 ms after the last change (`policy::Refresh`): the
//!   same picture again, with the rest of the frame interval's budget when the encoder
//!   takes per-frame rates. None in game mode (`Msg::GameMode`).
//! - **Keyframes** on the client's request and core's reference hints (none of the
//!   encoders can predict from an older frame, so a hint is a keyframe), coalesced by
//!   `policy::KeyframeGate`: at most one per gap (the RTT plus 4 frames, 250 ms at most), stale losses dropped (
//!   review). Also, ungated, for a new encoder and the end of a secure screen. No QP
//!   maps, no split frames.
//! - **The pointer** goes on the cursor channel in stream pixels; shapes once per hash.
//! - **Secure screens**: `Msg::SecureScreen(true)` and no frames until it goes.

use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use anyhow::Result;
use remote_core::alloc::{FrameOpts, RefHint};
use remote_core::connect::Host;
use remote_core::msg::{self, Codec, CursorImage, Msg};
use remote_core::session::OutgoingFrame;

use crate::backend::{Backend, CursorShape, Display, EncodedFrame, Encoder, EncoderConfig, Picture, Rect};
use crate::policy::{KeyframeGate, RateFollower, Refresh, keyframe_gap};

/// The encoder's rate until core has a budget (core's controller starts at 8 Mbps).
pub const START_BPS: u64 = 8_000_000;
const MIN_BPS: u64 = 300_000;
/// The wait before an encoder that wouldn't open is opened once more.
const REOPEN_RETRY: Duration = Duration::from_millis(250);

/// What the stream is: one display, at a size and rate, in a codec.
#[derive(Clone, Debug, PartialEq)]
pub struct StreamSetup {
    pub display: Display,
    /// The encoded size (the display's, or smaller to fit the client's window).
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub codec: Codec,
}

/// Frame classes in the frame meta (host/src/media/wire.rs, client-linux's proto.rs).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Class {
    Passive = 0,
    Interactive = 1,
    Refine = 2,
}

/// Per-second numbers for `Msg::Stats` and the log.
#[derive(Default, Debug)]
pub struct Acc {
    pub frames: u32,
    pub keyframes: u32,
    pub refreshes: u32,
    pub bytes: u64,
    pub capture_us: Vec<u32>,
    pub convert_us: Vec<u32>,
    pub encode_us: Vec<u32>,
    pub encoder: String,
}

/// What the media thread tells the session.
pub enum MediaEvent {
    /// The encoder couldn't be opened or failed for good.
    Failed(String),
    /// A secure screen came up (true) or went away (false).
    Secure(bool),
    /// The person at this computer stopped sharing (`backend::SharingEnded`).
    Ended,
    /// No encoder of the stream's codec would open, so the stream went on in this one
    /// (software H.264); the client has the new `Format`.
    CodecFallback(Codec),
    /// The host's cursor was shown (true) or hidden (false), for the game mouse (`policy::AutoLock`).
    PointerVisible(bool),
}

enum In {
    Update(crate::backend::CaptureUpdate),
    CaptureFailed(String),
    /// Sharing was stopped at the computer: the capture won't come back.
    Ended,
    /// The client asked for a keyframe.
    Keyframe,
    /// Core's reference hint.
    Hint(RefHint),
    /// The link's smoothed round trip: sets the keyframe gate's gap.
    Rtt(Duration),
    /// The client gave up on this frame (`FRAME_LOST`).
    Lost(u32),
    /// The client's window changed: encode at this size from now on (a new encoder).
    Resize(u32, u32),
    /// Answered once everything sent before it is done.
    Barrier(mpsc::Sender<()>),
    /// Phase alignment (`Media::postpone`): the next frame goes this much later, and the ones after keep the shift.
    Postpone(Duration),
    /// Game mode (`Msg::GameMode`): no refresh of a still picture.
    Game(bool),
    Stop,
}

pub struct Media {
    tx: mpsc::Sender<In>,
    stop: Arc<AtomicBool>,
    threads: Vec<JoinHandle<()>>,
    pub acc: Arc<Mutex<Acc>>,
    /// The stream now; the loop updates it when a resize takes effect.
    setup: Arc<Mutex<StreamSetup>>,
}

impl Media {
    pub fn start(
        backend: Arc<dyn Backend>,
        host: Host,
        setup: StreamSetup,
        events: Arc<dyn Fn(MediaEvent) + Send + Sync>,
    ) -> Result<Media> {
        let (tx, rx) = mpsc::channel();
        let stop = Arc::new(AtomicBool::new(false));
        let acc = Arc::new(Mutex::new(Acc::default()));
        let shared = Arc::new(Mutex::new(setup.clone()));
        let capture = {
            let (backend, tx, stop, id) = (backend.clone(), tx.clone(), stop.clone(), setup.display.info.id);
            let fps = setup.fps;
            std::thread::Builder::new().name("capture".into()).spawn(move || capture_loop(backend, id, fps, tx, stop))?
        };
        let media = {
            let (acc, setup, stop, shared) = (acc.clone(), setup.clone(), stop.clone(), shared.clone());
            std::thread::Builder::new().name("media".into()).spawn(move || {
                let mut m = Loop::new(backend, host, setup, shared, acc, stop, events.clone());
                if let Err(e) = m.run(rx) {
                    eprintln!("sodium-remote-host: media: {e:#}");
                    events(MediaEvent::Failed(format!("{e:#}")));
                }
            })?
        };
        Ok(Media { tx, stop, threads: vec![capture, media], acc, setup: shared })
    }

    /// The client asked for a keyframe (`Msg::KeyframeRequest`).
    pub fn request_keyframe(&self) {
        let _ = self.tx.send(In::Keyframe);
    }

    /// The stream's setup now.
    pub fn setup(&self) -> StreamSetup {
        self.setup.lock().unwrap().clone()
    }

    /// Shifts the frame cadence later by `d` (a capture period of a display faster than the stream): the session's
    /// phase alignment, from the client's vsync reports.
    pub fn postpone(&self, d: Duration) {
        let _ = self.tx.send(In::Postpone(d));
    }

    /// Game mode on or off (`Msg::GameMode`): while on, no high-quality refresh after the picture stops changing, so
    /// the link carries only fresh frames.
    pub fn set_game(&self, on: bool) {
        let _ = self.tx.send(In::Game(on));
    }

    /// Encode at another size, on the same capture: a new encoder, a new `Format` and a keyframe.
    pub fn resize(&self, width: u32, height: u32) {
        let _ = self.tx.send(In::Resize(width, height));
    }

    /// Waits (at most `timeout`) until the media loop has done what it was asked so far, a
    /// `resize` (a new encoder) included: a display mode change must not overlap an encoder
    /// being opened (QSV then fails its set-up). False: it timed out or the loop is gone.
    pub fn settle(&self, timeout: Duration) -> bool {
        let (tx, rx) = mpsc::channel();
        self.tx.send(In::Barrier(tx)).is_ok() && rx.recv_timeout(timeout).is_ok()
    }

    /// Core's hint that the client lost frames (`LinkStatus::ref_hint`).
    pub fn ref_hint(&self, hint: RefHint) {
        let _ = self.tx.send(In::Hint(hint));
    }

    /// The client gave up on this frame: a keyframe is due unless a later keyframe already replaced it.
    pub fn frame_lost(&self, frame_id: u32) {
        let _ = self.tx.send(In::Lost(frame_id));
    }

    /// The link's smoothed round trip (about once a second).
    pub fn set_rtt(&self, rtt: Duration) {
        let _ = self.tx.send(In::Rtt(rtt));
    }

    pub fn stop(mut self) {
        self.stop.store(true, Ordering::Relaxed);
        let _ = self.tx.send(In::Stop);
        for t in self.threads.drain(..) {
            let _ = t.join();
        }
    }
}

fn capture_loop(backend: Arc<dyn Backend>, display: u32, fps: u32, tx: mpsc::Sender<In>, stop: Arc<AtomicBool>) {
    while !stop.load(Ordering::Relaxed) {
        let mut cap = match backend.open_capture(display, fps) {
            Ok(c) => c,
            Err(e) if e.is::<crate::backend::SharingEnded>() => {
                let _ = tx.send(In::Ended);
                return;
            }
            Err(e) => {
                let _ = tx.send(In::CaptureFailed(format!("{e:#}")));
                std::thread::sleep(Duration::from_millis(500));
                continue;
            }
        };
        while !stop.load(Ordering::Relaxed) {
            match cap.next(Duration::from_millis(50)) {
                Ok(u) => {
                    let empty = u.frame.is_none() && u.pointer.is_none() && u.shape.is_none() && u.secure.is_none();
                    if !empty && tx.send(In::Update(u)).is_err() {
                        return;
                    }
                }
                Err(e) if e.is::<crate::backend::SharingEnded>() => {
                    let _ = tx.send(In::Ended);
                    return;
                }
                Err(e) => {
                    let _ = tx.send(In::CaptureFailed(format!("{e:#}")));
                    std::thread::sleep(Duration::from_millis(250));
                    break;
                }
            }
        }
    }
}

struct Loop {
    backend: Arc<dyn Backend>,
    host: Host,
    setup: StreamSetup,
    shared: Arc<Mutex<StreamSetup>>,
    acc: Arc<Mutex<Acc>>,
    stop: Arc<AtomicBool>,
    events: Arc<dyn Fn(MediaEvent) + Send + Sync>,
    encoder: Option<Box<dyn Encoder>>,
    follower: RateFollower,
    picture: Option<Arc<dyn Picture>>,
    captured_at: Option<Instant>,
    damage: Vec<Rect>,
    full: bool,
    dirty: bool,
    /// A keyframe the stream needs (its start, a new encoder, a secure screen's end).
    want_key: bool,
    /// Keyframes the client or core asked for, coalesced.
    gate: KeyframeGate,
    secure: bool,
    refresh: Refresh,
    /// Game mode: the refresh is skipped.
    game: bool,
    last_sent: Option<Instant>,
    /// When the last frame sent was captured: the cadence counts from captures, not sends, so a capture display
    /// faster than the stream gives every n-th capture whatever the encode took (`due`).
    last_cap_sent: Option<Instant>,
    /// The output rate over about the last second: (window start, bytes in it, the last full window's bit/s).
    out_rate: (Option<Instant>, u64, u64),
    pointer: Option<crate::backend::PointerState>,
    shape: u64,
    /// The last pointer shape, in display pixels: sent again at a new stream size.
    last_shape: Option<CursorShape>,
    capture_error: Option<String>,
}

impl Loop {
    fn new(
        backend: Arc<dyn Backend>,
        host: Host,
        setup: StreamSetup,
        shared: Arc<Mutex<StreamSetup>>,
        acc: Arc<Mutex<Acc>>,
        stop: Arc<AtomicBool>,
        events: Arc<dyn Fn(MediaEvent) + Send + Sync>,
    ) -> Loop {
        Loop {
            backend,
            host,
            setup,
            shared,
            acc,
            stop,
            events,
            encoder: None,
            follower: RateFollower::new(START_BPS),
            picture: None,
            captured_at: None,
            damage: vec![],
            full: true,
            dirty: false,
            want_key: true,
            gate: KeyframeGate::default(),
            secure: false,
            game: false,
            refresh: Refresh::default(),
            last_sent: None,
            last_cap_sent: None,
            out_rate: (None, 0, 0),
            pointer: None,
            shape: 0,
            last_shape: None,
            capture_error: None,
        }
    }

    fn interval(&self) -> Duration {
        Duration::from_secs_f64(1.0 / self.setup.fps.max(1) as f64)
    }

    /// How early a frame may go before its interval is up. Captures come at the display's refresh, a hair before or
    /// after the stream's interval since the last send; without slack a capture just early waited for the next one
    /// (8 ms on average at 60 Hz, "capture → converted" on the client's stats).
    /// The encoder's output, bit/s, over the last full second (0 before the first).
    fn out_bps(&mut self, now: Instant) -> u64 {
        let (start, bytes, last) = self.out_rate;
        match start {
            Some(t) if now.duration_since(t) >= Duration::from_secs(1) => {
                let bps = bytes * 8 * 1000 / now.duration_since(t).as_millis().max(1) as u64;
                self.out_rate = (Some(now), 0, bps);
                bps
            }
            None => {
                self.out_rate = (Some(now), 0, 0);
                last
            }
            _ => last,
        }
    }

    fn slack(&self) -> Duration {
        self.interval() / 5
    }

    /// The newest picture may go: captured at least an interval (less the slack) after the last one sent, or nothing
    /// sent for two intervals (a capture that came late).
    fn due(&self, now: Instant) -> bool {
        let by_capture = match (self.last_cap_sent, self.captured_at) {
            (Some(last), Some(cap)) => cap + self.slack() >= last + self.interval(),
            _ => true,
        };
        by_capture || self.last_sent.is_none_or(|t| now >= t + 2 * self.interval())
    }

    fn target_bps(&self) -> u64 {
        self.host.link_status().map(|l| l.budget.encoder_bps).filter(|&b| b > 0).unwrap_or(START_BPS).max(MIN_BPS)
    }

    /// A new encoder for the stream. A failure is no reason to end the session: once more
    /// (the GPU may have been busy with something else, a display change say), then the
    /// software H.264 encoder for the rest of the session ([`Loop::fall_back`]).
    fn open_encoder(&mut self, bps: u64) -> Result<()> {
        self.encoder = None;
        let first = match self.try_open(bps) {
            Ok(()) => return Ok(()),
            Err(e) => e,
        };
        eprintln!("sodium-remote-host: encoder: {first:#}; trying again");
        std::thread::sleep(REOPEN_RETRY);
        match self.try_open(bps) {
            Ok(()) => Ok(()),
            Err(e) => self.fall_back(bps, e),
        }
    }

    /// The stream in H.264 (the next encoder: for HEVC, the H.264 ones, software last), told to
    /// the client in a new `Format`. `why` is returned when that doesn't open either.
    fn fall_back(&mut self, bps: u64, why: anyhow::Error) -> Result<()> {
        if self.setup.codec == Codec::H264 {
            return Err(why);
        }
        eprintln!("sodium-remote-host: encoder: {why:#}; using H.264 for this session");
        let hevc = self.setup.codec;
        self.setup.codec = Codec::H264;
        match self.try_open(bps) {
            Ok(()) => {
                *self.shared.lock().unwrap() = self.setup.clone();
                self.host.send(&Msg::Format(stream_format(&self.setup)));
                (self.events)(MediaEvent::CodecFallback(Codec::H264));
                Ok(())
            }
            Err(_) => {
                self.setup.codec = hevc;
                Err(why)
            }
        }
    }

    /// An encode error is no reason to end the session either. HEVC goes to H.264 for the rest of the
    /// session at once (a hardware HEVC encoder that failed once fails again: `hevc_qsv`'s empty frames);
    /// H.264 gets a new encoder. Then that encoder's keyframe of the same picture, once more with a new
    /// encoder if it fails too; after that the error ends the stream.
    fn recover(&mut self, pic: &dyn Picture, bps: u64, e: anyhow::Error) -> Result<EncodedFrame> {
        if self.setup.codec == Codec::H264 {
            eprintln!("sodium-remote-host: encode: {e:#}; opening the encoder again");
            self.open_encoder(bps)?;
        } else {
            eprintln!("sodium-remote-host: encode: {e:#}");
            self.encoder = None;
            self.fall_back(bps, e)?;
        }
        match self.encoder.as_mut().expect("encoder").encode(pic, true, bps) {
            Ok(f) => Ok(f),
            Err(e) => {
                eprintln!("sodium-remote-host: encode: {e:#}; opening the encoder again");
                self.open_encoder(bps)?;
                self.encoder.as_mut().expect("encoder").encode(pic, true, bps)
            }
        }
    }

    fn try_open(&mut self, bps: u64) -> Result<()> {
        let cfg = EncoderConfig {
            codec: self.setup.codec,
            width: self.setup.width,
            height: self.setup.height,
            fps: self.setup.fps,
            bitrate_bps: bps,
        };
        let e = self.backend.open_encoder(&cfg)?;
        eprintln!(
            "sodium-remote-host: encoding {:?} {}x{} at {} fps with {} ({} kbit/s{})",
            e.codec(),
            cfg.width,
            cfg.height,
            cfg.fps,
            e.name(),
            bps / 1000,
            if e.dynamic_rate() { ", per-frame rate" } else { "" }
        );
        self.acc.lock().unwrap().encoder = e.name().to_string();
        if self.follower.current != bps {
            // Not the follower's own re-open (which keeps what it knows of the cuts behind it).
            self.follower = RateFollower::new(bps);
        }
        self.encoder = Some(e);
        self.want_key = true;
        Ok(())
    }

    fn run(&mut self, rx: mpsc::Receiver<In>) -> Result<()> {
        let bps = self.target_bps();
        self.open_encoder(bps)?;
        while !self.stop.load(Ordering::Relaxed) {
            let now = Instant::now();
            // Frames go at captures (`due`); the timer is only the fallback for a capture that never comes.
            let next_frame = self.last_sent.map_or(now, |t| t + 2 * self.interval());
            let deadline = if self.dirty || self.want_key {
                Some(next_frame)
            } else {
                // A requested keyframe waits for the gate (and the frame clock).
                let key = self.gate.due().map(|d| d.max(next_frame));
                let refresh = if self.game { None } else { self.refresh.due() };
                [key, refresh].into_iter().flatten().min()
            };
            let wait = deadline.map_or(Duration::from_millis(100), |d| d.saturating_duration_since(now));
            let first = match rx.recv_timeout(wait) {
                Ok(m) => Some(m),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => break,
            };
            let mut pending: Vec<In> = first.into_iter().collect();
            pending.extend(rx.try_iter());
            for m in pending {
                match m {
                    In::Stop => return Ok(()),
                    In::Ended => {
                        eprintln!("sodium-remote-host: sharing was stopped at this computer");
                        (self.events)(MediaEvent::Ended);
                        return Ok(());
                    }
                    In::Keyframe | In::Hint(RefHint::Keyframe) => self.gate.request(),
                    In::Hint(RefHint::Reference(acked)) => self.gate.lost_after(acked),
                    In::Lost(id) => self.gate.lost_frame(id),
                    In::Rtt(rtt) => self.gate.set_gap(keyframe_gap(rtt, self.interval())),
                    In::CaptureFailed(e) => {
                        if self.capture_error.as_deref() != Some(&e) {
                            eprintln!("sodium-remote-host: capture: {e}");
                            self.capture_error = Some(e);
                        }
                    }
                    In::Resize(w, h) => self.resize(w, h)?,
                    In::Barrier(done) => {
                        let _ = done.send(());
                    }
                    In::Postpone(d) => self.last_cap_sent = self.last_cap_sent.map(|t| t + d),
                    In::Game(on) => self.game = on,
                    In::Update(u) => self.merge(u),
                }
            }
            if self.secure || self.picture.is_none() {
                continue;
            }
            let now = Instant::now();
            let due = self.due(now);
            if (self.dirty || self.want_key || self.gate.ready(now)) && due {
                let critical = self.host.link_status().is_some_and(|l| l.budget.latency_critical);
                self.send(if critical { Class::Interactive } else { Class::Passive })?;
            } else if !self.game && !self.dirty && self.refresh.take(now) {
                self.send(Class::Refine)?;
            }
        }
        Ok(())
    }

    /// A new stream size on the same capture: the setup, then `Format`, then a new encoder
    /// whose first frame is a keyframe of the latest picture at the new size.
    fn resize(&mut self, width: u32, height: u32) -> Result<()> {
        if (width, height) == (self.setup.width, self.setup.height) {
            return Ok(());
        }
        self.setup.width = width;
        self.setup.height = height;
        *self.shared.lock().unwrap() = self.setup.clone();
        eprintln!("sodium-remote-host: stream now {width}x{height}");
        self.host.send(&Msg::Format(stream_format(&self.setup)));
        let bps = self.target_bps();
        self.open_encoder(bps)?;
        self.full = true;
        self.dirty = self.picture.is_some();
        if let Some(s) = self.last_shape.clone() {
            self.send_shape(s);
        } else {
            self.send_pointer();
        }
        Ok(())
    }

    fn merge(&mut self, u: crate::backend::CaptureUpdate) {
        self.capture_error = None;
        if let Some(on) = u.secure
            && on != self.secure
        {
            eprintln!("sodium-remote-host: secure screen {}", if on { "up" } else { "gone" });
            self.secure = on;
            self.host.send(&Msg::SecureScreen(on));
            (self.events)(MediaEvent::Secure(on));
            if !on {
                self.want_key = true;
            }
        }
        if let Some((pic, rects)) = u.frame {
            if rects.is_empty() {
                self.full = true;
            } else {
                self.damage.extend(rects);
            }
            self.picture = Some(pic);
            self.captured_at = u.at.or(Some(Instant::now()));
            self.dirty = true;
        }
        if let Some(p) = u.pointer {
            if self.pointer.is_none_or(|old| old.visible != p.visible) {
                (self.events)(MediaEvent::PointerVisible(p.visible));
            }
            self.pointer = Some(p);
        }
        match u.shape {
            Some(s) => self.send_shape(s), // and the position, under the new hash
            None if u.pointer.is_some() => self.send_pointer(),
            None => {}
        }
    }

    /// Display pixels → stream pixels.
    fn scale(&self) -> (f64, f64) {
        let i = &self.setup.display.info;
        (self.setup.width as f64 / i.width.max(1) as f64, self.setup.height as f64 / i.height.max(1) as f64)
    }

    fn send_pointer(&self) {
        let Some(p) = self.pointer else { return };
        let (sx, sy) = self.scale();
        self.host.send_cursor_position((p.x as f64 * sx) as f32, (p.y as f64 * sy) as f32, p.visible, self.shape);
    }

    fn send_shape(&mut self, s: CursorShape) {
        self.last_shape = Some(s.clone());
        let (sx, sy) = self.scale();
        let image = if (sx - 1.0).abs() < 1e-6 && (sy - 1.0).abs() < 1e-6 {
            CursorImage { width: s.width, height: s.height, hot_x: s.hot_x, hot_y: s.hot_y, scale: 1.0, pixels: s.pixels }
        } else {
            scale_cursor(&s, sx, sy)
        };
        let image = CursorImage { scale: self.setup.display.info.scale, ..image };
        let mut h = DefaultHasher::new();
        (image.width, image.height, image.hot_x, image.hot_y, &image.pixels).hash(&mut h);
        self.shape = h.finish();
        self.host.send_cursor_shape(self.shape, image);
        self.send_pointer();
    }

    fn send(&mut self, class: Class) -> Result<()> {
        let Some(pic) = self.picture.clone() else { return Ok(()) };
        let now = Instant::now();
        let target = self.target_bps();
        let dynamic = self.encoder.as_ref().is_some_and(|e| e.dynamic_rate());
        let used = self.out_bps(now);
        if !dynamic && self.follower.reopen(target, used, now) {
            eprintln!("sodium-remote-host: core's target is now {} kbit/s: a new encoder at that rate", target / 1000);
            self.open_encoder(target)?;
        }
        let mut bps = if dynamic { target } else { self.follower.current };
        if class == Class::Refine && dynamic {
            // The refresh may use what is left of the frame interval, up to 3 frames' worth.
            let rest = self.host.link_status().map_or(0, |l| l.budget.interval_remaining_bytes as u64 * 8 * self.setup.fps as u64);
            bps = rest.clamp(target, target * 3);
        }
        let keyframe = self.want_key || self.gate.ready(now);
        let t_start = Instant::now();
        let enc = self.encoder.as_mut().expect("encoder");
        let f = match enc.encode(pic.as_ref(), keyframe, bps) {
            Ok(f) => f,
            Err(e) => self.recover(pic.as_ref(), target, e)?,
        };
        let t_encoded = Instant::now();
        self.last_sent = Some(now);
        self.last_cap_sent = self.captured_at.or(Some(now));
        if class != Class::Refine {
            self.refresh.changed(now);
        }
        if f.data.is_empty() {
            return Ok(());
        }
        let meta = self.meta(class, t_start, t_encoded, &f);
        let bytes = f.data.len();
        self.out_rate.1 += bytes as u64;
        let keyframe = f.keyframe;
        let id = self.host.send_video_with(OutgoingFrame { data: f.data, keyframe, meta }, FrameOpts::default());
        if keyframe {
            self.want_key = false;
            self.gate.sent(id, now);
        }
        self.dirty = false;
        self.full = false;
        self.damage.clear();
        let mut a = self.acc.lock().unwrap();
        a.frames += 1;
        a.keyframes += keyframe as u32;
        a.refreshes += (class == Class::Refine) as u32;
        a.bytes += bytes as u64;
        if let Some(c) = self.captured_at {
            a.capture_us.push(t_start.saturating_duration_since(c).as_micros() as u32);
        }
        a.convert_us.push(f.convert_us);
        a.encode_us.push(f.encode_us);
        Ok(())
    }

    /// `OutgoingFrame.meta`: host media's v1 (`u8 1 | u8 class | u16 n | n × (u16 x, y, w,
    /// h)`, stream pixels, more than 32 rects as their bounding box), then TLV record 1:
    /// the host's stamps (rendered = captured, captured, converted, encoded; µs on the
    /// session clock), as remoted sends them.
    fn meta(&self, class: Class, t_start: Instant, t_encoded: Instant, f: &crate::backend::EncodedFrame) -> Vec<u8> {
        let (sx, sy) = self.scale();
        let (w, h) = (self.setup.width as i32, self.setup.height as i32);
        let mut rects: Vec<(i32, i32, i32, i32)> = if self.full || class == Class::Refine {
            vec![(0, 0, w, h)]
        } else {
            self.damage
                .iter()
                .filter_map(|r| {
                    let x0 = ((r.x as f64 * sx).floor() as i32).clamp(0, w);
                    let y0 = ((r.y as f64 * sy).floor() as i32).clamp(0, h);
                    let x1 = (((r.x + r.w) as f64 * sx).ceil() as i32).clamp(0, w);
                    let y1 = (((r.y + r.h) as f64 * sy).ceil() as i32).clamp(0, h);
                    (x1 > x0 && y1 > y0).then_some((x0, y0, x1 - x0, y1 - y0))
                })
                .collect()
        };
        if rects.len() > 32 {
            let x0 = rects.iter().map(|r| r.0).min().unwrap();
            let y0 = rects.iter().map(|r| r.1).min().unwrap();
            let x1 = rects.iter().map(|r| r.0 + r.2).max().unwrap();
            let y1 = rects.iter().map(|r| r.1 + r.3).max().unwrap();
            rects = vec![(x0, y0, x1 - x0, y1 - y0)];
        }
        let mut b = Vec::with_capacity(4 + rects.len() * 8 + 35);
        b.push(1);
        b.push(class as u8);
        b.extend_from_slice(&(rects.len() as u16).to_be_bytes());
        for (x, y, w, h) in rects {
            for v in [x, y, w, h] {
                b.extend_from_slice(&(v as u16).to_be_bytes());
            }
        }
        if let Some(epoch) = self.host.session_epoch() {
            let us = |t: Instant| t.saturating_duration_since(epoch).as_micros() as u64;
            let captured = self.captured_at.unwrap_or(t_start);
            let converted = t_start + Duration::from_micros(f.convert_us as u64);
            b.push(1);
            b.extend_from_slice(&32u16.to_be_bytes());
            for t in [captured, captured, converted, t_encoded] {
                b.extend_from_slice(&us(t).to_be_bytes());
            }
        }
        b
    }
}

/// A cursor image scaled with the stream (nearest neighbour).
fn scale_cursor(s: &CursorShape, sx: f64, sy: f64) -> CursorImage {
    let w = ((s.width as f64 * sx).round() as u32).max(1);
    let h = ((s.height as f64 * sy).round() as u32).max(1);
    let mut pixels = vec![0u8; (w * h * 4) as usize];
    for y in 0..h {
        let src_y = ((y as f64 / sy) as u32).min(s.height - 1);
        for x in 0..w {
            let src_x = ((x as f64 / sx) as u32).min(s.width - 1);
            let si = ((src_y * s.width + src_x) * 4) as usize;
            let di = ((y * w + x) * 4) as usize;
            pixels[di..di + 4].copy_from_slice(&s.pixels[si..si + 4]);
        }
    }
    CursorImage {
        width: w,
        height: h,
        hot_x: (s.hot_x as f64 * sx) as i32,
        hot_y: (s.hot_y as f64 * sy) as i32,
        scale: 1.0,
        pixels,
    }
}

pub fn p50(v: &mut [u32]) -> u32 {
    if v.is_empty() {
        return 0;
    }
    v.sort_unstable();
    v[v.len() / 2]
}

/// The stream's format for `Welcome` and `Format`.
pub fn stream_format(s: &StreamSetup) -> msg::StreamFormat {
    msg::StreamFormat { width: s.width, height: s.height, scale: s.display.info.scale, refresh_mhz: s.fps * 1000, codec: s.codec }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::*;
    use remote_core::msg::Os;

    /// A backend whose capture either reports that sharing was stopped at the computer (`stopped`) or shows one
    /// picture that never changes, encoded by an encoder that turns any picture into a few bytes.
    struct Fake {
        stopped: bool,
    }

    struct StoppedCapture;

    impl Capture for StoppedCapture {
        fn next(&mut self, _timeout: Duration) -> Result<CaptureUpdate> {
            Err(SharingEnded.into())
        }
    }

    /// The whole picture once, then nothing new.
    struct StillCapture {
        shown: bool,
    }

    impl Capture for StillCapture {
        fn next(&mut self, timeout: Duration) -> Result<CaptureUpdate> {
            if std::mem::replace(&mut self.shown, true) {
                std::thread::sleep(timeout);
                return Ok(CaptureUpdate::default());
            }
            let pic: Arc<dyn Picture> = Arc::new(CpuPicture::new(64, 64));
            Ok(CaptureUpdate { frame: Some((pic, vec![])), at: Some(Instant::now()), ..Default::default() })
        }
    }

    struct FakeEncoder;

    impl Encoder for FakeEncoder {
        fn name(&self) -> &str {
            "fake"
        }
        fn codec(&self) -> Codec {
            Codec::H264
        }
        fn dynamic_rate(&self) -> bool {
            true
        }
        fn encode(&mut self, _picture: &dyn Picture, keyframe: bool, _bitrate_bps: u64) -> Result<EncodedFrame> {
            Ok(EncodedFrame { data: vec![0; 16], keyframe, convert_us: 0, encode_us: 0 })
        }
    }

    impl Backend for Fake {
        fn os(&self) -> Os {
            Os::Linux
        }
        fn computer_name(&self) -> String {
            String::new()
        }
        fn displays(&self) -> Vec<Display> {
            vec![]
        }
        fn open_capture(&self, _display: u32, _fps: u32) -> Result<Box<dyn Capture>> {
            Ok(if self.stopped { Box::new(StoppedCapture) } else { Box::new(StillCapture { shown: false }) })
        }
        fn encoder_caps(&self) -> EncoderCaps {
            EncoderCaps::default()
        }
        fn open_encoder(&self, _cfg: &EncoderConfig) -> Result<Box<dyn Encoder>> {
            if self.stopped {
                anyhow::bail!("none")
            }
            Ok(Box::new(FakeEncoder))
        }
        fn input(&self) -> Result<Box<dyn Input>> {
            anyhow::bail!("none")
        }
        fn audio(&self) -> Result<Box<dyn AudioSource>> {
            anyhow::bail!("none")
        }
        fn clipboard(&self, _on_change: ClipSink) -> Result<Arc<dyn Clipboard>> {
            anyhow::bail!("none")
        }
        fn foreground(&self) -> Foreground {
            Foreground::default()
        }
    }

    #[test]
    fn stopping_the_share_ends_the_capture_instead_of_reopening_it() {
        let (tx, rx) = mpsc::channel();
        let stop = Arc::new(AtomicBool::new(false));
        let t = std::thread::spawn(move || capture_loop(Arc::new(Fake { stopped: true }), 1, 30, tx, stop));
        // One Ended, then the loop is gone (no re-open, no CaptureFailed retries).
        assert!(matches!(rx.recv_timeout(Duration::from_secs(2)), Ok(In::Ended)));
        t.join().unwrap();
        assert!(rx.try_recv().is_err());
    }

    /// The refresh of a still picture is the one thing game mode changes: one 150 ms after the picture stopped
    /// changing without it, none with it. (No client is connected, so the frames go nowhere; the counts are the
    /// media loop's.)
    #[test]
    fn game_mode_skips_the_refresh_of_a_still_picture() {
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(1).enable_all().build().unwrap();
        let mut cfg = remote_core::connect::HostConfig::new(Arc::new(remote_core::keys::MemoryStore::default()), "test-host");
        cfg.lan = false;
        cfg.mdns = false;
        let (host, _events) = rt.block_on(Host::start(cfg)).unwrap();
        let info = msg::DisplayInfo { id: 1, name: String::new(), width: 64, height: 64, scale: 1.0, primary: true };
        let setup = StreamSetup { display: Display { info, refresh_mhz: 60_000 }, width: 64, height: 64, fps: 60, codec: Codec::H264 };
        for game in [false, true] {
            let media = Media::start(Arc::new(Fake { stopped: false }), host.clone(), setup.clone(), Arc::new(|_: MediaEvent| {})).unwrap();
            media.set_game(game);
            std::thread::sleep(crate::policy::REFRESH_AFTER + Duration::from_millis(450));
            let (frames, refreshes) = {
                let a = media.acc.lock().unwrap();
                (a.frames, a.refreshes)
            };
            media.stop();
            assert_eq!(refreshes, if game { 0 } else { 1 }, "game mode {game}");
            assert_eq!(frames, 1 + refreshes, "game mode {game}: the picture once, then its refresh only without game mode");
        }
    }
}
