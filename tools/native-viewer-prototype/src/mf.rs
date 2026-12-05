// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Synchronous Media Foundation proof. No network or FFmpeg fallback.
#[path = "gpu.rs"]
mod gpu;
use gpu::Gpu;
use sodium_mf_probe::{stamp, verify_nv12, Au, H, W, Y};
use std::mem::ManuallyDrop;
use windows::{
    core::{Interface, Result as WinResult},
    Win32::{Media::MediaFoundation::*, System::Com::*},
};

type R<T> = Result<T, String>;
trait Step<T> {
    fn at(self, name: &str) -> R<T>;
}
impl<T> Step<T> for WinResult<T> {
    fn at(self, name: &str) -> R<T> {
        self.map_err(|e| format!("{name}: {e} (HRESULT 0x{:08X})", e.code().0 as u32))
    }
}
struct Com;
impl Drop for Com {
    fn drop(&mut self) {
        unsafe {
            CoUninitialize();
        }
    }
}
struct Mf;
impl Drop for Mf {
    fn drop(&mut self) {
        unsafe {
            let _ = MFShutdown();
        }
    }
}
struct Unlock<'a>(&'a IMFMediaBuffer);
impl Drop for Unlock<'_> {
    fn drop(&mut self) {
        unsafe {
            let _ = self.0.Unlock();
        }
    }
}

pub fn run(aus: &[Au<'_>], gpu_mode: bool) -> R<()> {
    // All COM references are scoped inside decode() and drop before MF & the apartment.
    unsafe {
        CoInitializeEx(None, COINIT_MULTITHREADED)
            .ok()
            .at("CoInitializeEx")?;
        let _com = Com;
        MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET).at("MFStartup")?;
        let _mf = Mf;
        decode(aus, gpu_mode)
    }
}
const PACKED: u64 = ((W as u64) << 32) | H as u64;
const MAX_BUFFER: u32 = 4 << 20;
const MIN_NV12: usize = W * H * 3 / 2;
struct Layout {
    stride: usize,
    info: MFT_OUTPUT_STREAM_INFO,
}

unsafe fn configure(mft: &IMFTransform) -> R<Layout> {
    for i in 0..64 {
        let t = match mft.GetOutputAvailableType(0, i) {
            Ok(t) => t,
            Err(e) if e.code() == MF_E_NO_MORE_TYPES => break,
            e => e.at("GetOutputAvailableType")?,
        };
        if t.GetGUID(&MF_MT_SUBTYPE).at("output subtype")? != MFVideoFormat_NV12 {
            continue;
        }
        // The compressed input declares exact, macroblock-aligned coded & visible dimensions.
        mft.SetOutputType(0, &t, 0).at("SetOutputType(NV12)")?;
        let current = mft.GetOutputCurrentType(0).at("GetOutputCurrentType")?;
        let packed = current
            .GetUINT64(&MF_MT_FRAME_SIZE)
            .at("output frame size")?;
        if packed != PACKED {
            return Err(format!(
                "expected {W}x{H} NV12, got {}x{}",
                packed >> 32,
                packed as u32
            ));
        }
        let stride = current.GetUINT32(&MF_MT_DEFAULT_STRIDE).unwrap_or(W as u32) as i32;
        if !(W as i32..=8192).contains(&stride) {
            return Err(format!("unsupported output stride {stride}"));
        }
        let info = mft.GetOutputStreamInfo(0).at("GetOutputStreamInfo")?;
        if info.cbAlignment > 512 || info.cbSize > MAX_BUFFER {
            return Err("unexpected output buffer requirements".into());
        }
        return Ok(Layout {
            stride: stride as usize,
            info,
        });
    }
    Err("Microsoft H.264 decoder did not offer NV12".into())
}

