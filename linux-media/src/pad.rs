// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! A virtual Xbox 360 controller through `/dev/uinput`, for a client's game controller.
//!
//! The device reports what the kernel's xpad driver reports for a wired Xbox 360 pad
//! (USB 045e:028e, the same buttons, axes and ranges), so SDL, Steam and games map it
//! as one without a mapping of their own. Rumble a game plays on it comes back through
//! [`Rumble`]. Opening `/dev/uinput` needs write access to it: a udev rule
//! (`uaccess`, or the `input` group), as for any virtual input device.
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// The pads' name, before their number: clients on this computer skip devices named so
/// (client-linux `pads.rs`), or they would send each pad back as another.
pub const NAME: &str = "Sodium Remote X-Box 360 pad";

/// The XInput `wButtons` bits the state carries (the protocol's `msg::pad`).
mod bit {
    pub const DPAD_UP: u16 = 0x0001;
    pub const DPAD_DOWN: u16 = 0x0002;
    pub const DPAD_LEFT: u16 = 0x0004;
    pub const DPAD_RIGHT: u16 = 0x0008;
    pub const START: u16 = 0x0010;
    pub const BACK: u16 = 0x0020;
    pub const LEFT_STICK: u16 = 0x0040;
    pub const RIGHT_STICK: u16 = 0x0080;
    pub const LEFT_SHOULDER: u16 = 0x0100;
    pub const RIGHT_SHOULDER: u16 = 0x0200;
    pub const GUIDE: u16 = 0x0400;
    pub const A: u16 = 0x1000;
    pub const B: u16 = 0x2000;
    pub const X: u16 = 0x4000;
    pub const Y: u16 = 0x8000;
}

const EV_SYN: u16 = 0x00;
const EV_KEY: u16 = 0x01;
const EV_ABS: u16 = 0x03;
const EV_FF: u16 = 0x15;
const EV_UINPUT: u16 = 0x0101;
const SYN_REPORT: u16 = 0;
const UI_FF_UPLOAD: u16 = 1;
const UI_FF_ERASE: u16 = 2;
const FF_RUMBLE: u16 = 0x50;

const ABS_X: u16 = 0x00;
const ABS_Y: u16 = 0x01;
const ABS_Z: u16 = 0x02;
const ABS_RX: u16 = 0x03;
const ABS_RY: u16 = 0x04;
const ABS_RZ: u16 = 0x05;
const ABS_HAT0X: u16 = 0x10;
const ABS_HAT0Y: u16 = 0x11;

/// xpad's buttons, each with the XInput bit that presses it.
const BUTTONS: [(u16, u16); 11] = [
    (0x130, bit::A),              // BTN_A
    (0x131, bit::B),              // BTN_B
    (0x133, bit::X),              // BTN_X
    (0x134, bit::Y),              // BTN_Y
    (0x136, bit::LEFT_SHOULDER),  // BTN_TL
    (0x137, bit::RIGHT_SHOULDER), // BTN_TR
    (0x13a, bit::BACK),           // BTN_SELECT
    (0x13b, bit::START),          // BTN_START
    (0x13c, bit::GUIDE),          // BTN_MODE
    (0x13d, bit::LEFT_STICK),     // BTN_THUMBL
    (0x13e, bit::RIGHT_STICK),    // BTN_THUMBR
];

// The generic ioctl encoding (x86, ARM, RISC-V): dir << 30 | size << 16 | type << 8 | nr.
const fn ioc(dir: u32, nr: u32, size: usize) -> u32 {
    (dir << 30) | ((size as u32) << 16) | ((b'U' as u32) << 8) | nr
}
const fn iow<T>(nr: u32) -> u32 {
    ioc(1, nr, std::mem::size_of::<T>())
}
const fn iowr<T>(nr: u32) -> u32 {
    ioc(3, nr, std::mem::size_of::<T>())
}
const UI_DEV_CREATE: u32 = ioc(0, 1, 0);
const UI_DEV_DESTROY: u32 = ioc(0, 2, 0);
const UI_DEV_SETUP: u32 = iow::<libc::uinput_setup>(3);
const UI_ABS_SETUP: u32 = iow::<libc::uinput_abs_setup>(4);
const UI_SET_EVBIT: u32 = iow::<libc::c_int>(100);
const UI_SET_KEYBIT: u32 = iow::<libc::c_int>(101);
const UI_SET_ABSBIT: u32 = iow::<libc::c_int>(103);
const UI_SET_FFBIT: u32 = iow::<libc::c_int>(107);
const UI_BEGIN_FF_UPLOAD: u32 = iowr::<libc::uinput_ff_upload>(200);
const UI_END_FF_UPLOAD: u32 = iow::<libc::uinput_ff_upload>(201);
const UI_BEGIN_FF_ERASE: u32 = iowr::<libc::uinput_ff_erase>(202);
const UI_END_FF_ERASE: u32 = iow::<libc::uinput_ff_erase>(203);

