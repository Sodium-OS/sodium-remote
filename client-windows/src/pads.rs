// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's game controllers through XInput: Xbox pads, and any other pad that
//! Steam Input or a driver presents as one. XInput's layout is the protocol's, so a
//! state goes as read. Slots with nothing in them are looked at once a second only:
//! XInput is slow to answer for an empty slot.
use std::time::{Duration, Instant};

use remote_core::msg::{PAD_MAX, PadState};
use remote_engine::pad::{PadReader, Slots};
use windows::Win32::UI::Input::XboxController::{XINPUT_STATE, XINPUT_VIBRATION, XInputGetState, XInputSetState};

const ERROR_SUCCESS: u32 = 0;
const EMPTY_RECHECK: Duration = Duration::from_secs(1);

#[derive(Default)]
pub struct XInputPads {
    /// When an empty slot is looked at next.
    next_check: [Option<Instant>; PAD_MAX as usize],
}

impl PadReader for XInputPads {
    fn read(&mut self, out: &mut Slots) {
        let now = Instant::now();
        for (i, slot) in out.iter_mut().enumerate() {
            if self.next_check[i].is_some_and(|t| now < t) {
                continue;
            }
            let mut st = XINPUT_STATE::default();
            // SAFETY: one XINPUT_STATE for XInput to fill.
            if unsafe { XInputGetState(i as u32, &mut st) } != ERROR_SUCCESS {
                self.next_check[i] = Some(now + EMPTY_RECHECK);
                continue;
            }
            self.next_check[i] = None;
            let g = st.Gamepad;
            *slot = Some(PadState {
                id: i as u8,
                buttons: g.wButtons.0,
                left_trigger: g.bLeftTrigger,
                right_trigger: g.bRightTrigger,
                left_x: g.sThumbLX,
                left_y: g.sThumbLY,
                right_x: g.sThumbRX,
                right_y: g.sThumbRY,
            });
        }
    }

    fn rumble(&mut self, id: u8, low: u16, high: u16) {
        let v = XINPUT_VIBRATION { wLeftMotorSpeed: low, wRightMotorSpeed: high };
        // SAFETY: one XINPUT_VIBRATION; an empty slot just fails.
        unsafe { XInputSetState(id as u32, &v) };
    }
}
