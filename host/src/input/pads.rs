// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's game controllers as uinput Xbox 360 pads (`remote_linux_media::pad`),
//! beside the plugin's keyboard and pointer: games read them through evdev, SDL or
//! Steam, not through the compositor. Rumble goes back to the client as `Msg::PadRumble`.
use remote_core::connect::Host;
use remote_core::msg::{self, Msg, PAD_MAX};
use remote_linux_media::pad::{Pad, State};

#[derive(Default)]
pub struct Pads {
    pads: [Option<Pad>; PAD_MAX as usize],
    /// A pad couldn't be made (no access to /dev/uinput): said once, not tried again
    /// until the pads are cleared.
    failed: bool,
}

impl Pads {
    /// Pad `s.id` now reads `s`, plugged in on first use.
    pub fn set(&mut self, s: &msg::PadState, host: &Host) {
        let Some(slot) = self.pads.get_mut(s.id as usize) else { return };
        if slot.is_none() {
            if self.failed {
                return;
            }
            let (host, id) = (host.clone(), s.id);
            match Pad::open(id, Box::new(move |low, high| _ = host.send(&Msg::PadRumble { id, low, high }))) {
                Ok(p) => *slot = Some(p),
                Err(e) => {
                    eprintln!("remoted: no game controller ({e}; a udev rule has to give remoted access to /dev/uinput)");
                    self.failed = true;
                    return;
                }
            }
        }
        let state = State {
            buttons: s.buttons,
            left_trigger: s.left_trigger,
            right_trigger: s.right_trigger,
            left_x: s.left_x,
            left_y: s.left_y,
            right_x: s.right_x,
            right_y: s.right_y,
        };
        if let Err(e) = slot.as_mut().unwrap().set(&state) {
            eprintln!("remoted: game controller {}: {e}", s.id + 1);
        }
    }

    /// The client's pad `id` went away.
    pub fn remove(&mut self, id: u8) {
        if let Some(p) = self.pads.get_mut(id as usize) {
            p.take();
        }
    }

    /// Every pad at rest (`ReleaseAll`, a lost connection): plugged in still, so a
    /// game doesn't see it go if the client comes back.
    pub fn at_rest(&mut self) {
        for p in self.pads.iter_mut().flatten() {
            let _ = p.set(&State::default());
        }
    }

    /// The session ended: every pad unplugged.
    pub fn clear(&mut self) {
        *self = Pads::default();
    }
}
