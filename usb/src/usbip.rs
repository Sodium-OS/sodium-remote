// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The USB/IP wire format, as Linux's vhci-hcd and usbip-win2 speak it.
//!
//! The computer's virtual host controller writes commands (`CMD_SUBMIT`, `CMD_UNLINK`)
//! into a stream socket; the device's side answers with `RET_SUBMIT` and `RET_UNLINK`.
//! The computer only has to cut that stream into frames ([`Framer`]) and forward them;
//! the client decodes commands ([`Command::decode`]) and encodes replies ([`Reply::encode`]).
//!
//! All fields are big-endian. Every frame starts with the 48-byte header: the 20-byte
//! basic header (command, seqnum, devid, direction, ep) and 28 bytes that depend on
//! the command. A `CMD_SUBMIT` going out carries its buffer after the header, a
//! `RET_SUBMIT` coming in carries the data read; isochronous frames add one 16-byte
//! descriptor per packet after the data.
//!
//! The import handshake (`OP_REQ_IMPORT` / `OP_REP_IMPORT`) happens only on the computer,
//! between usbip-win2 and a local listener ([`decode_import_request`],
//! [`encode_import_reply`]). It never crosses the network: Linux takes the socket in
//! its sysfs `attach` file with no handshake at all.

use std::fmt;

pub const USBIP_VERSION: u16 = 0x0111;
pub const OP_REQ_IMPORT: u16 = 0x8003;
pub const OP_REP_IMPORT: u16 = 0x0003;

pub const CMD_SUBMIT: u32 = 1;
pub const CMD_UNLINK: u32 = 2;
pub const RET_SUBMIT: u32 = 3;
pub const RET_UNLINK: u32 = 4;

/// Every frame's fixed header.
pub const HEADER_LEN: usize = 48;
/// One isochronous packet descriptor.
pub const ISO_DESC_LEN: usize = 16;
/// `OP_REQ_IMPORT`: version, code, status, then the 32-byte bus id.
pub const IMPORT_REQUEST_LEN: usize = 40;
/// The device record in `OP_REP_IMPORT` (`struct usbip_usb_device`).
pub const DEVICE_RECORD_LEN: usize = 0x138;
/// What `number_of_packets` says on a transfer that isn't isochronous, from senders
/// that follow the protocol document; vhci-hcd sends 0. Both mean "not isochronous".
pub const NOT_ISO: u32 = 0xFFFF_FFFF;
/// The largest transfer buffer a frame may carry. A session message holds at most
/// 1 MiB, and mass storage asks for far less (vhci-hcd's disks use 120 KiB requests).
pub const MAX_TRANSFER: u32 = 1024 * 1024 - 1024;
/// USB/IP's own limit on packets in one isochronous transfer.
pub const MAX_ISO_PACKETS: u32 = 1024;

/// Linux errno values, which is what the status fields carry on every platform.
pub mod errno {
    pub const EPIPE: i32 = 32;
    pub const ENOSYS: i32 = 38;
    pub const ECONNRESET: i32 = 104;
    pub const ESHUTDOWN: i32 = 108;
    pub const ENODEV: i32 = 19;
    pub const EINVAL: i32 = 22;
}

/// `USB_SPEED_*`, as vhci-hcd's attach file and the device record take it.
pub mod speed {
    pub const LOW: u32 = 1;
    pub const FULL: u32 = 2;
    pub const HIGH: u32 = 3;
    pub const WIRELESS: u32 = 4;
    pub const SUPER: u32 = 5;
    pub const SUPER_PLUS: u32 = 6;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Error {
    /// The frame is shorter than its header says.
    Short,
    /// A command this side doesn't take (a reply where a command belongs, or garbage).
    UnknownCommand(u32),
    /// A transfer or packet count above the limits above.
    TooLarge,
    /// An import request with the wrong version or code.
    BadRequest,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Short => write!(f, "USB/IP frame cut short"),
            Error::UnknownCommand(c) => write!(f, "unknown USB/IP command {c}"),
            Error::TooLarge => write!(f, "USB/IP transfer too large"),
            Error::BadRequest => write!(f, "not a USB/IP import request"),
        }
    }
}

impl std::error::Error for Error {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    /// Host to device.
    Out,
    /// Device to host.
    In,
}

