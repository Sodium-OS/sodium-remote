// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! What USB redirection says inside a session, on the reliable control channel.
//!
//! - Control kind [`USB_KIND`]: a [`UsbMsg`] (postcard, like the core's `Msg`).
//! - Control kind [`USB_DATA_KIND`]: one USB/IP frame for one attached device, behind
//!   the device's id as a big-endian `u32` ([`encode_data`]). Commands go from the
//!   computer to the client, replies back.
//!
//! A peer that doesn't know these kinds drops them unread, so they need no session
//! version bump. The client starts with `Hello`; the computer answers `Ready`, and
//! only then does the client offer devices.
//!
//! The data frames share the control channel's 1 MiB message limit and its window
//! with everything else. That is enough to prove the path with a keyboard or a disk;
//! a dedicated bulk channel is the planned step after.

use serde::{Deserialize, Serialize};

pub const USB_KIND: u8 = 2;
pub const USB_DATA_KIND: u8 = 3;
/// This build's USB message version. Appended variants keep it; changed fields bump it.
pub const VERSION: u16 = 1;

/// The speed a device runs at, which picks the computer's port (USB 2 or USB 3).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Speed {
    Low,
    Full,
    High,
    Super,
    SuperPlus,
}

impl Speed {
    /// `USB_SPEED_*`, for vhci-hcd and the import record.
    pub fn usbip(self) -> u32 {
        use crate::usbip::speed;
        match self {
            Speed::Low => speed::LOW,
            Speed::Full => speed::FULL,
            Speed::High => speed::HIGH,
            Speed::Super => speed::SUPER,
            Speed::SuperPlus => speed::SUPER_PLUS,
        }
    }

    pub fn is_super(self) -> bool {
        matches!(self, Speed::Super | Speed::SuperPlus)
    }
}

/// A device the client offers to attach.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceInfo {
    /// The client's number for the device, unique within the session.
    pub id: u32,
    pub vendor: u16,
    pub product: u16,
    pub bcd_device: u16,
    pub class: u8,
    pub subclass: u8,
    pub protocol: u8,
    pub speed: Speed,
    pub configuration: u8,
    pub num_configurations: u8,
    pub num_interfaces: u8,
    /// Manufacturer and product strings as the device gives them, for the notice the
    /// computer shows. Untrusted: shown, never interpreted.
    pub name: String,
}

impl DeviceInfo {
    /// Hubs are refused: what's behind one would reach the computer unseen.
    pub fn is_hub(&self) -> bool {
        self.class == 0x09
    }
}

/// Why the computer turned an attach (or the whole feature) down.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Refusal {
    /// The computer's owner hasn't turned USB devices on for paired devices.
    Off,
    /// A view-only session never attaches devices.
    ViewOnly,
    /// Hubs aren't attached.
    Hub,
    /// The computer has no free virtual port of the right speed.
    NoPort,
    /// The computer can't attach devices: no vhci-hcd, no usbip-win2, or a Mac.
    Unsupported,
    /// The attach failed on the computer.
    Failed,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum UsbMsg {
    /// Client → computer: it can redirect devices, speaking this version.
    Hello { version: u16 },
    /// Computer → client: whether it will attach devices, and if not, why.
    Ready { version: u16, refusal: Option<Refusal> },
    /// Client → computer: attach this device.
    Offer(DeviceInfo),
    /// Computer → client: attached; USB/IP commands for `id` follow.
    Attached { id: u32 },
    Refused { id: u32, refusal: Refusal },
    /// Either side: take the device off. The computer detaches its virtual port; the
    /// client releases the device to the phone or tablet.
    Detach { id: u32 },
    /// Client → computer: the device was unplugged or lost.
    Gone { id: u32 },
}

impl UsbMsg {
    pub fn encode(&self) -> Vec<u8> {
        postcard::to_allocvec(self).expect("UsbMsg always encodes")
    }

    /// `None` for a message this build can't read (a newer peer's variant).
    pub fn decode(b: &[u8]) -> Option<UsbMsg> {
        postcard::from_bytes(b).ok()
    }
}

/// A data message: the device's id, then one USB/IP frame.
pub fn encode_data(id: u32, frame: &[u8]) -> Vec<u8> {
    let mut b = Vec::with_capacity(4 + frame.len());
    b.extend_from_slice(&id.to_be_bytes());
    b.extend_from_slice(frame);
    b
}

pub fn decode_data(b: &[u8]) -> Option<(u32, &[u8])> {
    let id = u32::from_be_bytes(b.get(..4)?.try_into().ok()?);
    Some((id, &b[4..]))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stick() -> DeviceInfo {
        DeviceInfo {
            id: 1,
            vendor: 0x0781,
            product: 0x5581,
            bcd_device: 0x0100,
            class: 0,
            subclass: 0,
            protocol: 0,
            speed: Speed::Super,
            configuration: 1,
            num_configurations: 1,
            num_interfaces: 1,
            name: "SanDisk Ultra".into(),
        }
    }

    #[test]
    fn messages_round_trip() {
        for m in [
            UsbMsg::Hello { version: VERSION },
            UsbMsg::Ready { version: VERSION, refusal: Some(Refusal::Off) },
            UsbMsg::Offer(stick()),
            UsbMsg::Attached { id: 1 },
            UsbMsg::Refused { id: 1, refusal: Refusal::Hub },
            UsbMsg::Detach { id: 1 },
            UsbMsg::Gone { id: 1 },
        ] {
            assert_eq!(UsbMsg::decode(&m.encode()), Some(m));
        }
    }

    #[test]
    fn an_unknown_variant_reads_as_none() {
        assert_eq!(UsbMsg::decode(&[200]), None);
    }

    #[test]
    fn data_frames_carry_the_device_id() {
        let b = encode_data(0x0102_0304, &[9, 8]);
        assert_eq!(b, vec![1, 2, 3, 4, 9, 8]);
        assert_eq!(decode_data(&b), Some((0x0102_0304, &[9u8, 8][..])));
        assert_eq!(decode_data(&[1, 2]), None);
    }

    #[test]
    fn hubs_and_speeds() {
        let mut d = stick();
        assert!(!d.is_hub());
        d.class = 9;
        assert!(d.is_hub());
        assert!(Speed::Super.is_super());
        assert_eq!(Speed::High.usbip(), 3);
    }
}
