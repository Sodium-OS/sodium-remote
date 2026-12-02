// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's game controllers through evdev (`/dev/input/event*`): every device
//! with gamepad buttons and a left stick, in the order found, up to `PAD_MAX`. Read
//! in the Xbox layout the protocol uses, from the kernel's gamepad conventions
//! (Documentation/input/gamepad.rst): face buttons by position, sticks and analog
//! triggers scaled from each device's own ranges, a hat or d-pad buttons. Rumble is
//! an `FF_RUMBLE` effect where the device takes one. The seat's ACL (logind's
//! uaccess) gives the person at the computer access to its controllers. The host's
//! own virtual pads are left out, so a host on this computer doesn't get them back.
use std::fs::{File, OpenOptions};
use std::io::Read;
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use remote_core::msg::{PAD_MAX, PadState, pad};
use remote_engine::pad::{PadReader, Slots};

const EV_SYN: u16 = 0x00;
const EV_KEY: u16 = 0x01;
const EV_ABS: u16 = 0x03;
const EV_FF: u16 = 0x15;
const SYN_DROPPED: u16 = 3;
const FF_RUMBLE: u16 = 0x50;

const ABS_X: u16 = 0x00;
const ABS_Y: u16 = 0x01;
const ABS_Z: u16 = 0x02;
const ABS_RX: u16 = 0x03;
const ABS_RY: u16 = 0x04;
const ABS_RZ: u16 = 0x05;
const ABS_HAT0X: u16 = 0x10;
const ABS_HAT0Y: u16 = 0x11;
const ABS_CNT: usize = 0x40;

const BTN_SOUTH: u16 = 0x130;
const BTN_EAST: u16 = 0x131;
const BTN_NORTH: u16 = 0x133;
const BTN_WEST: u16 = 0x134;
const BTN_TL: u16 = 0x136;
const BTN_TR: u16 = 0x137;
const BTN_TL2: u16 = 0x138;
const BTN_TR2: u16 = 0x139;
const BTN_SELECT: u16 = 0x13a;
const BTN_START: u16 = 0x13b;
const BTN_MODE: u16 = 0x13c;
const BTN_THUMBL: u16 = 0x13d;
const BTN_THUMBR: u16 = 0x13e;
const BTN_DPAD_UP: u16 = 0x220;
const BTN_DPAD_RIGHT: u16 = 0x223;
const KEY_CNT: usize = 0x300;

/// The name of a host's virtual pads, then their number (`remote_linux_media::pad::NAME`).
const HOST_PAD: &[u8] = b"Sodium Remote X-Box 360 pad ";

/// New controllers are looked for this often.
const RESCAN: Duration = Duration::from_secs(1);

// The generic ioctl encoding: dir << 30 | size << 16 | 'E' << 8 | nr.
const fn eioc(dir: u32, nr: u32, size: usize) -> u32 {
    (dir << 30) | ((size as u32) << 16) | ((b'E' as u32) << 8) | nr
}
const fn eviocgbit(ev: u16, len: usize) -> u32 {
    eioc(2, 0x20 + ev as u32, len)
}
const fn eviocgabs(abs: u16) -> u32 {
    eioc(2, 0x40 + abs as u32, std::mem::size_of::<libc::input_absinfo>())
}
const EVIOCGID: u32 = eioc(2, 0x02, std::mem::size_of::<libc::input_id>());
const NAME_LEN: usize = 256;
const EVIOCGNAME: u32 = eioc(2, 0x06, NAME_LEN);
const EVIOCGKEY: u32 = eioc(2, 0x18, KEY_CNT / 8);
const EVIOCSFF: u32 = eioc(1, 0x80, std::mem::size_of::<libc::ff_effect>());

fn ioctl<T>(f: &File, req: u32, arg: *mut T) -> bool {
    // SAFETY: each caller passes a buffer of the size its request names.
    unsafe { libc::ioctl(f.as_raw_fd(), req as _, arg) >= 0 }
}

fn bit(bits: &[u8], n: u16) -> bool {
    bits.get(n as usize / 8).is_some_and(|b| b & (1 << (n % 8)) != 0)
}

/// An axis's range, to scale it to the protocol's.
#[derive(Clone, Copy, Default)]
struct Range {
    min: i32,
    max: i32,
}