unsafe fn input_sample(au: &Au<'_>, i: usize, min: u32) -> R<IMFSample> {
    let n = u32::try_from(au.bytes.len()).map_err(|_| "access unit too big")?;
    let b = MFCreateAlignedMemoryBuffer(min.max(n), MF_512_BYTE_ALIGNMENT)
        .at("allocate compressed buffer")?;
    let mut ptr = std::ptr::null_mut();
    let mut cap = 0;
    b.Lock(&mut ptr, Some(&mut cap), None)
        .at("lock compressed buffer")?;
    {
        let _unlock = Unlock(&b);
        if ptr.is_null() || n > cap {
            return Err("short input allocation".into());
        }
        // Lock guarantees a unique writable range of cap bytes on this thread.
        std::ptr::copy_nonoverlapping(au.bytes.as_ptr(), ptr, n as usize);
    }
    b.SetCurrentLength(n).at("set compressed length")?;
    let s = MFCreateSample().at("create input sample")?;
    s.AddBuffer(&b).at("attach compressed buffer")?;
    s.SetSampleTime(stamp(i)).at("set input PTS")?;
    s.SetSampleDuration(stamp(i + 1) - stamp(i))
        .at("set input duration")?;
    if au.idr {
        s.SetUINT32(&MFSampleExtension_CleanPoint, 1)
            .at("set clean point")?;
    }
    if i == 0 {
        s.SetUINT32(&MFSampleExtension_Discontinuity, 1)
            .at("set discontinuity")?;
    }
    Ok(s)
}

unsafe fn verify_sample(s: &IMFSample, layout: &Layout, i: usize, gpu: Option<&Gpu>) -> R<()> {
    let pts = s.GetSampleTime().at("read output PTS")?;
    if pts.abs_diff(stamp(i)) > 1 {
        return Err(format!(
            "frame {i} unexpected PTS {pts}, expected {}",
            stamp(i)
        ));
    }
    if let Some(g) = gpu {
        return g.surface(s, i);
    }
    let b = s.ConvertToContiguousBuffer().at("get contiguous output")?;
    if let Ok(two_d) = b.cast::<IMF2DBuffer>() {
        let len = two_d.GetContiguousLength().at("read 2D length")? as usize;
        if len != MIN_NV12 {
            return Err(format!("unexpected packed 2D NV12 size {len}"));
        }
        let mut buf = vec![0u8; len];
        two_d
            .ContiguousCopyTo(&mut buf)
            .at("copy packed NV12 for verification")?;
        verify_nv12(&buf, W, i).map_err(|e| format!("frame {i}: {e}"))?;
    } else {
        let mut ptr = std::ptr::null_mut();
        let (mut cap, mut len) = (0, 0);
        b.Lock(&mut ptr, Some(&mut cap), Some(&mut len))
            .at("lock output")?;
        let _unlock = Unlock(&b);
        if ptr.is_null() || len > cap || len > MAX_BUFFER {
            return Err("invalid contiguous buffer extent".into());
        }
        // The buffer stays locked and live while the slice exists and its length is checked against cap.
        verify_nv12(
            std::slice::from_raw_parts(ptr, len as usize),
            layout.stride,
            i,
        )
        .map_err(|e| format!("frame {i}: {e}"))?;
    }
    Ok(())
}