impl Direction {
    fn from_wire(v: u32) -> Direction {
        if v == 1 { Direction::In } else { Direction::Out }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct IsoPacket {
    pub offset: u32,
    pub length: u32,
    pub actual_length: u32,
    pub status: i32,
}

/// A transfer the computer asks the device for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Submit {
    pub seqnum: u32,
    pub devid: u32,
    pub direction: Direction,
    /// The endpoint number, 0 to 15, without the direction bit.
    pub ep: u8,
    pub transfer_flags: u32,
    pub buffer_length: u32,
    pub start_frame: i32,
    /// Isochronous packets; empty for every other transfer.
    pub iso: Vec<IsoPacket>,
    pub interval: i32,
    pub setup: [u8; 8],
    /// The buffer of an OUT transfer; empty for IN.
    pub data: Vec<u8>,
}

impl Submit {
    /// The endpoint address as USB writes it: the number, with 0x80 for IN.
    pub fn endpoint_address(&self) -> u8 {
        self.ep | if self.direction == Direction::In { 0x80 } else { 0 }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    Submit(Submit),
    /// Cancel the transfer numbered `target`; `seqnum` numbers this request itself.
    Unlink { seqnum: u32, target: u32 },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Reply {
    /// A transfer finished. `data` is what an IN transfer read (for isochronous, each
    /// packet's bytes back to back); `actual_length` is its length, or how much an OUT
    /// transfer wrote.
    Submit { seqnum: u32, status: i32, actual_length: u32, start_frame: i32, error_count: i32, iso: Vec<IsoPacket>, data: Vec<u8> },
    /// An unlink was handled. `status` is `-ECONNRESET` when the transfer was cancelled,
    /// 0 when it had already finished.
    Unlink { seqnum: u32, status: i32 },
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    u32::from_be_bytes([b[at], b[at + 1], b[at + 2], b[at + 3]])
}

fn u16_at(b: &[u8], at: usize) -> u16 {
    u16::from_be_bytes([b[at], b[at + 1]])
}

/// The number of isochronous packets a submit header announces.
fn iso_count(number_of_packets: u32) -> Result<usize, Error> {
    match number_of_packets {
        0 | NOT_ISO => Ok(0),
        n if n > MAX_ISO_PACKETS => Err(Error::TooLarge),
        n => Ok(n as usize),
    }
}

/// How long the command frame starting with this header is, payload included.
pub fn command_len(header: &[u8; HEADER_LEN]) -> Result<usize, Error> {
    match u32_at(header, 0) {
        CMD_SUBMIT => {
            let buffer = u32_at(header, 24);
            if buffer > MAX_TRANSFER {
                return Err(Error::TooLarge);
            }
            let out = Direction::from_wire(u32_at(header, 12)) == Direction::Out;
            let data = if out { buffer as usize } else { 0 };
            Ok(HEADER_LEN + data + iso_count(u32_at(header, 32))? * ISO_DESC_LEN)
        }
        CMD_UNLINK => Ok(HEADER_LEN),
        other => Err(Error::UnknownCommand(other)),
    }
}

impl Command {
    /// Decodes one whole command frame, as [`Framer`] cuts them.
    pub fn decode(b: &[u8]) -> Result<Command, Error> {
        let header: &[u8; HEADER_LEN] = b.get(..HEADER_LEN).ok_or(Error::Short)?.try_into().unwrap();
        let len = command_len(header)?;
        if b.len() < len {
            return Err(Error::Short);
        }
        let seqnum = u32_at(b, 4);
        match u32_at(b, 0) {
            CMD_UNLINK => Ok(Command::Unlink { seqnum, target: u32_at(b, 20) }),
            _ => {
                let direction = Direction::from_wire(u32_at(b, 12));
                let buffer_length = u32_at(b, 24);
                let packets = iso_count(u32_at(b, 32))?;
                let mut at = HEADER_LEN;
                let data = if direction == Direction::Out {
                    at += buffer_length as usize;
                    b[HEADER_LEN..at].to_vec()
                } else {
                    Vec::new()
                };
                let iso = (0..packets)
                    .map(|i| {
                        let d = at + i * ISO_DESC_LEN;
                        IsoPacket { offset: u32_at(b, d), length: u32_at(b, d + 4), actual_length: u32_at(b, d + 8), status: u32_at(b, d + 12) as i32 }
                    })
                    .collect();
                Ok(Command::Submit(Submit {
                    seqnum,
                    devid: u32_at(b, 8),
                    direction,
                    ep: (u32_at(b, 16) & 0x0f) as u8,
                    transfer_flags: u32_at(b, 20),
                    buffer_length,
                    start_frame: u32_at(b, 28) as i32,
                    iso,
                    interval: u32_at(b, 36) as i32,
                    setup: b[40..48].try_into().unwrap(),
                    data,
                }))
            }
        }
    }

    pub fn seqnum(&self) -> u32 {
        match self {
            Command::Submit(s) => s.seqnum,
            Command::Unlink { seqnum, .. } => *seqnum,
        }
    }

    /// Encodes the frame, as the computer's controller would write it. The client never
    /// sends commands; this is for tests and tools.
    pub fn encode(&self) -> Vec<u8> {
        let mut b = Vec::with_capacity(HEADER_LEN);
        match self {
            Command::Unlink { seqnum, target } => {
                for v in [CMD_UNLINK, *seqnum, 0, 0, 0, *target] {
                    b.extend_from_slice(&v.to_be_bytes());
                }
                b.resize(HEADER_LEN, 0);
            }
            Command::Submit(s) => {
                let dir = if s.direction == Direction::In { 1 } else { 0 };
                let packets = if s.iso.is_empty() { 0 } else { s.iso.len() as u32 };
                for v in [CMD_SUBMIT, s.seqnum, s.devid, dir, s.ep as u32, s.transfer_flags, s.buffer_length, s.start_frame as u32, packets, s.interval as u32] {
                    b.extend_from_slice(&v.to_be_bytes());
                }
                b.extend_from_slice(&s.setup);
                b.extend_from_slice(&s.data);
                put_iso(&mut b, &s.iso);
            }
        }
        b
    }
}

fn put_iso(b: &mut Vec<u8>, iso: &[IsoPacket]) {
    for p in iso {
        for v in [p.offset, p.length, p.actual_length, p.status as u32] {
            b.extend_from_slice(&v.to_be_bytes());
        }
    }
}

impl Reply {
    /// Encodes the frame the computer's controller reads. The basic header's devid,
    /// direction and endpoint stay zero, as Linux's own usbip-host leaves them: the
    /// controller matches a reply by its sequence number alone.
    pub fn encode(&self) -> Vec<u8> {
        let mut b = Vec::with_capacity(HEADER_LEN);
        match self {
            Reply::Unlink { seqnum, status } => {
                for v in [RET_UNLINK, *seqnum, 0, 0, 0, *status as u32] {
                    b.extend_from_slice(&v.to_be_bytes());
                }
                b.resize(HEADER_LEN, 0);
            }
            Reply::Submit { seqnum, status, actual_length, start_frame, error_count, iso, data } => {
                let packets = if iso.is_empty() { 0 } else { iso.len() as u32 };
                for v in [RET_SUBMIT, *seqnum, 0, 0, 0, *status as u32, *actual_length, *start_frame as u32, packets, *error_count as u32] {
                    b.extend_from_slice(&v.to_be_bytes());
                }
                b.resize(HEADER_LEN, 0);
                b.extend_from_slice(data);
                put_iso(&mut b, iso);
            }
        }
        b
    }

    pub fn seqnum(&self) -> u32 {
        match self {
            Reply::Submit { seqnum, .. } | Reply::Unlink { seqnum, .. } => *seqnum,
        }
    }

    /// A transfer that failed with `errno` before moving any data.
    pub fn failed(seqnum: u32, errno: i32) -> Reply {
        Reply::Submit { seqnum, status: -errno, actual_length: 0, start_frame: 0, error_count: 0, iso: Vec::new(), data: Vec::new() }
    }
}

/// Cuts the byte stream from the computer's controller into whole command frames.
#[derive(Default)]
pub struct Framer {
    buf: Vec<u8>,
}

impl Framer {
    pub fn new() -> Framer {
        Framer::default()
    }

    pub fn push(&mut self, bytes: &[u8]) {
        self.buf.extend_from_slice(bytes);
    }

    /// The next whole frame, or `None` until more bytes arrive. An error means the
    /// stream is broken past repair: detach the device.
    pub fn next_frame(&mut self) -> Result<Option<Vec<u8>>, Error> {
        let Some(header) = self.buf.get(..HEADER_LEN) else { return Ok(None) };
        let len = command_len(header.try_into().unwrap())?;
        if self.buf.len() < len {
            return Ok(None);
        }
        let rest = self.buf.split_off(len);
        Ok(Some(std::mem::replace(&mut self.buf, rest)))
    }
}

/// What usbip-win2 learns about the device when it imports it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ExportedDevice {
    /// The sysfs path on a real exporter; anything readable here.
    pub path: String,
    /// Must be the bus id the import asked for.
    pub busid: String,
    pub busnum: u32,
    pub devnum: u32,
    pub speed: u32,
    pub vendor: u16,
    pub product: u16,
    pub bcd_device: u16,
    pub class: u8,
    pub subclass: u8,
    pub protocol: u8,
    pub configuration_value: u8,
    pub num_configurations: u8,
    pub num_interfaces: u8,
}

impl ExportedDevice {
    /// The `devid` the controller stamps on this device's commands.
    pub fn devid(&self) -> u32 {
        (self.busnum << 16) | (self.devnum & 0xffff)
    }
}

/// Reads an `OP_REQ_IMPORT` and returns the bus id it asks for.
pub fn decode_import_request(b: &[u8]) -> Result<String, Error> {
    let b = b.get(..IMPORT_REQUEST_LEN).ok_or(Error::Short)?;
    if u16_at(b, 0) != USBIP_VERSION || u16_at(b, 2) != OP_REQ_IMPORT {
        return Err(Error::BadRequest);
    }
    let id = &b[8..40];
    let end = id.iter().position(|&c| c == 0).unwrap_or(id.len());
    Ok(String::from_utf8_lossy(&id[..end]).into_owned())
}

fn put_str(b: &mut Vec<u8>, s: &str, len: usize) {
    // Always leaves a NUL at the end.
    let bytes = &s.as_bytes()[..s.len().min(len - 1)];
    b.extend_from_slice(bytes);
    b.resize(b.len() + len - bytes.len(), 0);
}

/// `OP_REP_IMPORT`: the device record when the import is accepted; the bare 8-byte
/// header with an error status when it isn't.
pub fn encode_import_reply(device: Option<&ExportedDevice>) -> Vec<u8> {
    let mut b = Vec::with_capacity(8 + DEVICE_RECORD_LEN);
    b.extend_from_slice(&USBIP_VERSION.to_be_bytes());
    b.extend_from_slice(&OP_REP_IMPORT.to_be_bytes());
    b.extend_from_slice(&(if device.is_some() { 0u32 } else { 1 }).to_be_bytes());
    if let Some(d) = device {
        put_str(&mut b, &d.path, 256);
        put_str(&mut b, &d.busid, 32);
        for v in [d.busnum, d.devnum, d.speed] {
            b.extend_from_slice(&v.to_be_bytes());
        }
        for v in [d.vendor, d.product, d.bcd_device] {
            b.extend_from_slice(&v.to_be_bytes());
        }
        b.extend_from_slice(&[d.class, d.subclass, d.protocol, d.configuration_value, d.num_configurations, d.num_interfaces]);
    }
    b
}

#[cfg(test)]
mod tests {
    use super::*;

