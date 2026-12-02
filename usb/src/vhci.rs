// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Linux computers: the kernel's virtual host controller, vhci-hcd.
//!
//! A device is attached by writing `port sockfd devid speed` to the controller's sysfs
//! `attach` file; from then on the kernel reads USB/IP commands from that socket and
//! reads the replies back. The socket is one end of a local stream socket pair whose
//! other end the session relays, so nothing listens on the network. vhci-hcd only
//! asks for a stream socket; a Unix socket pair is one.
//!
//! Writing `attach` takes root, and the fd must be open in the writing process. The
//! plan is a small root helper reached through polkit that receives the fd and writes
//! the line; [`attach`] and [`detach`] are what it runs.
//!
//! `status` lists every port: `hub port sta spd dev sockfd local_busid`, one per line
//! after the header, with `hs` ports for USB 2 devices and `ss` ports for USB 3. A
//! second controller (`vhci_hcd.1`, …) adds `status.1` and so on; port numbers are
//! global, and `attach` stays on the first controller.

use std::io;

pub const SYSFS: &str = "/sys/devices/platform/vhci_hcd.0";
/// `VDEV_ST_NULL`: the port is free.
const PORT_FREE: u32 = 4;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Port {
    pub number: u32,
    /// A USB 3 (`ss`) port, rather than a USB 2 (`hs`) one.
    pub superspeed: bool,
    pub free: bool,
}

/// Reads one `status` file. Lines that don't parse are skipped.
pub fn parse_status(text: &str) -> Vec<Port> {
    text.lines()
        .filter_map(|line| {
            let mut f = line.split_whitespace();
            let superspeed = match f.next()? {
                "hs" => false,
                "ss" => true,
                _ => return None,
            };
            let number = f.next()?.parse().ok()?;
            let status: u32 = f.next()?.parse().ok()?;
            Some(Port { number, superspeed, free: status == PORT_FREE })
        })
        .collect()
}

/// The first free port that fits a device of this speed.
pub fn free_port(ports: &[Port], superspeed: bool) -> Option<u32> {
    ports.iter().find(|p| p.free && p.superspeed == superspeed).map(|p| p.number)
}

/// The line `attach` takes.
pub fn attach_line(port: u32, fd: i32, devid: u32, speed: u32) -> String {
    format!("{port} {fd} {devid} {speed}")
}

/// Whether this computer has the controller (`modprobe vhci-hcd` loads it).
pub fn available() -> bool {
    std::path::Path::new(SYSFS).join("attach").exists()
}

/// Every port on every controller.
pub fn ports() -> io::Result<Vec<Port>> {
    let mut all = parse_status(&std::fs::read_to_string(format!("{SYSFS}/status"))?);
    for n in 1.. {
        match std::fs::read_to_string(format!("{SYSFS}/status.{n}")) {
            Ok(text) => all.extend(parse_status(&text)),
            Err(_) => break,
        }
    }
    Ok(all)
}

/// Hands the socket `fd` (open in this process) to the controller on `port`.
pub fn attach(port: u32, fd: i32, devid: u32, speed: u32) -> io::Result<()> {
    std::fs::write(format!("{SYSFS}/attach"), attach_line(port, fd, devid, speed))
}

pub fn detach(port: u32) -> io::Result<()> {
    std::fs::write(format!("{SYSFS}/detach"), port.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATUS: &str = "hub port sta spd dev      sockfd local_busid
hs  0000 006 003 00010002 000004 1-1
hs  0001 004 000 00000000 000000 0-0
ss  0008 004 000 00000000 000000 0-0
ss  0009 004 000 00000000 000000 0-0
";

    #[test]
    fn reads_ports_and_picks_by_speed() {
        let ports = parse_status(STATUS);
        assert_eq!(ports.len(), 4);
        assert_eq!(ports[0], Port { number: 0, superspeed: false, free: false });
        assert_eq!(free_port(&ports, false), Some(1));
        assert_eq!(free_port(&ports, true), Some(8));
        assert_eq!(free_port(&ports[..1], false), None);
    }

    #[test]
    fn the_attach_line() {
        assert_eq!(attach_line(8, 5, 0x0001_0002, 5), "8 5 65538 5");
    }
}
