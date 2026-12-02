// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The host's small rules, pure so they are tested on any OS: the codec, the
//! stream size, the refresh after stillness and the encoder's rate,
//! pointer coordinates, and the size of a clipboard image.

use std::time::{Duration, Instant};

use remote_core::msg::{Codec, CodecChoice, DecodeSupport, InputEvent};

use crate::backend::EncoderCaps;

/// The codec for this client: HEVC when the host has a hardware
/// HEVC encoder and the client decodes it, else H.264 (`DecodeSupport::use_h264`).
/// The client's "HEVC" choice wins when both sides have HEVC; AV1 isn't encoded here
///, so that choice falls back to the automatic one. None: no codec
/// in common.
pub fn choose_codec(caps: EncoderCaps, decode: &DecodeSupport, choice: CodecChoice) -> Option<Codec> {
    let hevc = caps.hevc && decode.hevc;
    let h264 = caps.h264 && decode.h264;
    if choice == CodecChoice::Hevc420 && hevc {
        return Some(Codec::Hevc420);
    }
    if DecodeSupport::use_h264(Some(*decode), caps.hevc, caps.h264) {
        return Some(Codec::H264);
    }
    if hevc {
        Some(Codec::Hevc420)
    } else if h264 {
        Some(Codec::H264)
    } else {
        None
    }
}

/// The stream's size for a display: native pixels, scaled down
/// only to fit the client's decoder (`max_width`/`max_height`, 0 = no limit), aspect
/// kept, even (4:2:0).
pub fn fit(width: u32, height: u32, max_width: u32, max_height: u32) -> (u32, u32) {
    stream_size((width, height), (0, 0), (max_width, max_height))
}

/// The stream's size for a display shown in a client window: the largest even size with
/// the display's aspect that fits inside the window (physical pixels, 0 = unknown, no
/// limit) and the decoder's maximum (0 = no limit), never larger than the display's own
/// size (the client scales up, so a bigger stream would only cost bits).
pub fn stream_size(display: (u32, u32), window: (u32, u32), max: (u32, u32)) -> (u32, u32) {
    let (width, height) = (display.0.max(2), display.1.max(2));
    let mut s = 1.0f64;
    for (limit, native) in [(window.0, width), (window.1, height), (max.0, width), (max.1, height)] {
        if limit > 0 && native > limit {
            s = s.min(limit as f64 / native as f64);
        }
    }
    let even = |v: f64| ((v.floor() as u32) & !1).max(2);
    (even(width as f64 * s), even(height as f64 * s))
}

/// How long the picture must stay still before its one high-quality refresh.
pub const REFRESH_AFTER: Duration = Duration::from_millis(150);

/// "One high-quality refresh about 150 ms after the last change": a change (any frame
/// sent for damage, or a keyframe) arms it; it fires once; the next change re-arms it.
#[derive(Clone, Copy, Debug, Default)]
pub struct Refresh {
    last_change: Option<Instant>,
    done: bool,
}

impl Refresh {
    pub fn changed(&mut self, now: Instant) {
        self.last_change = Some(now);
        self.done = false;
    }

    /// When the refresh is due; None when there is nothing to refresh.
    pub fn due(&self) -> Option<Instant> {
        if self.done { None } else { self.last_change.map(|t| t + REFRESH_AFTER) }
    }

    /// True once, when the refresh is due at `now`.
    pub fn take(&mut self, now: Instant) -> bool {
        if self.due().is_some_and(|d| now >= d) {
            self.done = true;
            true
        } else {
            false
        }
    }
}

