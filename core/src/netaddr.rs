// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Which addresses are reachable from the public internet.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

/// Whether `ip` is a globally reachable unicast address: not in an IANA
/// special-purpose range (private, loopback, link-local, multicast, reserved,
/// documentation, translation and so on). In tests the documentation ranges
/// count as global, so they can stand in for public hosts.
pub fn is_global(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(a) => global_v4(a),
        IpAddr::V6(a) => global_v6(a),
    }
}

fn global_v4(a: Ipv4Addr) -> bool {
    let [a0, a1, a2, _] = a.octets();
    #[cfg(test)]
    if matches!((a0, a1, a2), (192, 0, 2) | (198, 51, 100) | (203, 0, 113)) {
        return true;
    }
    !(a0 == 0
        || a0 == 10
        || (a0 == 100 && a1 & 0xc0 == 64)
        || a0 == 127
        || (a0 == 169 && a1 == 254)
        || (a0 == 172 && a1 & 0xf0 == 16)
        || (a0 == 192 && a1 == 0 && (a2 == 0 || a2 == 2))
        || (a0 == 192 && a1 == 88 && a2 == 99)
        || (a0 == 192 && a1 == 168)
        || (a0 == 198 && a1 & 0xfe == 18)
        || (a0 == 198 && a1 == 51 && a2 == 100)
        || (a0 == 203 && a1 == 0 && a2 == 113)
        || a0 >= 224)
}

fn global_v6(a: Ipv6Addr) -> bool {
    let s = a.segments();
    #[cfg(test)]
    if s[0] == 0x2001 && s[1] == 0x0db8 {
        return true;
    }
    if let Some(v4) = a.to_ipv4_mapped() {
        return global_v4(v4);
    }
    // 64:ff9b::/96 carries a v4 address; 64:ff9b:1::/48 is local-use.
    if s[0] == 0x64 && s[1] == 0xff9b && s[2..6] == [0; 4] {
        let [h, l] = [s[6].to_be_bytes(), s[7].to_be_bytes()];
        return global_v4(Ipv4Addr::new(h[0], h[1], l[0], l[1]));
    }
    // Only 2000::/3 is allocated for global unicast; leave out what it holds
    // that isn't global: 2001::/23, 2001:db8::/32 and 6to4.
    s[0] & 0xe000 == 0x2000
        && !(s[0] == 0x2001 && (s[1] < 0x0200 || s[1] == 0x0db8))
        && s[0] != 0x2002
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies() {
        let cases = [
            ("8.8.8.8", true),
            ("172.32.0.1", true),
            ("2606:4700::1111", true),
            ("::ffff:8.8.8.8", true),
            ("64:ff9b::808:808", true),
            ("0.1.2.3", false),
            ("10.0.0.1", false),
            ("100.64.0.1", false),
            ("127.0.0.1", false),
            ("169.254.169.254", false),
            ("172.16.0.1", false),
            ("192.0.0.1", false),
            ("192.88.99.1", false),
            ("192.168.1.1", false),
            ("198.18.0.1", false),
            ("224.0.0.1", false),
            ("255.255.255.255", false),
            ("::", false),
            ("::1", false),
            ("::ffff:10.0.0.1", false),
            ("64:ff9b::a00:1", false),
            ("64:ff9b:1::1", false),
            ("100::1", false),
            ("2001::1", false),
            ("2002::1", false),
            ("fc00::1", false),
            ("fe80::1", false),
            ("fec0::1", false),
            ("ff02::1", false),
            ("4000::1", false),
        ];
        for (s, want) in cases {
            assert_eq!(is_global(s.parse().unwrap()), want, "{s}");
        }
    }
}
