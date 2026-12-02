// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's game controllers as Xbox 360 pads on ViGEmBus (the virtual gamepad
//! bus driver, installed separately). Games see them as XInput controllers; the
//! rumble they set comes back through ViGEm's notifications.
use anyhow::{Context, Result};
use remote_core::msg::{self, PAD_MAX};
use vigem_client::{Client, TargetId, XButtons, XGamepad, Xbox360Wired};

use crate::backend::{Pads, RumbleSink};

pub struct VigemPads {
    client: Client,
    pads: [Option<Xbox360Wired<Client>>; PAD_MAX as usize],
    rumble: RumbleSink,
}

/// ViGEmBus is installed and answers.
pub fn bus_installed() -> bool {
    Client::connect().is_ok()
}

impl VigemPads {
    pub fn open(rumble: RumbleSink) -> Result<VigemPads> {
        let client = Client::connect().map_err(|e| match e {
            vigem_client::Error::BusNotFound => anyhow::anyhow!("ViGEmBus isn't installed"),
            e => anyhow::anyhow!("ViGEmBus: {e}"),
        })?;
        Ok(VigemPads { client, pads: Default::default(), rumble })
    }

    fn plug(&self, id: u8) -> Result<Xbox360Wired<Client>> {
        let mut t = Xbox360Wired::new(self.client.try_clone()?, TargetId::XBOX360_WIRED);
        t.plugin()?;
        t.wait_ready()?;
        // The notification thread ends when the target is dropped (the request is aborted).
        let rumble = self.rumble.clone();
        let mut last = None;
        t.request_notification()?.spawn_thread(move |_, n| {
            let m = (n.large_motor, n.small_motor);
            if last != Some(m) {
                last = Some(m);
                rumble(id, m.0 as u16 * 257, m.1 as u16 * 257);
            }
        });
        Ok(t)
    }
}

impl Pads for VigemPads {
    fn set(&mut self, s: &msg::PadState) -> Result<()> {
        let i = s.id as usize;
        if self.pads[i].is_none() {
            self.pads[i] = Some(self.plug(s.id).context("ViGEmBus")?);
        }
        let g = XGamepad {
            buttons: XButtons { raw: s.buttons },
            left_trigger: s.left_trigger,
            right_trigger: s.right_trigger,
            thumb_lx: s.left_x,
            thumb_ly: s.left_y,
            thumb_rx: s.right_x,
            thumb_ry: s.right_y,
        };
        self.pads[i].as_mut().unwrap().update(&g)?;
        Ok(())
    }

    fn remove(&mut self, id: u8) {
        if let Some(p) = self.pads.get_mut(id as usize) {
            p.take();
        }
    }
}