/// For an encoder whose rate is fixed at open: when to open a new one at core's target.
/// A drop to under 60% of the encoder's rate acts at once (the link can't carry it);
/// any other change of more than a third acts once it has lasted 2 s, and a rise only when the encoder is
/// using at least 80% of its rate (`used`, the last second's output): a re-open is a stall of 50–90 ms and a
/// keyframe (NVENC, 2026-11-29: every 1–2 s during a full-screen animation, for rises from 76 to 108 to 151 Mbit/s
/// while it used 63–84), so a rise must buy quality the encoder was short of. The exception is the way back
/// after a cut: an encoder cut to a low rate may never use 80% of it (libx264 cut to 4 Mbit/s on the noise
/// scene used 2.8, 2026-11-30, and stayed there for 18 minutes while core's target was back at 51), so the
/// climb back to the rate before a cut doesn't wait for that.
/// Each re-open costs a keyframe, so never more than one per 500 ms.
#[derive(Clone, Copy, Debug)]
pub struct RateFollower {
    pub current: u64,
    off_since: Option<Instant>,
    last: Option<Instant>,
    /// The rate before the last cuts: rises back up to it don't need a short encoder.
    restore: u64,
}

impl RateFollower {
    pub fn new(current: u64) -> Self {
        RateFollower { current, off_since: None, last: None, restore: 0 }
    }

    /// Whether to re-open at `target` now. When true, `current` is `target`.
    pub fn reopen(&mut self, target: u64, used: u64, now: Instant) -> bool {
        let r = target as f64 / self.current.max(1) as f64;
        let starved = used as f64 >= 0.8 * self.current as f64;
        let off = r < 0.75 || (r > 1.33 && (starved || self.current < self.restore));
        if !off {
            self.off_since = None;
            return false;
        }
        let since = *self.off_since.get_or_insert(now);
        let urgent = r < 0.6;
        let lasted = now.duration_since(since) >= Duration::from_secs(2);
        let spaced = self.last.is_none_or(|t| now.duration_since(t) >= Duration::from_millis(500));
        if (urgent || lasted) && spaced {
            if target < self.current {
                self.restore = self.restore.max(self.current);
            } else if target >= self.restore {
                self.restore = 0;
            }
            self.current = target;
            self.off_since = None;
            self.last = Some(now);
            return true;
        }
        false
    }
}

/// The longest gap between two keyframes the client or core asked for (
/// review): a loss burst becomes one keyframe, not a storm. It is the gap until the round trip is known.
pub const KEYFRAME_GAP: Duration = Duration::from_millis(250);

/// The gap on this link: a keyframe goes out, reaches the client and the client's next report comes back after
/// about one round trip plus 4 frame intervals (the keyframe's own transmission and decode), so a request
/// before that is answered by the keyframe in flight; at the shortest 4 frame intervals (67 ms at 60 fps),
/// at the longest `KEYFRAME_GAP`. Weak Wi-Fi at 8 ms: 75 ms, a lost frame costs a few frames, not ten.
pub fn keyframe_gap(rtt: Duration, interval: Duration) -> Duration {
    let floor = (4 * interval).min(KEYFRAME_GAP);
    (rtt + 4 * interval).clamp(floor, KEYFRAME_GAP)
}

/// Requested keyframes (the client's `KeyframeRequest`, core's `RefHint`s), coalesced
///: at most one per gap (`keyframe_gap`, 250 ms until the RTT is known), a request inside that gap waits
/// for its end, and a hint naming a frame older than the last keyframe sent is stale
/// (that keyframe already replaced it) and dropped. Keyframes the stream itself needs
/// (its start, a new encoder, the end of a secure screen) don't go through the gate,
/// but each one sent resets it.
#[derive(Clone, Copy, Debug, Default)]
pub struct KeyframeGate {
    /// When the last keyframe went out, and its frame id in this connection.
    last: Option<(Instant, Option<u32>)>,
    pending: bool,
    /// None: `KEYFRAME_GAP`.
    gap: Option<Duration>,
}

impl KeyframeGate {
    /// The client asked for a keyframe, or core says it has nothing to predict from.
    pub fn request(&mut self) {
        self.pending = true;
    }

    /// Core's hint that the client lost frames after `acked` (its last good frame).
    pub fn lost_after(&mut self, acked: u32) {
        let stale = self.last.is_some_and(|(_, id)| id.is_some_and(|k| seq_older(acked, k)));
        if !stale {
            self.pending = true;
        }
    }

