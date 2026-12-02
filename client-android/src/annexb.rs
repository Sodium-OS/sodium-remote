// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Splitting a keyframe's parameter sets from its picture. `MediaCodec` takes
//! Annex-B as it comes, but wants the parameter sets (HEVC VPS/SPS/PPS, H.264
//! SPS/PPS) in a buffer of their own marked `BUFFER_FLAG_CODEC_CONFIG`: some
//! decoders ignore parameter sets inside a picture's buffer.

use remote_core::msg::Codec;

/// The NAL units of an Annex-B stream, each with its start code.
pub fn split(b: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new();
    let mut i = 0;
    while i + 3 <= b.len() {
        if b[i] == 0 && b[i + 1] == 0 && b[i + 2] == 1 {
            // A four-byte start code begins one byte earlier.
            starts.push(if i > 0 && b[i - 1] == 0 { i - 1 } else { i });
            i += 3;
        } else {
            i += 1;
        }
    }
    let mut out = Vec::with_capacity(starts.len());
    for (n, &s) in starts.iter().enumerate() {
        let end = starts.get(n + 1).copied().unwrap_or(b.len());
        out.push(&b[s..end]);
    }
    out
}

/// The NAL unit type of one NAL unit (with its start code).
fn nal_type(nal: &[u8], codec: Codec) -> Option<u8> {
    let at = nal.iter().position(|&x| x == 1)? + 1;
    let h = *nal.get(at)?;
    Some(match codec {
        Codec::H264 => h & 0x1f,
        _ => (h >> 1) & 0x3f,
    })
}

fn is_parameter_set(nal: &[u8], codec: Codec) -> bool {
    match (codec, nal_type(nal, codec)) {
        // SPS, PPS
        (Codec::H264, Some(7 | 8)) => true,
        // VPS, SPS, PPS
        (Codec::Hevc420 | Codec::Hevc444, Some(32..=34)) => true,
        _ => false,
    }
}

/// A frame cut in two: the parameter sets (empty when it has none) and the
/// rest, both still Annex-B. AV1 is never cut: its sequence header goes in
/// with the picture.
pub fn cut(b: &[u8], codec: Codec) -> (Vec<u8>, Vec<u8>) {
    if codec == Codec::Av1 {
        return (Vec::new(), b.to_vec());
    }
    let mut config = Vec::new();
    let mut picture = Vec::with_capacity(b.len());
    for nal in split(b) {
        if is_parameter_set(nal, codec) {
            config.extend_from_slice(nal);
        } else {
            picture.extend_from_slice(nal);
        }
    }
    (config, picture)
}

/// The codec a frame's bytes look like, when no `Format` has said yet:
/// Annex-B is HEVC (the default stream), anything else AV1.
pub fn sniff(b: &[u8]) -> Codec {
    if b.len() > 3 && b[0] == 0 && b[1] == 0 && (b[2] == 1 || (b[2] == 0 && b[3] == 1)) { Codec::Hevc420 } else { Codec::Av1 }
}

/// The MIME type `MediaCodec` knows the codec by.
pub fn mime(codec: Codec) -> &'static str {
    match codec {
        Codec::Hevc420 | Codec::Hevc444 => "video/hevc",
        Codec::H264 => "video/avc",
        Codec::Av1 => "video/av01",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cuts_hevc_parameter_sets_from_the_picture() {
        // VPS (32), SPS (33), PPS (34) with four-byte start codes, then an IDR slice (19) with a three-byte one.
        let vps = [0, 0, 0, 1, 32 << 1, 1, 0xaa];
        let sps = [0, 0, 0, 1, 33 << 1, 1, 0xbb];
        let pps = [0, 0, 0, 1, 34 << 1, 1, 0xcc];
        let idr = [0, 0, 1, 19 << 1, 1, 0xdd, 0xee];
        let frame = [&vps[..], &sps, &pps, &idr].concat();
        let (config, picture) = cut(&frame, Codec::Hevc420);
        assert_eq!(config, [&vps[..], &sps, &pps].concat());
        assert_eq!(picture, idr);
    }

    #[test]
    fn h264_and_a_frame_without_parameter_sets() {
        let sps = [0, 0, 0, 1, 0x67, 0x42];
        let pps = [0, 0, 0, 1, 0x68, 0xce];
        let idr = [0, 0, 0, 1, 0x65, 0x88, 0x80];
        let (config, picture) = cut(&[&sps[..], &pps, &idr].concat(), Codec::H264);
        assert_eq!(config, [&sps[..], &pps].concat());
        assert_eq!(picture, idr);
        let p = [0, 0, 0, 1, 0x41, 0x9a];
        assert_eq!(cut(&p, Codec::H264), (Vec::new(), p.to_vec()));
    }

    #[test]
    fn sniffs_annex_b_as_hevc_and_the_rest_as_av1() {
        assert_eq!(sniff(&[0, 0, 0, 1, 0x40]), Codec::Hevc420);
        assert_eq!(sniff(&[0x12, 0x00, 0x0a]), Codec::Av1);
    }
}
