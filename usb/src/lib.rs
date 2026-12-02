// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! USB redirection: a USB device plugged into the phone, tablet or computer the user
//! is at shows up on the remote computer as if it were plugged in there.
//!
//! The remote computer runs a virtual USB host controller (vhci-hcd on Linux,
//! usbip-win2 on Windows) that speaks USB/IP. Its commands travel through the session
//! to the client, which runs them on the real device and sends the results back.
//!
//! - [`usbip`]: the USB/IP frames, and cutting the controller's stream into them.
//! - [`msg`]: what the two sides say in the session (offer, attach, detach) and how
//!   frames ride along.
//! - [`stub`]: the client's engine for one device, over a platform [`stub::Backend`].
//! - [`vhci`]: attaching and detaching on a Linux computer.
//!
//! See docs/reference/usb.md for the design.

pub mod msg;
pub mod stub;
pub mod usbip;
pub mod vhci;