    /// The client gave up on frame `id`. A frame older than the last keyframe sent is stale (that keyframe replaced
    /// it); the keyframe itself, or a later frame, is not. `lost_after` can't tell: a lost keyframe leaves the
    /// client's last good frame before it, which reads as a loss the keyframe already answered, so the stream
    /// froze (up to 12 s on weak Wi-Fi, half of all the frames lost) until the next encoder re-open.
    pub fn lost_frame(&mut self, id: u32) {
        let stale = self.last.is_some_and(|(_, k)| k.is_some_and(|k| seq_older(id, k)));
        if !stale {
            self.pending = true;
        }
    }

    /// A keyframe went out (`id`: its frame id, when core gave one).
    pub fn sent(&mut self, id: Option<u32>, now: Instant) {
        self.last = Some((now, id));
        self.pending = false;
    }

    /// The gap between keyframes (`keyframe_gap`).
    pub fn set_gap(&mut self, gap: Duration) {
        self.gap = Some(gap);
    }

    /// When the pending request may be sent (None: nothing pending).
    pub fn due(&self) -> Option<Instant> {
        let gap = self.gap.unwrap_or(KEYFRAME_GAP);
        self.pending.then(|| self.last.map_or_else(Instant::now, |(t, _)| t + gap))
    }

    /// A requested keyframe is due at `now`.
    pub fn ready(&self, now: Instant) -> bool {
        self.due().is_some_and(|d| now >= d)
    }
}

/// `a` is older than `b` in frame ids that wrap (core's u32 ids).
pub fn seq_older(a: u32, b: u32) -> bool {
    a != b && b.wrapping_sub(a) < 1 << 31
}

/// A pixel of a display → macOS's global display coordinates (points, the main
/// display's top-left at 0,0, y down), where `CGEvent`s are posted. `bounds` is the
/// display's `CGDisplayBounds` (points); `pixels` its size in pixels (the stream's
/// display size: the mode's backing pixels, twice the points on a Retina display).
pub fn mac_point(x: f64, y: f64, bounds: (f64, f64, f64, f64), pixels: (u32, u32)) -> (f64, f64) {
    let (bx, by, bw, bh) = bounds;
    let sx = bw / pixels.0.max(1) as f64;
    let sy = bh / pixels.1.max(1) as f64;
    (bx + (x * sx).clamp(0.0, (bw - sx).max(0.0)), by + (y * sy).clamp(0.0, (bh - sy).max(0.0)))
}

/// The inverse: a global point (the pointer's location) → the display's pixels, and
/// whether it is on that display.
pub fn mac_pixel(px: f64, py: f64, bounds: (f64, f64, f64, f64), pixels: (u32, u32)) -> (i32, i32, bool) {
    let (bx, by, bw, bh) = bounds;
    let inside = px >= bx && py >= by && px < bx + bw && py < by + bh;
    let x = ((px - bx) * pixels.0 as f64 / bw.max(1.0)).floor() as i32;
    let y = ((py - by) * pixels.1 as f64 / bh.max(1.0)).floor() as i32;
    (x, y, inside)
}

/// A point in stream pixels → the display's pixels (the stream may be scaled down).
pub fn stream_to_display(x: f64, y: f64, stream: (u32, u32), display: (u32, u32)) -> (f64, f64) {
    let sx = display.0 as f64 / stream.0.max(1) as f64;
    let sy = display.1 as f64 / stream.1.max(1) as f64;
    ((x * sx).clamp(0.0, display.0 as f64 - 1.0), (y * sy).clamp(0.0, display.1 as f64 - 1.0))
}

/// The client's event has only finite numbers. A NaN or an infinity would reach the OS as
/// nonsense or stay in a backend's sums (Windows' wheel remainder) for the rest of the session.
pub fn finite(ev: &InputEvent) -> bool {
    let all = |v: &[f64]| v.iter().all(|v| v.is_finite());
    match *ev {
        InputEvent::PointerAbs { x, y } => all(&[x, y]),
        InputEvent::PointerRel { dx, dy, dx_unaccel, dy_unaccel } => all(&[dx, dy, dx_unaccel, dy_unaccel]),
        InputEvent::Axis { value, .. } => value.is_finite(),
        InputEvent::Gesture { dx, dy, scale, rotation, .. } => all(&[dx, dy, scale, rotation]),
        _ => true,
    }
}