    fn submit(direction: Direction, data: Vec<u8>, length: u32) -> Submit {
        Submit {
            seqnum: 7,
            devid: 0x0001_0002,
            direction,
            ep: 2,
            transfer_flags: 0,
            buffer_length: length,
            start_frame: 0,
            iso: Vec::new(),
            interval: 0,
            setup: [0; 8],
            data,
        }
    }

    #[test]
    fn submit_out_layout_matches_vhci() {
        let s = submit(Direction::Out, vec![0xaa, 0xbb, 0xcc], 3);
        let b = Command::Submit(s.clone()).encode();
        assert_eq!(b.len(), HEADER_LEN + 3);
        assert_eq!(&b[0..4], &[0, 0, 0, 1]); // CMD_SUBMIT
        assert_eq!(&b[4..8], &[0, 0, 0, 7]); // seqnum
        assert_eq!(&b[8..12], &[0, 1, 0, 2]); // devid
        assert_eq!(&b[12..16], &[0, 0, 0, 0]); // OUT
        assert_eq!(&b[16..20], &[0, 0, 0, 2]); // ep
        assert_eq!(&b[24..28], &[0, 0, 0, 3]); // buffer length
        assert_eq!(&b[48..], &[0xaa, 0xbb, 0xcc]);
        assert_eq!(Command::decode(&b), Ok(Command::Submit(s)));
    }