/// One controller's state, as the protocol's `PadState` carries it: XInput buttons,
/// triggers 0..=255, sticks −32768..=32767 with up positive.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct State {
    pub buttons: u16,
    pub left_trigger: u8,
    pub right_trigger: u8,
    pub left_x: i16,
    pub left_y: i16,
    pub right_x: i16,
    pub right_y: i16,
}

/// Called with the motors' speeds when a game starts or stops rumble: (low-frequency
/// left motor, high-frequency right motor), each 0..=65535, as XInput has them.
pub type Rumble = Box<dyn Fn(u16, u16) + Send>;

/// One virtual controller, there until dropped.
pub struct Pad {
    dev: Arc<File>,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
    last: Option<State>,
}

fn ioctl_int(f: &File, req: u32, v: libc::c_int) -> io::Result<()> {
    // SAFETY: the request takes an int by value.
    let r = unsafe { libc::ioctl(f.as_raw_fd(), req as _, v) };
    if r < 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

fn ioctl_ptr<T>(f: &File, req: u32, v: *mut T) -> io::Result<()> {
    // SAFETY: each caller passes the struct the request's size names.
    let r = unsafe { libc::ioctl(f.as_raw_fd(), req as _, v) };
    if r < 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

fn write_events(f: &File, evs: &[(u16, u16, i32)]) -> io::Result<()> {
    let mut buf: Vec<libc::input_event> = Vec::with_capacity(evs.len() + 1);
    for &(type_, code, value) in evs.iter().chain([(EV_SYN, SYN_REPORT, 0)].iter()) {
        // SAFETY: input_event is plain data; the kernel stamps the time.
        let mut e: libc::input_event = unsafe { std::mem::zeroed() };
        e.type_ = type_;
        e.code = code;
        e.value = value;
        buf.push(e);
    }
    let bytes = std::mem::size_of_val(buf.as_slice());
    // SAFETY: the buffer holds `bytes` initialised bytes.
    let n = unsafe { libc::write(f.as_raw_fd(), buf.as_ptr().cast(), bytes) };
    if n < 0 {
        Err(io::Error::last_os_error())
    } else {
        Ok(())
    }
}

/// `/dev/uinput` can be written here (a udev rule gives this user access), so pads can be made.
pub fn uinput_writable() -> bool {
    OpenOptions::new().write(true).custom_flags(libc::O_CLOEXEC).open("/dev/uinput").is_ok()
}

impl Pad {
    /// Plugs in controller `index` (0-based, in its name for a person to tell them apart).
    pub fn open(index: u8, rumble: Rumble) -> io::Result<Pad> {
        let f = OpenOptions::new().read(true).write(true).custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC).open("/dev/uinput")?;
        ioctl_int(&f, UI_SET_EVBIT, EV_KEY as _)?;
        ioctl_int(&f, UI_SET_EVBIT, EV_ABS as _)?;
        ioctl_int(&f, UI_SET_EVBIT, EV_FF as _)?;
        for (code, _) in BUTTONS {
            ioctl_int(&f, UI_SET_KEYBIT, code as _)?;
        }
        ioctl_int(&f, UI_SET_FFBIT, FF_RUMBLE as _)?;
        // xpad's ranges: sticks 16 fuzz and 128 flat, triggers 0..255, the d-pad a hat.
        let axes: [(u16, i32, i32, i32, i32); 8] = [
            (ABS_X, -32768, 32767, 16, 128),
            (ABS_Y, -32768, 32767, 16, 128),
            (ABS_RX, -32768, 32767, 16, 128),
            (ABS_RY, -32768, 32767, 16, 128),
            (ABS_Z, 0, 255, 0, 0),
            (ABS_RZ, 0, 255, 0, 0),
            (ABS_HAT0X, -1, 1, 0, 0),
            (ABS_HAT0Y, -1, 1, 0, 0),
        ];
        for (code, minimum, maximum, fuzz, flat) in axes {
            ioctl_int(&f, UI_SET_ABSBIT, code as _)?;
            let mut a = libc::uinput_abs_setup {
                code,
                absinfo: libc::input_absinfo { value: 0, minimum, maximum, fuzz, flat, resolution: 0 },
            };
            ioctl_ptr(&f, UI_ABS_SETUP, &mut a)?;
        }
        // SAFETY: uinput_setup is plain data.
        let mut setup: libc::uinput_setup = unsafe { std::mem::zeroed() };
        setup.id = libc::input_id { bustype: 0x03, vendor: 0x045e, product: 0x028e, version: 0x0110 };
        setup.ff_effects_max = 16;
        let name = format!("{NAME} {}", index + 1);
        for (d, s) in setup.name.iter_mut().zip(name.bytes().take(libc::UINPUT_MAX_NAME_SIZE - 1)) {
            *d = s as libc::c_char;
        }
        ioctl_ptr(&f, UI_DEV_SETUP, &mut setup)?;
        ioctl_int(&f, UI_DEV_CREATE, 0)?;

        let dev = Arc::new(f);
        let stop = Arc::new(AtomicBool::new(false));
        let thread = {
            let (dev, stop) = (dev.clone(), stop.clone());
            std::thread::Builder::new().name("pad-rumble".into()).spawn(move || feedback(&dev, &stop, rumble))?
        };
        Ok(Pad { dev, stop, thread: Some(thread), last: None })
    }

    /// Reports `s`, only what changed since the last state.
    pub fn set(&mut self, s: &State) -> io::Result<()> {
        let old = self.last.unwrap_or_default();
        let first = self.last.is_none();
        let mut evs = Vec::with_capacity(16);
        for (code, b) in BUTTONS {
            if first || (old.buttons ^ s.buttons) & b != 0 {
                evs.push((EV_KEY, code, (s.buttons & b != 0) as i32));
            }
        }
        let hat = |b: u16, neg: u16, pos: u16| (b & pos != 0) as i32 - (b & neg != 0) as i32;
        // evdev's Y grows downwards: xpad reports XInput's Y bit-inverted.
        let abs = |s: &State| {
            [
                (ABS_X, s.left_x as i32),
                (ABS_Y, !s.left_y as i32),
                (ABS_RX, s.right_x as i32),
                (ABS_RY, !s.right_y as i32),
                (ABS_Z, s.left_trigger as i32),
                (ABS_RZ, s.right_trigger as i32),
                (ABS_HAT0X, hat(s.buttons, bit::DPAD_LEFT, bit::DPAD_RIGHT)),
                (ABS_HAT0Y, hat(s.buttons, bit::DPAD_UP, bit::DPAD_DOWN)),
            ]
        };
        for ((code, v), (_, was)) in abs(s).into_iter().zip(abs(&old)) {
            if first || v != was {
                evs.push((EV_ABS, code, v));
            }
        }
        if evs.is_empty() {
            return Ok(());
        }
        write_events(&self.dev, &evs)?;
        self.last = Some(*s);
        Ok(())
    }
}

impl Drop for Pad {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
        let _ = ioctl_int(&self.dev, UI_DEV_DESTROY, 0);
    }
}