/// A pixel of the virtual desktop (`left`, `top`, `width`, `height`: all displays'
/// bounding box) → `SendInput`'s `MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK`
/// units, 0..=65535 on each axis. Windows maps a unit `d` back to `left + d * width /
/// 65536` (rounded down); aiming at the pixel's centre lands on exactly that pixel.
pub fn virtual_desk_abs(x: i32, y: i32, left: i32, top: i32, width: i32, height: i32) -> (i32, i32) {
    let f = |p: i32, origin: i32, size: i32| {
        let size = size.max(1) as i64;
        let rel = ((p - origin) as i64).clamp(0, size - 1);
        ((2 * rel + 1) * 65536 / (2 * size)).min(65535) as i32
    };
    (f(x, left, width), f(y, top, height))
}

/// A PNG's reader, its output 8-bit samples (`normalize_to_color8`), when its pixels at
/// 4 bytes each fit in `max` bytes. The size is the header's, checked before the caller
/// allocates `output_buffer_size()`: a small file can claim a huge picture.
pub fn png_reader(data: &[u8], max: usize) -> Option<png::Reader<std::io::Cursor<&[u8]>>> {
    let mut dec = png::Decoder::new_with_limits(std::io::Cursor::new(data), png::Limits { bytes: max });
    dec.set_transformations(png::Transformations::normalize_to_color8());
    let reader = dec.read_info().ok()?;
    let (w, h) = (reader.info().width as usize, reader.info().height as usize);
    let fits = w > 0 && h > 0 && w.checked_mul(h)?.checked_mul(4)? <= max && reader.output_buffer_size() <= max;
    fits.then_some(reader)
}

/// How long the pointer must move with the host's cursor hidden before the stream locks it.
pub const LOCK_AFTER: Duration = Duration::from_millis(200);

/// The automatic game mouse: when a program on this computer hides the cursor while the mouse
/// moves (a game, a 3D view), the client should lock its pointer and send relative motion
/// (`Msg::PointerLock`); when the cursor comes back, it should let go.
///
/// A cursor that the OS hides while the person types, or after the mouse rests, comes back with
/// the first movement, so only a cursor that stays hidden for `LOCK_AFTER` of movement locks.
/// The lock lasts while a button is held (a drag in the game isn't cut short by a menu that shows
/// the cursor), and never covers a secure screen.
#[derive(Clone, Copy, Debug)]
pub struct AutoLock {
    visible: bool,
    /// When movement began with the cursor hidden.
    moving: Option<Instant>,
    buttons: u32,
    secure: bool,
    locked: bool,
}

impl Default for AutoLock {
    fn default() -> Self {
        AutoLock { visible: true, moving: None, buttons: 0, secure: false, locked: false }
    }
}

impl AutoLock {
    pub fn locked(&self) -> bool {
        self.locked
    }

    /// The host's cursor was shown or hidden.
    pub fn visible(&mut self, visible: bool) {
        if visible != self.visible {
            self.visible = visible;
            self.moving = None;
        }
        self.settle();
    }

    /// The client moved the pointer (absolute or relative) at `now`.
    pub fn moved(&mut self, now: Instant) {
        if self.visible || self.secure {
            return;
        }
        let since = *self.moving.get_or_insert(now);
        if now.duration_since(since) >= LOCK_AFTER {
            self.locked = true;
        }
    }

    /// A mouse button went down or up.
    pub fn button(&mut self, down: bool) {
        self.buttons = if down { self.buttons + 1 } else { self.buttons.saturating_sub(1) };
        self.settle();
    }

