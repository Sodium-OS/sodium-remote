// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Local synthetic conformance clip, not a general-purpose H.264 parser or a network interface.
pub mod fixture;
pub const W: usize = 64;
pub const H: usize = 64;
pub const Y: [u8; 6] = [16, 64, 128, 192, 224, 80];
pub const U: [u8; 6] = [72, 96, 112, 128, 144, 176];
pub const V: [u8; 6] = [192, 176, 160, 144, 112, 80];
const MAX_INPUT: usize = 1 << 20;
const MAX_NALS: usize = 1024;

#[derive(Debug)]
pub struct Au<'a> {
    pub bytes: &'a [u8],
    pub idr: bool,
}

fn prefix(b: &[u8], i: usize) -> usize {
    let rest = &b[i..];
    if rest.starts_with(&[0, 0, 0, 1]) {
        4
    } else if rest.starts_with(&[0, 0, 1]) {
        3
    } else {
        0
    }
}
/// Split the embedded AUD-delimited fixture only. Production Sodium already supplies frame boundaries.
pub fn access_units(data: &[u8]) -> Result<Vec<Au<'_>>, &'static str> {
    if data.len() > MAX_INPUT || data.is_empty() || prefix(data, 0) == 0 {
        return Err("invalid clip length or prefix");
    }
    let mut starts = Vec::new();
    let mut i = 0;
    while i < data.len() {
        let n = prefix(data, i);
        if n == 0 {
            i += 1;
            continue;
        }
        if starts.len() >= MAX_NALS {
            return Err("too many NAL units");
        }
        starts.push((i, i + n));
        i += n;
    }
    let (mut units, mut start) = (Vec::new(), None);
    let (mut vcl, mut idr, mut sps, mut pps) = (false, false, false, false);
    for (idx, &(beg, hdr)) in starts.iter().enumerate() {
        let end = starts.get(idx + 1).map_or(data.len(), |s| s.0);
        if hdr >= end || data[hdr] & 0x80 != 0 {
            return Err("invalid NAL header");
        }
        let t = data[hdr] & 31;
        if t == 9 {
            if let Some(prev) = start {
                if !vcl || (units.is_empty() && !(idr && sps && pps)) {
                    return Err("missing picture or starting IDR/SPS/PPS");
                }
                units.push(Au {
                    bytes: &data[prev..beg],
                    idr,
                });
            }
            start = Some(beg);
            vcl = false;
            idr = false;
            sps = false;
            pps = false;
        } else if start.is_none() {
            return Err("expected AUD");
        }
        match t {
            1 => vcl = true,
            5 => {
                vcl = true;
                idr = true;
            }
            7 => sps = true,
            8 => pps = true,
            6 | 9 => (),
            _ => return Err("unsupported fixture NAL"),
        };
    }
    let last = start.ok_or("expected AUD")?;
    if !vcl || (units.is_empty() && !(idr && sps && pps)) {
        return Err("incomplete clip");
    }
    units.push(Au {
        bytes: &data[last..],
        idr,
    });
    Ok(units)
}
/// Exact rational PTS in 100-nanosecond MF units; no frame-duration rounding drift.
pub fn stamp(i: usize) -> i64 {
    i as i64 * 10_000_000 / 30
}

/// Validate all logical NV12 pixels, excluding right-hand row padding. Our fixed-size clip is
/// macroblock-aligned, the output aperture is fixed, and no negative or exotic layouts are guessed.
pub fn verify_nv12(bytes: &[u8], stride: usize, index: usize) -> Result<(), &'static str> {
    if stride < W || stride > 8192 {
        return Err("invalid output stride");
    }
    let uv_start = stride * H;
    if bytes.len() < uv_start + stride * (H / 2 - 1) + W {
        return Err("short NV12 buffer");
    }
    let want = *Y.get(index).ok_or("extra output frame")?;
    for row in 0..H {
        if bytes[row * stride..row * stride + W]
            .iter()
            .any(|x| *x != want)
        {
            return Err("luma mismatch");
        }
    }
    for row in 0..H / 2 {
        if bytes[uv_start + row * stride..uv_start + row * stride + W]
            .chunks_exact(2)
            .any(|uv| uv != [U[index], V[index]])
        {
            return Err("chroma mismatch");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn clip_is_six_frames_one_idr() {
        let a = access_units(fixture::CLIP).unwrap();
        assert_eq!(a.len(), 6);
        assert!(a[0].idr);
        assert!(a[1..].iter().all(|x| !x.idr));
        assert_eq!(
            a.iter().map(|x| x.bytes.len()).sum::<usize>(),
            fixture::CLIP.len()
        );
    }
    #[test]
    fn rejects_missing_aud_payload_and_initial_config() {
        for data in [
            &[][..],
            &[0, 0, 1],
            &[0, 0, 1, 0x67, 12],
            &[0, 0, 1, 9, 1, 0, 0, 1, 1, 12],
            &[0, 0, 1, 9, 2, 0, 0, 1],
            &[0, 0, 1, 0x89, 1],
        ] {
            assert!(access_units(data).is_err());
        }
    }
    #[test]
    fn rejects_resource_limits() {
        assert!(access_units(&vec![0; MAX_INPUT + 1]).is_err());
        assert!(access_units(&[0, 0, 1, 9, 1].repeat(MAX_NALS + 1)).is_err());
    }
    #[test]
    fn three_and_four_byte_prefix() {
        let d = [
            0, 0, 1, 9, 1, 0, 0, 0, 1, 7, 1, 0, 0, 1, 8, 1, 0, 0, 1, 5, 1,
        ];
        assert!(access_units(&d).unwrap()[0].idr);
    }
    #[test]
    fn verifies_padded_planes_not_padding() {
        let p = 80;
        let mut bytes = vec![255; p * (H + H / 2)];
        for r in 0..H {
            bytes[r * p..r * p + W].fill(Y[2]);
        }
        for r in H..H + H / 2 {
            for uv in bytes[r * p..r * p + W].chunks_exact_mut(2) {
                uv.copy_from_slice(&[U[2], V[2]]);
            }
        }
        assert!(verify_nv12(&bytes, p, 2).is_ok());
        assert!(verify_nv12(&bytes[..1024], p, 2).is_err());
        bytes[p * H + 3] = 0;
        assert!(verify_nv12(&bytes, p, 2).is_err());
        bytes[p * H + 3] = V[2];
        bytes[p + 5] = 0;
        assert!(verify_nv12(&bytes, p, 2).is_err());
    }
    #[test]
    fn timestamp_has_no_cumulative_drift() {
        assert_eq!(stamp(30), 10_000_000);
        assert_eq!(stamp(2) - stamp(1), 333_333);
        assert_eq!(stamp(3) - stamp(2), 333_334);
    }
}
