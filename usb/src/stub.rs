// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The client's side of one attached device: it turns the computer's USB/IP commands
//! into transfers on the real device and the results back into replies.
//!
//! The platform part is a [`Backend`]: usbfs on Android and Linux (the descriptor
//! Android's `UsbDeviceConnection` hands over is a usbfs one), whatever a later client
//! needs elsewhere. The backend runs transfers asynchronously and hands each result to
//! [`Stub::complete`].
//!
//! It follows what Linux's own usbip-host does, so the computer's controller sees the
//! behaviour it was written against:
//!
//! - Standard requests that change the device's state (`SET_CONFIGURATION`,
//!   `SET_INTERFACE`, `CLEAR_FEATURE(ENDPOINT_HALT)`, a port reset) go to the backend's
//!   own calls, because the OS on the phone must know about them; a raw control
//!   transfer would leave its idea of the device wrong. `SET_ADDRESS` is answered
//!   without touching the device, which already has its address.
//! - An unlink of a transfer still running cancels it, and its result comes back as
//!   `RET_UNLINK` (numbered by the unlink) instead of `RET_SUBMIT`. An unlink of one
//!   already answered gets `RET_UNLINK` with status 0 at once.
//! - Isochronous transfers (webcams, audio interfaces) are refused with `-ENOSYS` in
//!   this first build.

use std::collections::HashMap;

use crate::usbip::{Command, Direction, Error, Reply, Submit, errno};

/// One transfer for the backend to run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Transfer {
    /// Hand it back in the [`Completion`].
    pub seqnum: u32,
    /// The endpoint address: number, with 0x80 for IN. 0x00 or 0x80 is the control pipe.
    pub endpoint: u8,
    /// The setup packet of a control transfer.
    pub setup: Option<[u8; 8]>,
    /// What an OUT transfer writes.
    pub data: Vec<u8>,
    /// How much an IN transfer may read.
    pub length: u32,
    /// `URB_*` flags from the computer (short-not-ok, zero-packet).
    pub flags: u32,
}

/// A finished transfer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Completion {
    pub seqnum: u32,
    /// 0, or a negative Linux errno (`-EPIPE` for a stall).
    pub status: i32,
    /// What an IN transfer read.
    pub data: Vec<u8>,
    /// Bytes moved: the read data's length for IN, how much was written for OUT.
    pub actual_length: u32,
}

/// The device on this side. Errors are positive Linux errno values.
pub trait Backend {
    /// Starts a transfer. Its result comes later through [`Stub::complete`], also when
    /// it's cancelled (with `-ECONNRESET`, or whatever the OS reports).
    fn submit(&mut self, t: Transfer) -> Result<(), i32>;
    /// Cancels a running transfer. Nothing to do if it already finished.
    fn cancel(&mut self, seqnum: u32);
    fn set_configuration(&mut self, value: u8) -> Result<(), i32>;
    fn set_interface(&mut self, interface: u8, alternate: u8) -> Result<(), i32>;
    fn clear_halt(&mut self, endpoint: u8) -> Result<(), i32>;
    fn reset(&mut self) -> Result<(), i32>;
}

/// The standard requests handled outside the control pipe.
#[derive(Debug, PartialEq, Eq)]
enum Standard {
    SetAddress,
    SetConfiguration(u8),
    SetInterface { interface: u8, alternate: u8 },
    ClearHalt(u8),
    PortReset,
}

const REQ_CLEAR_FEATURE: u8 = 0x01;
const REQ_SET_FEATURE: u8 = 0x03;
const REQ_SET_ADDRESS: u8 = 0x05;
const REQ_SET_CONFIGURATION: u8 = 0x09;
const REQ_SET_INTERFACE: u8 = 0x0b;
const FEATURE_ENDPOINT_HALT: u16 = 0;
const FEATURE_PORT_RESET: u16 = 4;