    #[test]
    fn submit_in_carries_no_data() {
        let s = submit(Direction::In, Vec::new(), 512);
        let b = Command::Submit(s.clone()).encode();
        assert_eq!(b.len(), HEADER_LEN);
        let Ok(Command::Submit(d)) = Command::decode(&b) else { panic!() };
        assert_eq!(d, s);
        assert_eq!(d.endpoint_address(), 0x82);
    }

    #[test]
    fn not_iso_marker_means_no_descriptors() {
        let mut b = Command::Submit(submit(Direction::In, Vec::new(), 64)).encode();
        b[32..36].copy_from_slice(&NOT_ISO.to_be_bytes());
        let Ok(Command::Submit(d)) = Command::decode(&b) else { panic!() };
        assert!(d.iso.is_empty());
    }

    #[test]
    fn iso_descriptors_follow_the_data() {
        let mut s = submit(Direction::Out, vec![1; 8], 8);
        s.iso = vec![IsoPacket { offset: 0, length: 4, ..Default::default() }, IsoPacket { offset: 4, length: 4, ..Default::default() }];
        let b = Command::Submit(s.clone()).encode();
        assert_eq!(b.len(), HEADER_LEN + 8 + 2 * ISO_DESC_LEN);
        assert_eq!(Command::decode(&b), Ok(Command::Submit(s)));
    }