impl Range {
    /// −32768..=32767, centred.
    fn stick(self, v: i32) -> i16 {
        let span = (self.max - self.min).max(1) as i64;
        ((v.clamp(self.min, self.max) - self.min) as i64 * 65535 / span - 32768) as i16
    }
    /// 0..=255.
    fn trigger(self, v: i32) -> u8 {
        let span = (self.max - self.min).max(1) as i64;
        ((v.clamp(self.min, self.max) - self.min) as i64 * 255 / span) as u8
    }
}

/// One controller, open.
struct Device {
    path: PathBuf,
    file: File,
    ranges: [Range; ABS_CNT],
    /// Which evdev code is the Xbox X (left face button) and which Y (top): xpad
    /// reports X as BTN_X (0x133, "north") and Y as BTN_Y, the reverse of the convention.
    x_code: u16,
    y_code: u16,
    /// Digital trigger buttons, for pads with no analog triggers.
    analog_triggers: bool,
    state: PadState,
    hat: (i32, i32),
    dpad: u16,
    rumble_effect: Option<i16>,
}

impl Device {
    /// A gamepad at `path`, or None if it isn't one or can't be opened.
    fn open(path: &Path) -> Option<Device> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC)
            .open(path)
            .or_else(|_| OpenOptions::new().read(true).custom_flags(libc::O_NONBLOCK | libc::O_CLOEXEC).open(path))
            .ok()?;
        let mut keys = [0u8; KEY_CNT / 8];
        let mut abs = [0u8; ABS_CNT / 8];
        if !ioctl(&file, eviocgbit(EV_KEY, keys.len()), keys.as_mut_ptr()) || !ioctl(&file, eviocgbit(EV_ABS, abs.len()), abs.as_mut_ptr()) {
            return None;
        }
        if !bit(&keys, BTN_SOUTH) || !bit(&abs, ABS_X) || !bit(&abs, ABS_Y) {
            return None;
        }
        let mut name = [0u8; NAME_LEN];
        if ioctl(&file, EVIOCGNAME, name.as_mut_ptr()) && name.starts_with(HOST_PAD) {
            return None;
        }
        // SAFETY: plain data.
        let mut id: libc::input_id = unsafe { std::mem::zeroed() };
        ioctl(&file, EVIOCGID, &mut id);
        let xpad = id.vendor == 0x045e || driver(path).as_deref() == Some("xpad");
        let (x_code, y_code) = if xpad { (BTN_NORTH, BTN_WEST) } else { (BTN_WEST, BTN_NORTH) };
        let mut d = Device {
            path: path.to_path_buf(),
            file,
            ranges: [Range::default(); ABS_CNT],
            x_code,
            y_code,
            analog_triggers: bit(&abs, ABS_Z) && bit(&abs, ABS_RZ),
            state: PadState::default(),
            hat: (0, 0),
            dpad: 0,
            rumble_effect: None,
        };
        for code in [ABS_X, ABS_Y, ABS_RX, ABS_RY, ABS_Z, ABS_RZ, ABS_HAT0X, ABS_HAT0Y] {
            if !bit(&abs, code) {
                continue;
            }
            // SAFETY: plain data.
            let mut a: libc::input_absinfo = unsafe { std::mem::zeroed() };
            if ioctl(&d.file, eviocgabs(code), &mut a) {
                d.ranges[code as usize] = Range { min: a.minimum, max: a.maximum };
                d.abs(code, a.value);
            }
        }
        let mut held = [0u8; KEY_CNT / 8];
        if ioctl(&d.file, EVIOCGKEY, held.as_mut_ptr()) {
            for code in BTN_SOUTH..=BTN_DPAD_RIGHT {
                if bit(&held, code) {
                    d.key(code, true);
                }
            }
        }
        Some(d)
    }

    fn key(&mut self, code: u16, down: bool) {
        let b = match code {
            BTN_SOUTH => pad::A,
            BTN_EAST => pad::B,
            c if c == self.x_code => pad::X,
            c if c == self.y_code => pad::Y,
            BTN_TL => pad::LEFT_SHOULDER,
            BTN_TR => pad::RIGHT_SHOULDER,
            BTN_SELECT => pad::BACK,
            BTN_START => pad::START,
            BTN_MODE => pad::GUIDE,
            BTN_THUMBL => pad::LEFT_STICK,
            BTN_THUMBR => pad::RIGHT_STICK,
            BTN_TL2 | BTN_TR2 if !self.analog_triggers => {
                let t = if down { 255 } else { 0 };
                if code == BTN_TL2 {
                    self.state.left_trigger = t;
                } else {
                    self.state.right_trigger = t;
                }
                return;
            }
            // BTN_DPAD_UP, DOWN, LEFT, RIGHT in a row.
            BTN_DPAD_UP..=BTN_DPAD_RIGHT => {
                let b = [pad::DPAD_UP, pad::DPAD_DOWN, pad::DPAD_LEFT, pad::DPAD_RIGHT][(code - BTN_DPAD_UP) as usize];
                if down {
                    self.dpad |= b;
                } else {
                    self.dpad &= !b;
                }
                self.update_dpad();
                return;
            }
            _ => return,
        };
        if down {
            self.state.buttons |= b;
        } else {
            self.state.buttons &= !b;
        }
    }

    fn abs(&mut self, code: u16, v: i32) {
        let r = self.ranges[code as usize];
        // evdev's Y grows downwards, the protocol's up: −32768 ↔ 32767 is `!`.
        match code {
            ABS_X => self.state.left_x = r.stick(v),
            ABS_Y => self.state.left_y = !r.stick(v),
            ABS_RX => self.state.right_x = r.stick(v),
            ABS_RY => self.state.right_y = !r.stick(v),
            ABS_Z => self.state.left_trigger = r.trigger(v),
            ABS_RZ => self.state.right_trigger = r.trigger(v),
            ABS_HAT0X => {
                self.hat.0 = v.signum();
                self.update_dpad();
            }
            ABS_HAT0Y => {
                self.hat.1 = v.signum();
                self.update_dpad();
            }
            _ => {}
        }
    }

    fn update_dpad(&mut self) {
        let mut b = self.dpad;
        b |= match self.hat.0 {
            -1 => pad::DPAD_LEFT,
            1 => pad::DPAD_RIGHT,
            _ => 0,
        };
        b |= match self.hat.1 {
            -1 => pad::DPAD_UP,
            1 => pad::DPAD_DOWN,
            _ => 0,
        };
        let all = pad::DPAD_UP | pad::DPAD_DOWN | pad::DPAD_LEFT | pad::DPAD_RIGHT;
        self.state.buttons = (self.state.buttons & !all) | b;
    }

    /// Reads what's queued. False when the device went away.
    fn drain(&mut self) -> bool {
        let mut buf = [0u8; 64 * std::mem::size_of::<libc::input_event>()];
        loop {
            let n = match self.file.read(&mut buf) {
                Ok(0) => return false,
                Ok(n) => n,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => return true,
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(_) => return false,
            };
            let size = std::mem::size_of::<libc::input_event>();
            for chunk in buf[..n - n % size].chunks_exact(size) {
                // SAFETY: a whole input_event, read unaligned.
                let e: libc::input_event = unsafe { std::ptr::read_unaligned(chunk.as_ptr().cast()) };
                match e.type_ {
                    EV_KEY => self.key(e.code, e.value != 0),
                    EV_ABS => self.abs(e.code, e.value),
                    // Events were lost: what's held is read again.
                    EV_SYN if e.code == SYN_DROPPED => {
                        if let Some(d) = Device::open(&self.path) {
                            self.state = d.state;
                            self.hat = d.hat;
                            self.dpad = d.dpad;
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    fn rumble(&mut self, low: u16, high: u16) {
        let play = |f: &File, id: i16, on: bool| {
            // SAFETY: plain data.
            let mut e: libc::input_event = unsafe { std::mem::zeroed() };
            e.type_ = EV_FF;
            e.code = id as u16;
            e.value = on as i32;
            // SAFETY: one input_event.
            unsafe { libc::write(f.as_raw_fd(), (&e as *const libc::input_event).cast(), std::mem::size_of_val(&e)) };
        };
        if low == 0 && high == 0 {
            if let Some(id) = self.rumble_effect {
                play(&self.file, id, false);
            }
            return;
        }
        // SAFETY: plain data.
        let mut fx: libc::ff_effect = unsafe { std::mem::zeroed() };
        fx.type_ = FF_RUMBLE;
        fx.id = self.rumble_effect.unwrap_or(-1);
        // The union's FF_RUMBLE member. Length 0: until stopped.
        // SAFETY: the union is at least as big and as aligned as ff_rumble_effect.
        let r = unsafe { &mut *(fx.u.as_mut_ptr() as *mut libc::ff_rumble_effect) };
        r.strong_magnitude = low;
        r.weak_magnitude = high;
        if ioctl(&self.file, EVIOCSFF, &mut fx) {
            self.rumble_effect = Some(fx.id);
            play(&self.file, fx.id, true);
        }
    }
}

/// The kernel driver of an event device, from sysfs.
fn driver(path: &Path) -> Option<String> {
    let name = path.file_name()?.to_str()?;
    let link = std::fs::read_link(format!("/sys/class/input/{name}/device/device/driver")).ok()?;
    Some(link.file_name()?.to_string_lossy().into_owned())
}

#[derive(Default)]
pub struct EvdevPads {
    slots: [Option<Device>; PAD_MAX as usize],
    next_scan: Option<Instant>,
}

impl EvdevPads {
    fn scan(&mut self) {
        let Ok(dir) = std::fs::read_dir("/dev/input") else { return };
        let mut paths: Vec<PathBuf> = dir
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.file_name().and_then(|n| n.to_str()).is_some_and(|n| n.starts_with("event")))
            .filter(|p| !self.slots.iter().flatten().any(|d| &d.path == p))
            .collect();
        paths.sort_by_key(|p| p.file_name().and_then(|n| n.to_str()).and_then(|n| n[5..].parse::<u32>().ok()));
        for p in paths {
            let Some(free) = self.slots.iter().position(Option::is_none) else { return };
            if let Some(d) = Device::open(&p) {
                eprintln!("remote-client: game controller {} at {}", free + 1, p.display());
                self.slots[free] = Some(d);
            }
        }
    }
}

impl PadReader for EvdevPads {
    fn read(&mut self, out: &mut Slots) {
        let now = Instant::now();
        if self.next_scan.is_none_or(|t| now >= t) {
            self.next_scan = Some(now + RESCAN);
            self.scan();
        }
        for (slot, out) in self.slots.iter_mut().zip(out.iter_mut()) {
            if let Some(d) = slot {
                if d.drain() {
                    *out = Some(d.state);
                } else {
                    *slot = None;
                }
            }
        }
    }

    fn rumble(&mut self, id: u8, low: u16, high: u16) {
        if let Some(Some(d)) = self.slots.get_mut(id as usize) {
            d.rumble(low, high);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn axes_scale_to_the_protocols_ranges() {
        let s = Range { min: 0, max: 255 };
        assert_eq!(s.stick(0), -32768);
        assert_eq!(s.stick(255), 32767);
        let x = Range { min: -32768, max: 32767 };
        assert_eq!(x.stick(-32768), -32768);
        assert_eq!(x.stick(32767), 32767);
        assert_eq!(x.stick(0), 0);
        assert_eq!(!x.stick(32767), -32768, "evdev down is protocol down");
        assert_eq!(Range { min: 0, max: 1023 }.trigger(1023), 255);
        assert_eq!(Range { min: 0, max: 1023 }.trigger(0), 0);
    }
}

#[cfg(all(test, target_arch = "x86_64"))]
mod ioctl_tests {
    use super::*;

    #[test]
    fn the_ioctls_are_the_kernel_headers_values() {
        // From <linux/input.h>, printed by a C program on x86_64.
        assert_eq!(eviocgbit(EV_KEY, KEY_CNT / 8), 0x80604521);
        assert_eq!(eviocgabs(ABS_Y), 0x80184541);
        assert_eq!(EVIOCGID, 0x80084502);
        assert_eq!(EVIOCGNAME, 0x81004506);
        assert_eq!(EVIOCGKEY, 0x80604518);
        assert_eq!(EVIOCSFF, 0x40304580);
    }
}