unsafe fn drain_outputs(
    mft: &IMFTransform,
    layout: &mut Layout,
    count: &mut usize,
    gpu: Option<&Gpu>,
) -> R<()> {
    // Bound recovery/event-only steps even for a misbehaving transform.
    for _ in 0..64 {
        let alloc_flags =
            (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES.0) as u32;
        let supplied = if layout.info.dwFlags & alloc_flags != 0 {
            None
        } else {
            if gpu.is_some() {
                return Err("decoder requires caller-allocated output; GPU mode will not supply system memory".into());
            }
            let size = layout.info.cbSize.max((layout.stride * (H + H / 2)) as u32);
            let buf = MFCreateAlignedMemoryBuffer(size, MF_512_BYTE_ALIGNMENT)
                .at("allocate aligned NV12")?;
            let sample = MFCreateSample().at("allocate output sample")?;
            sample.AddBuffer(&buf).at("attach NV12 buffer")?;
            Some(sample)
        };
        let mut out = MFT_OUTPUT_DATA_BUFFER {
            dwStreamID: 0,
            pSample: ManuallyDrop::new(supplied),
            dwStatus: 0,
            pEvents: ManuallyDrop::new(None),
        };
        let mut status = 0;
        let result = mft.ProcessOutput(0, std::slice::from_mut(&mut out), &mut status);
        // windows-rs represents the COM out-parameters as ManuallyDrop; take each exactly once
        // on EVERY result, including stream changes and NEED_MORE_INPUT.
        let sample = ManuallyDrop::take(&mut out.pSample);
        let events = ManuallyDrop::take(&mut out.pEvents);
        match result {
            Err(e) if e.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => return Ok(()),
            Err(e) if e.code() == MF_E_TRANSFORM_STREAM_CHANGE => {
                *layout = configure(mft)?;
                continue;
            }
            other => other.at("ProcessOutput")?,
        }
        if status != 0 {
            return Err(format!("unhandled transform topology/status {status:#x}"));
        }
        // NO_SAMPLE, STREAM_END and FORMAT_CHANGE are mutually exclusive values in bits 8..9.
        const NO_SAMPLE: u32 = MFT_OUTPUT_DATA_BUFFER_NO_SAMPLE.0 as u32;
        const FORMAT_CHANGE: u32 = MFT_OUTPUT_DATA_BUFFER_FORMAT_CHANGE.0 as u32;
        const STREAM_END: u32 = MFT_OUTPUT_DATA_BUFFER_STREAM_END.0 as u32;
        match out.dwStatus & (FORMAT_CHANGE | STREAM_END) {
            NO_SAMPLE => continue,
            FORMAT_CHANGE => {
                *layout = configure(mft)?;
                continue;
            }
            STREAM_END => return Ok(()),
            _ => (),
        }
        if let Some(s) = sample {
            verify_sample(&s, layout, *count, gpu)?;
            *count += 1;
        } else if events.is_none() {
            return Err("transform returned success without a sample or event".into());
        }
    }
    Err("output did not quiesce within the probe limit".into())
}
unsafe fn decode(aus: &[Au<'_>], gpu_mode: bool) -> R<()> {
    let gpu = if gpu_mode { Some(Gpu::new()?) } else { None };
    let mft: IMFTransform = CoCreateInstance(&CMSH264DecoderMFT, None, CLSCTX_INPROC_SERVER)
        .at("create Microsoft H.264 decoder")?;
    if let Some(g) = &gpu {
        g.attach(&mft)?;
    }
    // The Microsoft single-stream H.264 MFT uses ID 0 on both sides.
    let low = mft
        .GetAttributes()
        .and_then(|a| a.SetUINT32(&MF_LOW_LATENCY, 1))
        .is_ok();
    let t = MFCreateMediaType().at("MFCreateMediaType")?;
    t.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)
        .at("input major type")?;
    t.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_H264)
        .at("input subtype")?;
    t.SetUINT64(&MF_MT_FRAME_SIZE, PACKED).at("input size")?;
    t.SetUINT64(&MF_MT_FRAME_RATE, (30u64 << 32) | 1)
        .at("input frame rate")?;
    t.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)
        .at("input progressive")?;
    t.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, (1u64 << 32) | 1)
        .at("pixel aspect ratio")?;
    mft.SetInputType(0, &t, 0).at("SetInputType(H264)")?;
    let mut layout = configure(&mft)?;
    let mut input_info = MFT_INPUT_STREAM_INFO::default();
    mft.GetInputStreamInfo(0, &mut input_info)
        .at("GetInputStreamInfo")?;
    if input_info.cbAlignment > 512 || input_info.cbSize > MAX_BUFFER {
        return Err("unexpected input requirements".into());
    }
    mft.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)
        .at("begin streaming")?;
    mft.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0)
        .at("start of stream")?;
    let mut count = 0;
    for (i, au) in aus.iter().enumerate() {
        let s = input_sample(au, i, input_info.cbSize)?;
        match mft.ProcessInput(0, &s, 0) {
            Err(e) if e.code() == MF_E_NOTACCEPTING => {
                drain_outputs(&mft, &mut layout, &mut count, gpu.as_ref())?;
                mft.ProcessInput(0, &s, 0)
                    .at("ProcessInput after draining")?;
            }
            other => other.at("ProcessInput")?,
        }
        drain_outputs(&mft, &mut layout, &mut count, gpu.as_ref())?;
    }
    mft.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0)
        .at("end of stream")?;
    mft.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0)
        .at("drain command")?;
    drain_outputs(&mft, &mut layout, &mut count, gpu.as_ref())?;
    mft.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0)
        .at("end streaming")?;
    if count != Y.len() {
        return Err(format!(
            "expected {} output frames after drain; got {count}",
            Y.len()
        ));
    }
    if gpu.is_some() {
        println!("PASS: {count} timestamped NV12 DXGI output samples from the same D3D11 hardware device, no app pixel readback. Not a presentation or speed test.");
    } else {
        println!("PASS: {count} H.264 frames decoded to NV12; all {} logical Y/UV bytes and frame PTS verified. CPU readback; MF_LOW_LATENCY attribute accepted: {low}.",count*MIN_NV12);
    }
    Ok(())
}