    /// Everything was released (the client lost focus, or the connection came back).
    pub fn release_all(&mut self) {
        self.buttons = 0;
        self.settle();
    }

    pub fn secure(&mut self, on: bool) {
        self.secure = on;
        if on {
            self.locked = false;
            self.moving = None;
        }
    }

    fn settle(&mut self) {
        if self.locked && self.visible && self.buttons == 0 {
            self.locked = false;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_nan_or_an_infinity_from_the_client_is_dropped() {
        use remote_core::msg::{Axis, AxisSource};
        let axis = |value| InputEvent::Axis { source: AxisSource::Finger, axis: Axis::Vertical, value, value120: 0, stop: false, more: false };
        assert!(finite(&axis(-3.5)));
        assert!(!finite(&axis(f64::NAN)));
        assert!(!finite(&InputEvent::PointerAbs { x: 10.0, y: f64::INFINITY }));
        assert!(!finite(&InputEvent::PointerRel { dx: 1.0, dy: 1.0, dx_unaccel: f64::NEG_INFINITY, dy_unaccel: 1.0 }));
        assert!(finite(&InputEvent::ReleaseAll));
    }

    #[test]
    fn the_stream_follows_the_window_without_upscaling() {
        let display = (2560, 1440);
        // A smaller window of the same aspect: the window's size.
        assert_eq!(stream_size(display, (1280, 720), (0, 0)), (1280, 720));
        // A larger window or full screen on a bigger display: never above native.
        assert_eq!(stream_size(display, (3840, 2160), (0, 0)), (2560, 1440));
        // A different aspect: letterbox, the display's aspect inside the window.
        assert_eq!(stream_size(display, (1000, 1000), (0, 0)), (1000, 562));
        assert_eq!(stream_size(display, (500, 900), (0, 0)), (500, 280));
        // An odd window size gives even stream sizes that still fit.
        assert_eq!(stream_size(display, (1001, 601), (0, 0)), (1000, 562));
        // The decoder's maximum wins over a larger window.
        assert_eq!(stream_size(display, (3840, 2160), (1920, 1080)), (1920, 1080));
        // No window known: the old rule (native, shrunk to the decoder).
        assert_eq!(stream_size(display, (0, 0), (1920, 1080)), (1920, 1080));
        assert_eq!(stream_size(display, (0, 0), (0, 0)), (2560, 1440));
    }

    fn d(hevc: bool, h264: bool) -> DecodeSupport {
        DecodeSupport { hevc, h264, hevc_444: false, av1: false, max_width: 0, max_height: 0 }
    }

    #[test]
    fn hevc_only_with_a_hardware_encoder_else_h264() {
        let gpu = EncoderCaps { hevc: true, h264: true };
        let vm = EncoderCaps { hevc: false, h264: true };
        assert_eq!(choose_codec(gpu, &d(true, true), CodecChoice::Auto), Some(Codec::Hevc420));
        assert_eq!(choose_codec(vm, &d(true, true), CodecChoice::Auto), Some(Codec::H264));
        assert_eq!(choose_codec(gpu, &d(false, true), CodecChoice::Auto), Some(Codec::H264));
        assert_eq!(choose_codec(gpu, &d(true, false), CodecChoice::Auto), Some(Codec::Hevc420));
        // AV1 asked for: not encoded here, so automatic.
        assert_eq!(choose_codec(vm, &d(true, true), CodecChoice::Av1), Some(Codec::H264));
        // Nothing in common.
        assert_eq!(choose_codec(vm, &d(true, false), CodecChoice::Auto), None);
    }

    #[test]
    fn the_stream_shrinks_only_to_fit_the_decoder() {
        assert_eq!(fit(3840, 2160, 0, 0), (3840, 2160));
        assert_eq!(fit(3840, 2160, 1920, 1080), (1920, 1080));
        assert_eq!(fit(2560, 1600, 1920, 0), (1920, 1200));
        assert_eq!(fit(1921, 1081, 4096, 4096), (1920, 1080)); // even
    }

    #[test]
    fn one_refresh_150_ms_after_the_last_change() {
        let t0 = Instant::now();
        let ms = |n| t0 + Duration::from_millis(n);
        let mut r = Refresh::default();
        assert_eq!(r.due(), None);
        r.changed(t0);
        r.changed(ms(100)); // still changing: the clock restarts
        assert!(!r.take(ms(200)));
        assert_eq!(r.due(), Some(ms(250)));
        assert!(r.take(ms(250)));
        assert!(!r.take(ms(400)), "only once");
        assert_eq!(r.due(), None);
        r.changed(ms(500));
        assert!(r.take(ms(650)));
    }

    #[test]
    fn a_fixed_rate_encoder_follows_lasting_changes_and_drops_at_once() {
        let t0 = Instant::now();
        let ms = |n| t0 + Duration::from_millis(n);
        let mut f = RateFollower::new(8_000_000);
        assert!(!f.reopen(9_000_000, 10_000_000, t0), "within a third");
        assert!(!f.reopen(20_000_000, 10_000_000, ms(100)));
        assert!(!f.reopen(20_000_000, 10_000_000, ms(2000)));
        assert!(f.reopen(20_000_000, 10_000_000, ms(2100)), "up after 2 s");
        assert_eq!(f.current, 20_000_000);
        assert!(!f.reopen(4_000_000, 0, ms(2300)), "at most one per 500 ms");
        assert!(f.reopen(4_000_000, 0, ms(2600)), "a big drop acts at once");
        // A rise the encoder isn't short of: it keeps its rate.
        let mut g = RateFollower::new(10_000_000);
        assert!(!g.reopen(30_000_000, 5_000_000, t0));
        assert!(!g.reopen(30_000_000, 5_000_000, ms(5000)), "using half its rate: no re-open");
        assert!(!g.reopen(30_000_000, 9_000_000, ms(5100)));
        assert!(g.reopen(30_000_000, 9_000_000, ms(7200)), "short of rate for 2 s: up");
        // After a cut the encoder may never use 80% of its low rate: the climb back doesn't wait for it.
        let mut h = RateFollower::new(50_000_000);
        assert!(h.reopen(4_000_000, 40_000_000, t0), "cut");
        assert!(!h.reopen(12_000_000, 2_900_000, ms(1000)));
        assert!(!h.reopen(12_000_000, 2_900_000, ms(2900)));
        assert!(h.reopen(12_000_000, 2_900_000, ms(3000)), "up after 2 s, though it used 73%");
        assert!(!h.reopen(40_000_000, 9_000_000, ms(3100)));
        assert!(h.reopen(40_000_000, 9_000_000, ms(5100)), "still under the rate before the cut");
        assert!(!h.reopen(60_000_000, 30_000_000, ms(5200)));
        assert!(h.reopen(60_000_000, 30_000_000, ms(7300)), "back past it");
        assert!(!h.reopen(90_000_000, 30_000_000, ms(9000)), "a rise past it needs a short encoder again");
        assert!(!h.reopen(90_000_000, 30_000_000, ms(12000)));
    }

    #[test]
    fn a_loss_burst_gives_one_keyframe_and_stale_hints_are_dropped() {
        let t0 = Instant::now();
        let ms = |n| t0 + Duration::from_millis(n);
        let mut g = KeyframeGate::default();
        g.sent(Some(10), t0); // the stream's first keyframe, frame 10
        // A burst: hints for frames after the keyframe, and a request, inside 250 ms.
        g.lost_after(12);
        g.lost_after(13);
        g.request();
        assert!(!g.ready(ms(100)), "not inside the gap");
        assert_eq!(g.due(), Some(ms(250)));
        assert!(g.ready(ms(250)));
        g.sent(Some(20), ms(250)); // one keyframe answers the whole burst
        assert_eq!(g.due(), None);
        // Hints naming frames before that keyframe are stale (frame ids wrap).
        g.lost_after(15);
        assert_eq!(g.due(), None);
        let mut w = KeyframeGate::default();
        w.sent(Some(2), t0);
        w.lost_after(u32::MAX - 1);
        assert_eq!(w.due(), None, "older across the wrap");
        w.lost_after(3);
        assert_eq!(w.due(), Some(ms(250)));
    }

    #[test]
    fn a_lost_keyframe_is_asked_for_again_but_a_loss_it_replaced_is_not() {
        let t0 = Instant::now();
        let ms = |n| t0 + Duration::from_millis(n);
        let mut g = KeyframeGate::default();
        g.sent(Some(100), t0);
        g.lost_frame(99); // lost before the keyframe: it replaced that
        assert_eq!(g.due(), None);
        // The client's last good frame is 99, so core's hint reads as stale: the keyframe (100) itself was lost.
        g.lost_after(99);
        assert_eq!(g.due(), None, "the hint alone can't tell");
        g.lost_frame(100);
        assert_eq!(g.due(), Some(ms(250)), "a lost keyframe is sent again");
        g.sent(Some(130), ms(250));
        g.lost_frame(120);
        g.lost_frame(129);
        assert_eq!(g.due(), None, "older than the new keyframe");
        g.lost_frame(131);
        assert!(g.due().is_some(), "a later frame");
        // Frame ids wrap.
        let mut w = KeyframeGate::default();
        w.sent(Some(1), t0);
        w.lost_frame(u32::MAX);
        assert_eq!(w.due(), None);
    }

    #[test]
    fn the_keyframe_gap_follows_the_round_trip_between_4_frames_and_250_ms() {
        let iv = Duration::from_micros(16_667);
        let ms = Duration::from_millis;
        assert_eq!(keyframe_gap(ms(8), iv), ms(8) + 4 * iv, "weak Wi-Fi: 75 ms");
        assert_eq!(keyframe_gap(ms(1), iv), 4 * iv + ms(1));
        assert_eq!(keyframe_gap(Duration::ZERO, iv), 4 * iv, "never under 4 frames");
        assert_eq!(keyframe_gap(ms(120), iv), ms(120) + 4 * iv);
        assert_eq!(keyframe_gap(ms(400), iv), KEYFRAME_GAP, "a long path keeps today's gap");
        assert_eq!(keyframe_gap(ms(8), ms(100)), KEYFRAME_GAP, "10 fps: 4 frames are over it");
        // A loss 100 ms after a keyframe waits only for the gap on a short path.
        let t0 = Instant::now();
        let mut g = KeyframeGate::default();
        g.sent(Some(10), t0);
        g.set_gap(keyframe_gap(ms(8), iv));
        g.lost_after(12);
        assert!(!g.ready(t0 + ms(60)));
        assert!(g.ready(t0 + ms(80)));
        g.sent(Some(20), t0 + ms(80));
        assert_eq!(g.due(), None);
    }

    #[test]
    fn mac_pixels_and_points() {
        // A Retina display: 2940x1912 pixels in 1470x956 points, the main one at 0,0.
        let main = (0.0, 0.0, 1470.0, 956.0);
        assert_eq!(mac_point(0.0, 0.0, main, (2940, 1912)), (0.0, 0.0));
        assert_eq!(mac_point(1470.0, 956.0, main, (2940, 1912)), (735.0, 478.0));
        assert_eq!(mac_point(5000.0, -1.0, main, (2940, 1912)), (1469.5, 0.0), "clamped to the display");
        // A 1x display left of it.
        let left = (-1920.0, 0.0, 1920.0, 1080.0);
        assert_eq!(mac_point(10.0, 20.0, left, (1920, 1080)), (-1910.0, 20.0));
        assert_eq!(mac_pixel(-1910.0, 20.0, left, (1920, 1080)), (10, 20, true));
        assert_eq!(mac_pixel(735.25, 478.0, main, (2940, 1912)), (1470, 956, true));
        assert!(!mac_pixel(10.0, 10.0, left, (1920, 1080)).2, "on another display");
    }

    #[test]
    fn pointer_lands_on_the_exact_pixel() {
        // Two displays side by side, the second left of the primary: x from -1920.
        let (left, top, w, h) = (-1920, 0, 3840, 1080);
        for x in [-1920, -1, 0, 1, 1919] {
            let (dx, _) = virtual_desk_abs(x, 0, left, top, w, h);
            assert!((0..=65535).contains(&dx));
            assert_eq!(left + (dx as i64 * w as i64 / 65536) as i32, x, "x {x}");
        }
        for y in 0..h {
            let (_, dy) = virtual_desk_abs(0, y, left, top, w, h);
            assert_eq!((dy as i64 * h as i64 / 65536) as i32, y);
        }
        // Stream pixels on a stream scaled to half the display.
        assert_eq!(stream_to_display(960.0, 540.0, (1920, 1080), (3840, 2160)), (1920.0, 1080.0));
        assert_eq!(stream_to_display(5000.0, -3.0, (1920, 1080), (1920, 1080)), (1919.0, 0.0));
    }

    /// A PNG of `w` x `h`: its pixels when `pixels`, else only its header and a stub
    /// IDAT (a few bytes that claim any size).
    fn png_of(w: u32, h: u32, pixels: bool) -> Vec<u8> {
        let mut out = vec![];
        let mut enc = png::Encoder::new(&mut out, w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut writer = enc.write_header().unwrap();
        if pixels {
            writer.write_image_data(&vec![7; (w * h * 4) as usize]).unwrap();
        } else {
            writer.write_chunk(png::chunk::IDAT, &[0x78, 0x9c, 0x03, 0x00]).unwrap();
        }
        drop(writer);
        out
    }

    #[test]
    fn a_clipboard_png_is_sized_by_its_header_first() {
        // The pixels fit exactly; one more row doesn't.
        let fits = png_of(2, 2, true);
        let mut reader = png_reader(&fits, 16).unwrap();
        let mut buf = vec![0; reader.output_buffer_size()];
        assert_eq!(reader.next_frame(&mut buf).unwrap().buffer_size(), 16);
        assert!(png_reader(&png_of(2, 3, true), 16).is_none());
        // A file of a few dozen bytes that claims 60000 x 60000: its header reads, and it is
        // refused before any buffer.
        let bomb = png_of(60000, 60000, false);
        assert!(bomb.len() < 100);
        assert!(png_reader(&bomb, usize::MAX).is_some());
        assert!(png_reader(&bomb, remote_core::msg::CLIPBOARD_MAX).is_none());
    }

    #[test]
    fn the_game_mouse_locks_only_for_a_cursor_hidden_while_moving() {
        let t0 = Instant::now();
        let ms = |n| t0 + Duration::from_millis(n);
        let mut a = AutoLock::default();
        // Moving with the cursor shown never locks.
        a.moved(ms(0));
        a.moved(ms(500));
        assert!(!a.locked());
        // Hidden while typing: the first movement shows it again before the lock.
        a.visible(false);
        a.moved(ms(1000));
        a.moved(ms(1100));
        a.visible(true);
        a.moved(ms(1300));
        assert!(!a.locked());
        // A game hides it and keeps it hidden: locked after 200 ms of movement.
        a.visible(false);
        a.moved(ms(2000));
        a.moved(ms(2150));
        assert!(!a.locked());
        a.moved(ms(2200));
        assert!(a.locked());
        // A menu shows the cursor during a drag: the lock lasts until the button is up.
        a.button(true);
        a.visible(true);
        assert!(a.locked());
        a.button(false);
        assert!(!a.locked());
        // A secure screen lets go at once, and nothing locks there.
        a.visible(false);
        a.moved(ms(3000));
        a.moved(ms(3300));
        assert!(a.locked());
        a.secure(true);
        assert!(!a.locked());
        a.moved(ms(3400));
        a.moved(ms(3800));
        assert!(!a.locked());
        a.secure(false);
        a.moved(ms(3900));
        a.moved(ms(4100));
        assert!(a.locked());
        a.release_all();
        a.visible(true);
        assert!(!a.locked());
    }
}
