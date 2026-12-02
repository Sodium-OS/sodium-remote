// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Keys travel as USB HID usages; Wayland gives the client evdev keycodes.
//! The table is the core's, shared with the Android client.

pub use remote_core::hid::{evdev_to_hid, hid_to_evdev};