fn standard(setup: &[u8; 8]) -> Option<Standard> {
    let (request_type, request) = (setup[0], setup[1]);
    let value = u16::from_le_bytes([setup[2], setup[3]]);
    let index = u16::from_le_bytes([setup[4], setup[5]]);
    match (request_type, request) {
        (0x00, REQ_SET_ADDRESS) => Some(Standard::SetAddress),
        (0x00, REQ_SET_CONFIGURATION) => Some(Standard::SetConfiguration(value as u8)),
        (0x01, REQ_SET_INTERFACE) => Some(Standard::SetInterface { interface: index as u8, alternate: value as u8 }),
        (0x02, REQ_CLEAR_FEATURE) if value == FEATURE_ENDPOINT_HALT => Some(Standard::ClearHalt(index as u8)),
        // Class request to a hub port, which is what a device reset looks like here.
        (0x23, REQ_SET_FEATURE) if value == FEATURE_PORT_RESET => Some(Standard::PortReset),
        _ => None,
    }
}

pub struct Stub<B: Backend> {
    backend: B,
    /// Transfers running on the device: seqnum → the unlink that cancelled it, if any.
    running: HashMap<u32, Option<u32>>,
}

impl<B: Backend> Stub<B> {
    pub fn new(backend: B) -> Stub<B> {
        Stub { backend, running: HashMap::new() }
    }

    pub fn backend(&mut self) -> &mut B {
        &mut self.backend
    }

    /// How many transfers are still running on the device.
    pub fn running(&self) -> usize {
        self.running.len()
    }

    /// Takes one command frame from the computer. Returns the reply frame to send now,
    /// if the answer doesn't have to wait for the device.
    pub fn command(&mut self, frame: &[u8]) -> Result<Option<Vec<u8>>, Error> {
        let reply = match Command::decode(frame)? {
            Command::Submit(s) => self.submit(s),
            Command::Unlink { seqnum, target } => match self.running.get_mut(&target) {
                Some(unlinked) => {
                    *unlinked = Some(seqnum);
                    self.backend.cancel(target);
                    None
                }
                None => Some(Reply::Unlink { seqnum, status: 0 }),
            },
        };
        Ok(reply.map(|r| r.encode()))
    }

    fn submit(&mut self, s: Submit) -> Option<Reply> {
        let seqnum = s.seqnum;
        if !s.iso.is_empty() {
            return Some(Reply::failed(seqnum, errno::ENOSYS));
        }
        if s.ep == 0
            && let Some(op) = standard(&s.setup)
        {
            let result = match op {
                Standard::SetAddress => Ok(()),
                Standard::SetConfiguration(v) => self.backend.set_configuration(v),
                Standard::SetInterface { interface, alternate } => self.backend.set_interface(interface, alternate),
                Standard::ClearHalt(ep) => self.backend.clear_halt(ep),
                Standard::PortReset => self.backend.reset(),
            };
            return Some(match result {
                Ok(()) => Reply::Submit { seqnum, status: 0, actual_length: 0, start_frame: 0, error_count: 0, iso: Vec::new(), data: Vec::new() },
                Err(e) => Reply::failed(seqnum, e),
            });
        }
        let t = Transfer {
            seqnum,
            endpoint: s.endpoint_address(),
            setup: (s.ep == 0).then_some(s.setup),
            length: s.buffer_length,
            data: if s.direction == Direction::Out { s.data } else { Vec::new() },
            flags: s.transfer_flags,
        };
        if self.running.contains_key(&seqnum) {
            return Some(Reply::failed(seqnum, errno::EINVAL));
        }
        match self.backend.submit(t) {
            Ok(()) => {
                self.running.insert(seqnum, None);
                None
            }
            Err(e) => Some(Reply::failed(seqnum, e)),
        }
    }

    /// The backend finished a transfer. Returns the reply frame to send, or `None` for a
    /// completion this stub isn't waiting for.
    pub fn complete(&mut self, c: Completion) -> Option<Vec<u8>> {
        let unlinked = self.running.remove(&c.seqnum)?;
        let reply = match unlinked {
            Some(unlink) => Reply::Unlink { seqnum: unlink, status: c.status },
            None => Reply::Submit { seqnum: c.seqnum, status: c.status, actual_length: c.actual_length, start_frame: 0, error_count: 0, iso: Vec::new(), data: c.data },
        };
        Some(reply.encode())
    }

