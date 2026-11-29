// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Y′CbCr → BGRA on the CPU (SIMD, the `yuv` crate), for the WARP presenter: WARP runs the pixel shader of
//! `d3d` on thread-pool workers, over every pixel of every frame, which costs more than the whole decode.
//! The matrix and the range are those of the shader's `to_rgb`; 4:2:0 chroma is upsampled bilinearly, as the shader's sampler does (the `yuv` crate's own bilinear mode sites chroma differently).

use remote_engine::decode::PixFmt;
use yuv::{YuvPlanarImage, YuvRange, YuvStandardMatrix};

/// Converts a picture of `w`×`h` into `out` (tightly packed BGRA, alpha 255; resized, reused between calls).
/// `planes` and `strides` are the picture's (the CbCr pairs of NV12 are plane 1); `chroma` is scratch space
/// for the upsampled chroma planes.
#[allow(clippy::too_many_arguments)]
pub fn to_bgra(fmt: PixFmt, planes: [&[u8]; 3], strides: [usize; 3], (w, h): (u32, u32), bt601: bool, full_range: bool, out: &mut Vec<u8>, chroma: &mut Vec<u8>) -> Result<(), String> {
    let (wu, hu) = (w as usize, h as usize);
    out.resize(wu * hu * 4, 0);
    let (range, matrix) = (if full_range { YuvRange::Full } else { YuvRange::Limited }, if bt601 { YuvStandardMatrix::Bt601 } else { YuvStandardMatrix::Bt709 });
    let mut img = YuvPlanarImage { y_plane: planes[0], y_stride: strides[0] as u32, u_plane: planes[1], u_stride: strides[1] as u32, v_plane: planes[2], v_stride: strides[2] as u32, width: w, height: h };
    if fmt != PixFmt::Yuv444p {
        chroma.resize(wu * hu * 2, 0);
        let (u, v) = chroma.split_at_mut(wu * hu);
        let nv12 = fmt == PixFmt::Nv12;
        let (step, second) = if nv12 { (2, 1) } else { (1, 0) };
        let pv = planes[if nv12 { 1 } else { 2 }];
        // The planes are independent: one goes to a second thread (the upsampling is most of the time).
        let (ru, rv) = std::thread::scope(|t| {
            let rv = t.spawn(|| upsample(pv, strides[if nv12 { 1 } else { 2 }], second, step, (wu, hu), v));
            (upsample(planes[1], strides[1], 0, step, (wu, hu), u), rv.join().unwrap_or_else(|_| Err("upsampling panicked".into())))
        });
        ru?;
        rv?;
        (img.u_plane, img.u_stride, img.v_plane, img.v_stride) = (&*u, w, &*v, w);
    }
    yuv::yuv444_to_bgra(&img, out, w * 4, range, matrix).map_err(|e| e.to_string())
}

/// One chroma plane (`step` 1, or 2 for NV12's pairs, starting at `first`) at the picture's size: bilinear with
/// each chroma sample centred between its four pixels (so weights 3/4 and 1/4), clamped at the edges.
fn upsample(src: &[u8], stride: usize, first: usize, step: usize, (w, h): (usize, usize), out: &mut [u8]) -> Result<(), String> {
    let (cw, ch) = (w.div_ceil(2), h.div_ceil(2));
    if src.len() < stride * (ch - 1) + first + (cw - 1) * step + 1 {
        return Err("a chroma plane is too short".into());
    }
    let mut row = vec![0u8; cw];
    for (y, o) in out.chunks_exact_mut(w).take(h).enumerate() {
        let a = y / 2;
        let b = if y % 2 == 0 { a.saturating_sub(1) } else { (a + 1).min(ch - 1) };
        let (ra, rb) = (&src[a * stride + first..], &src[b * stride + first..]);
        for (i, t) in row.iter_mut().enumerate() {
            *t = ((3 * ra[i * step] as u16 + rb[i * step] as u16 + 2) >> 2) as u8;
        }
        for (k, pair) in o.chunks_mut(2).enumerate() {
            let c = 3 * row[k] as u16 + 2;
            pair[0] = ((c + row[k.saturating_sub(1)] as u16) >> 2) as u8;
            if let Some(p) = pair.get_mut(1) {
                *p = ((c + row[(k + 1).min(cw - 1)] as u16) >> 2) as u8;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The shader's `to_rgb`, in floats.
    fn shader(y: u8, cb: u8, cr: u8, bt601: bool, full: bool) -> [u8; 3] {
        let (y, cb, cr) = (y as f32 / 255.0, cb as f32 / 255.0, cr as f32 / 255.0);
        let (y, cb, cr) = if full { (y, cb - 128.0 / 255.0, cr - 128.0 / 255.0) } else { ((y * 255.0 - 16.0) / 219.0, (cb * 255.0 - 128.0) / 224.0, (cr * 255.0 - 128.0) / 224.0) };
        let rgb = if bt601 { [y + 1.402 * cr, y - 0.344136 * cb - 0.714136 * cr, y + 1.772 * cb] } else { [y + 1.5748 * cr, y - 0.1873 * cb - 0.4681 * cr, y + 1.8556 * cb] };
        rgb.map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
    }

    #[test]
    fn matches_the_shader() {
        for (y, cb, cr) in [(16, 128, 128), (235, 128, 128), (81, 90, 240), (145, 54, 34), (60, 200, 90), (200, 100, 160), (0, 128, 128), (255, 255, 0)] {
            for (bt601, full) in [(true, false), (true, true), (false, false), (false, true)] {
                // One chroma sample under 2×2 luma, so the shader's filter and plain repetition agree.
                let (yp, uv, u, v) = ([y; 4], [cb, cr], [cb], [cr]);
                let (mut nv12, mut p420, mut scratch) = (Vec::new(), Vec::new(), Vec::new());
                to_bgra(PixFmt::Nv12, [&yp, &uv, &[]], [2, 2, 0], (2, 2), bt601, full, &mut nv12, &mut scratch).unwrap();
                to_bgra(PixFmt::Yuv420p, [&yp, &u, &v], [2, 1, 1], (2, 2), bt601, full, &mut p420, &mut scratch).unwrap();
                let [r, g, b] = shader(y, cb, cr, bt601, full);
                for px in nv12.chunks(4).chain(p420.chunks(4)) {
                    let got = [px[2], px[1], px[0]];
                    assert!(got.iter().zip([r, g, b]).all(|(a, e)| a.abs_diff(e) <= 2), "y{y} cb{cb} cr{cr} 601={bt601} full={full}: {got:?} vs {:?}", [r, g, b]);
                    assert_eq!(px[3], 255);
                }
            }
        }
    }
}
