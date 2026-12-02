// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's game controllers as uinput Xbox 360 pads (`remote_linux_media::pad`).
use anyhow::{Context, Result};
use remote_core::msg::{self, PAD_MAX};
use remote_linux_media::pad::{Pad, State};

use crate::backend::{Pads, RumbleSink};

pub struct UinputPads {
    pads: [Option<Pad>; PAD_MAX as usize],
    rumble: RumbleSink,
}

impl UinputPads {
    /// Checks `/dev/uinput` can be written before any pad is made, so a missing udev
    /// rule shows once and plainly.
    pub fn open(rumble: RumbleSink) -> Result<UinputPads> {
        std::fs::OpenOptions::new()
            .write(true)
            .open("/dev/uinput")
            .context("can't open /dev/uinput (a udev rule has to give this user access to it)")?;
        Ok(UinputPads { pads: Default::default(), rumble })
    }
}

impl Pads for UinputPads {
    fn set(&mut self, s: &msg::PadState) -> Result<()> {
        let slot = &mut self.pads[s.id as usize];
        if slot.is_none() {
            let (rumble, id) = (self.rumble.clone(), s.id);
            *slot = Some(Pad::open(id, Box::new(move |low, high| rumble(id, low, high))).context("uinput")?);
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
        Ok(slot.as_mut().unwrap().set(&state)?)
    }

    fn remove(&mut self, id: u8) {
        if let Some(p) = self.pads.get_mut(id as usize) {
            p.take();
        }
    }
}