/// Answers the kernel's force-feedback uploads and erases, and turns the effects
/// games play into [`Rumble`] calls, until `stop`. An effect played with a length
/// stops on its own after it, as on a real pad.
fn feedback(dev: &File, stop: &AtomicBool, rumble: Rumble) {
    let mut effects: HashMap<i16, (u16, u16, u16)> = HashMap::new();
    let mut playing: Option<(i16, Option<Instant>)> = None;
    let mut buf: [libc::input_event; 16] = unsafe { std::mem::zeroed() };
    while !stop.load(Ordering::Relaxed) {
        let mut pfd = libc::pollfd { fd: dev.as_raw_fd(), events: libc::POLLIN, revents: 0 };
        // SAFETY: one pollfd.
        unsafe { libc::poll(&mut pfd, 1, 50) };
        if let Some((_, Some(end))) = playing {
            if Instant::now() >= end {
                playing = None;
                rumble(0, 0);
            }
        }
        if pfd.revents & libc::POLLIN == 0 {
            continue;
        }
        // SAFETY: the buffer is `size_of_val(&buf)` bytes of plain data.
        let n = unsafe { libc::read(dev.as_raw_fd(), buf.as_mut_ptr().cast(), std::mem::size_of_val(&buf)) };
        if n <= 0 {
            continue;
        }
        for e in &buf[..n as usize / std::mem::size_of::<libc::input_event>()] {
            match (e.type_, e.code) {
                (EV_UINPUT, UI_FF_UPLOAD) => {
                    // SAFETY: uinput_ff_upload is plain data.
                    let mut up: libc::uinput_ff_upload = unsafe { std::mem::zeroed() };
                    up.request_id = e.value as u32;
                    if ioctl_ptr(dev, UI_BEGIN_FF_UPLOAD, &mut up).is_err() {
                        continue;
                    }
                    if up.effect.type_ == FF_RUMBLE {
                        // The union's first member for FF_RUMBLE is ff_rumble_effect.
                        // SAFETY: the union is at least as big and as aligned.
                        let r = unsafe { &*(up.effect.u.as_ptr() as *const libc::ff_rumble_effect) };
                        effects.insert(up.effect.id, (r.strong_magnitude, r.weak_magnitude, up.effect.replay.length));
                        up.retval = 0;
                    } else {
                        up.retval = -libc::EINVAL;
                    }
                    let _ = ioctl_ptr(dev, UI_END_FF_UPLOAD, &mut up);
                }
                (EV_UINPUT, UI_FF_ERASE) => {
                    // SAFETY: uinput_ff_erase is plain data.
                    let mut er: libc::uinput_ff_erase = unsafe { std::mem::zeroed() };
                    er.request_id = e.value as u32;
                    if ioctl_ptr(dev, UI_BEGIN_FF_ERASE, &mut er).is_err() {
                        continue;
                    }
                    let id = er.effect_id as i16;
                    effects.remove(&id);
                    if playing.is_some_and(|(p, _)| p == id) {
                        playing = None;
                        rumble(0, 0);
                    }
                    er.retval = 0;
                    let _ = ioctl_ptr(dev, UI_END_FF_ERASE, &mut er);
                }
                (EV_FF, code) => {
                    let id = code as i16;
                    match effects.get(&id) {
                        Some(&(strong, weak, length)) if e.value > 0 => {
                            let end = (length > 0).then(|| Instant::now() + Duration::from_millis(length as u64));
                            playing = Some((id, end));
                            rumble(strong, weak);
                        }
                        _ if playing.is_some_and(|(p, _)| p == id) => {
                            playing = None;
                            rumble(0, 0);
                        }
                        _ => {}
                    }
                }
                _ => {}
            }
        }
    }
    if playing.is_some() {
        rumble(0, 0);
    }
}

#[cfg(all(test, target_arch = "x86_64"))]
mod tests {
    use super::*;

    #[test]
    fn the_ioctls_are_the_kernel_headers_values() {
        // From <linux/uinput.h>, printed by a C program on x86_64.
        assert_eq!(UI_DEV_SETUP, 0x405c5503);
        assert_eq!(UI_ABS_SETUP, 0x401c5504);
        assert_eq!(UI_SET_EVBIT, 0x40045564);
        assert_eq!(UI_SET_FFBIT, 0x4004556b);
        assert_eq!(UI_BEGIN_FF_UPLOAD, 0xc06855c8);
        assert_eq!(UI_END_FF_UPLOAD, 0x406855c9);
        assert_eq!(UI_BEGIN_FF_ERASE, 0xc00c55ca);
        assert_eq!(UI_END_FF_ERASE, 0x400c55cb);
        assert_eq!(UI_DEV_CREATE, 0x5501);
    }
}