    /// The device is going away: cancels everything still running. The computer
    /// detaches the port, which answers its own pending transfers.
    pub fn shutdown(&mut self) {
        for seqnum in self.running.keys().copied().collect::<Vec<_>>() {
            self.backend.cancel(seqnum);
        }
        self.running.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::usbip::{HEADER_LEN, IsoPacket};

    #[derive(Default)]
    struct Fake {
        submitted: Vec<Transfer>,
        cancelled: Vec<u32>,
        calls: Vec<String>,
        fail_submit: Option<i32>,
    }

    impl Backend for Fake {
        fn submit(&mut self, t: Transfer) -> Result<(), i32> {
            if let Some(e) = self.fail_submit {
                return Err(e);
            }
            self.submitted.push(t);
            Ok(())
        }
        fn cancel(&mut self, seqnum: u32) {
            self.cancelled.push(seqnum);
        }
        fn set_configuration(&mut self, value: u8) -> Result<(), i32> {
            self.calls.push(format!("config {value}"));
            Ok(())
        }
        fn set_interface(&mut self, interface: u8, alternate: u8) -> Result<(), i32> {
            self.calls.push(format!("interface {interface} {alternate}"));
            Ok(())
        }
        fn clear_halt(&mut self, endpoint: u8) -> Result<(), i32> {
            self.calls.push(format!("halt {endpoint:#x}"));
            Err(errno::EPIPE)
        }
        fn reset(&mut self) -> Result<(), i32> {
            self.calls.push("reset".into());
            Ok(())
        }
    }

    fn cmd(seqnum: u32, direction: Direction, ep: u8, setup: [u8; 8], data: Vec<u8>, length: u32) -> Vec<u8> {
        Command::Submit(Submit { seqnum, devid: 0x10002, direction, ep, transfer_flags: 0, buffer_length: length, start_frame: 0, iso: Vec::new(), interval: 0, setup, data }).encode()
    }

    fn status(reply: &[u8]) -> (u32, u32, i32) {
        let word = |at: usize| u32::from_be_bytes(reply[at..at + 4].try_into().unwrap());
        (word(0), word(4), word(20) as i32)
    }

    #[test]
    fn a_bulk_read_waits_for_the_device() {
        let mut s = Stub::new(Fake::default());
        assert_eq!(s.command(&cmd(1, Direction::In, 1, [0; 8], Vec::new(), 512)).unwrap(), None);
        let t = &s.backend().submitted[0];
        assert_eq!((t.endpoint, t.length, t.setup), (0x81, 512, None));
        let r = s.complete(Completion { seqnum: 1, status: 0, data: vec![1, 2, 3], actual_length: 3 }).unwrap();
        assert_eq!(status(&r), (crate::usbip::RET_SUBMIT, 1, 0));
        assert_eq!(&r[24..28], &[0, 0, 0, 3]);
        assert_eq!(&r[HEADER_LEN..], &[1, 2, 3]);
        assert_eq!(s.running(), 0);
        assert_eq!(s.complete(Completion { seqnum: 1, status: 0, data: Vec::new(), actual_length: 0 }), None);
    }

    #[test]
    fn a_bulk_write_carries_its_data() {
        let mut s = Stub::new(Fake::default());
        s.command(&cmd(2, Direction::Out, 2, [0; 8], vec![7; 31], 31)).unwrap();
        let t = &s.backend().submitted[0];
        assert_eq!((t.endpoint, t.data.len()), (0x02, 31));
    }

    #[test]
    fn control_reads_keep_their_setup() {
        let get_descriptor = [0x80, 0x06, 0x00, 0x01, 0, 0, 18, 0];
        let mut s = Stub::new(Fake::default());
        s.command(&cmd(3, Direction::In, 0, get_descriptor, Vec::new(), 18)).unwrap();
        assert_eq!(s.backend().submitted[0].setup, Some(get_descriptor));
        assert_eq!(s.backend().submitted[0].endpoint, 0x80);
    }

    #[test]
    fn state_changing_requests_go_to_the_backend() {
        let mut s = Stub::new(Fake::default());
        let set_address = [0x00, 0x05, 3, 0, 0, 0, 0, 0];
        let set_config = [0x00, 0x09, 1, 0, 0, 0, 0, 0];
        let set_interface = [0x01, 0x0b, 2, 0, 1, 0, 0, 0];
        let clear_halt = [0x02, 0x01, 0, 0, 0x81, 0, 0, 0];
        let port_reset = [0x23, 0x03, 4, 0, 1, 0, 0, 0];
        for (n, setup) in [set_address, set_config, set_interface, port_reset].into_iter().enumerate() {
            let r = s.command(&cmd(10 + n as u32, Direction::Out, 0, setup, Vec::new(), 0)).unwrap().unwrap();
            assert_eq!(status(&r), (crate::usbip::RET_SUBMIT, 10 + n as u32, 0));
        }
        let r = s.command(&cmd(20, Direction::Out, 0, clear_halt, Vec::new(), 0)).unwrap().unwrap();
        assert_eq!(status(&r).2, -errno::EPIPE);
        assert!(s.backend().submitted.is_empty());
        assert_eq!(s.backend().calls, ["config 1", "interface 1 2", "reset", "halt 0x81"]);
    }

    #[test]
    fn unlinking_a_running_transfer_answers_with_ret_unlink() {
        let mut s = Stub::new(Fake::default());
        s.command(&cmd(5, Direction::In, 1, [0; 8], Vec::new(), 64)).unwrap();
        let unlink = Command::Unlink { seqnum: 6, target: 5 }.encode();
        assert_eq!(s.command(&unlink).unwrap(), None);
        assert_eq!(s.backend().cancelled, [5]);
        let r = s.complete(Completion { seqnum: 5, status: -errno::ECONNRESET, data: Vec::new(), actual_length: 0 }).unwrap();
        assert_eq!(status(&r), (crate::usbip::RET_UNLINK, 6, -errno::ECONNRESET));
    }

    #[test]
    fn unlinking_a_finished_transfer_answers_at_once() {
        let mut s = Stub::new(Fake::default());
        let r = s.command(&Command::Unlink { seqnum: 8, target: 5 }.encode()).unwrap().unwrap();
        assert_eq!(status(&r), (crate::usbip::RET_UNLINK, 8, 0));
        assert!(s.backend().cancelled.is_empty());
    }

    #[test]
    fn refusals_answer_at_once() {
        let mut s = Stub::new(Fake { fail_submit: Some(errno::ENODEV), ..Default::default() });
        let r = s.command(&cmd(1, Direction::In, 1, [0; 8], Vec::new(), 64)).unwrap().unwrap();
        assert_eq!(status(&r).2, -errno::ENODEV);
        assert_eq!(s.running(), 0);

        let mut s = Stub::new(Fake::default());
        let iso = Command::Submit(Submit {
            seqnum: 2,
            devid: 1,
            direction: Direction::In,
            ep: 3,
            transfer_flags: 0,
            buffer_length: 192,
            start_frame: 0,
            iso: vec![IsoPacket { length: 192, ..Default::default() }],
            interval: 1,
            setup: [0; 8],
            data: Vec::new(),
        })
        .encode();
        assert_eq!(status(&s.command(&iso).unwrap().unwrap()).2, -errno::ENOSYS);
        assert!(s.backend().submitted.is_empty());
    }

    #[test]
    fn shutdown_cancels_everything_running() {
        let mut s = Stub::new(Fake::default());
        s.command(&cmd(1, Direction::In, 1, [0; 8], Vec::new(), 64)).unwrap();
        s.command(&cmd(2, Direction::In, 1, [0; 8], Vec::new(), 64)).unwrap();
        s.shutdown();
        let mut c = s.backend().cancelled.clone();
        c.sort();
        assert_eq!(c, [1, 2]);
        assert_eq!(s.running(), 0);
    }
}