    #[test]
    fn unlink_round_trips() {
        let c = Command::Unlink { seqnum: 9, target: 7 };
        let b = c.encode();
        assert_eq!(b.len(), HEADER_LEN);
        assert_eq!(&b[20..24], &[0, 0, 0, 7]);
        assert_eq!(Command::decode(&b), Ok(c));
    }

    #[test]
    fn replies_leave_routing_fields_zero() {
        let r = Reply::Submit { seqnum: 7, status: 0, actual_length: 2, start_frame: 0, error_count: 0, iso: Vec::new(), data: vec![5, 6] };
        let b = r.encode();
        assert_eq!(&b[0..4], &[0, 0, 0, 3]);
        assert_eq!(&b[8..20], &[0; 12]);
        assert_eq!(&b[24..28], &[0, 0, 0, 2]);
        assert_eq!(&b[48..], &[5, 6]);
        let u = Reply::Unlink { seqnum: 9, status: -errno::ECONNRESET }.encode();
        assert_eq!(&u[0..4], &[0, 0, 0, 4]);
        assert_eq!(i32::from_be_bytes(u[20..24].try_into().unwrap()), -104);
        assert_eq!(u.len(), HEADER_LEN);
    }

    #[test]
    fn framer_cuts_a_stream_at_any_split() {
        let a = Command::Submit(submit(Direction::Out, vec![9; 100], 100)).encode();
        let b = Command::Unlink { seqnum: 8, target: 7 }.encode();
        let c = Command::Submit(submit(Direction::In, Vec::new(), 64)).encode();
        let stream: Vec<u8> = [a.clone(), b.clone(), c.clone()].concat();
        for step in [1, 7, 48, 49, 1000] {
            let mut f = Framer::new();
            let mut out = Vec::new();
            for chunk in stream.chunks(step) {
                f.push(chunk);
                while let Some(frame) = f.next_frame().unwrap() {
                    out.push(frame);
                }
            }
            assert_eq!(out, vec![a.clone(), b.clone(), c.clone()], "step {step}");
        }
    }

    #[test]
    fn framer_refuses_a_reply_or_an_oversized_transfer() {
        let mut f = Framer::new();
        f.push(&Reply::Unlink { seqnum: 1, status: 0 }.encode());
        assert_eq!(f.next_frame(), Err(Error::UnknownCommand(RET_UNLINK)));
        let mut f = Framer::new();
        f.push(&Command::Submit(submit(Direction::In, Vec::new(), MAX_TRANSFER + 1)).encode());
        assert_eq!(f.next_frame(), Err(Error::TooLarge));
    }

    #[test]
    fn import_request_and_reply() {
        let mut req = Vec::new();
        req.extend_from_slice(&USBIP_VERSION.to_be_bytes());
        req.extend_from_slice(&OP_REQ_IMPORT.to_be_bytes());
        req.extend_from_slice(&[0; 4]);
        put_str(&mut req, "3-1", 32);
        assert_eq!(decode_import_request(&req), Ok("3-1".to_string()));
        req[3] = 5;
        assert_eq!(decode_import_request(&req), Err(Error::BadRequest));

        let d = ExportedDevice { busid: "3-1".into(), busnum: 3, devnum: 1, speed: speed::HIGH, vendor: 0x0781, product: 0x5581, num_interfaces: 1, ..Default::default() };
        let r = encode_import_reply(Some(&d));
        assert_eq!(r.len(), 8 + DEVICE_RECORD_LEN);
        assert_eq!(&r[0..8], &[0x01, 0x11, 0x00, 0x03, 0, 0, 0, 0]);
        assert_eq!(&r[8 + 256..8 + 260], b"3-1\0");
        assert_eq!(&r[8 + 288..8 + 292], &[0, 0, 0, 3]); // busnum
        assert_eq!(&r[8 + 300..8 + 302], &[0x07, 0x81]); // idVendor
        assert_eq!(r[r.len() - 1], 1); // bNumInterfaces
        assert_eq!(d.devid(), 0x0003_0001);
        assert_eq!(encode_import_reply(None), vec![0x01, 0x11, 0x00, 0x03, 0, 0, 0, 1]);
    }
}
