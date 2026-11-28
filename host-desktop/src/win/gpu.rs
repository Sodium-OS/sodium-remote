// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! GPU pictures: the desktop image converted to NV12 on the GPU and handed to the encoder as a D3D11 texture, with no
//! copy to system memory and no conversion on the CPU.
//!
//! - The encoder (`encode::ShimEncoder`, NVENC only) says it takes GPU pictures by setting the [`target`] size; the
//!   capture then converts every frame for it, and goes back to BGRA in system memory once no encoder wants them.
//! - The conversion is the D3D11 video processor, from full-range RGB to limited-range BT.709 NV12, which is what the
//!   stream's VUI says. (NVENC's own RGB input converts with BT.601: the colours would shift.) The processor scales
//!   too: a stream smaller than the display.
//! - Two devices on the one GPU: the capture's (the capture thread's alone) and the encoder's ([`EncoderDevice`], the
//!   media thread's). One multithread-protected device for both cost each encode 15–34 ms (AcquireNextFrame holds the
//!   device's lock while it waits for the next frame), and one unprotected device deadlocked. The NV12 textures are
//!   shared by NT handle, each with a keyed mutex: the capture writes under one key and releases the next, the
//!   encoder reads under that one. The keys only ever grow, so a picture the media loop drops leaves its texture with
//!   the key the capture takes next.
//! - The NV12 textures come from a small pool; one is reused once no picture holds it.
//! - A picture the encoder can't take after all is read back to BGRA on the encoder's side
//!   ([`EncoderDevice::read_bgra`]): slow, but only at a change of encoder.

use std::any::Any;
use std::collections::HashMap;
use std::mem::ManuallyDrop;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use anyhow::{Context, Result, bail};
use windows::Win32::Foundation::{CloseHandle, HANDLE, HMODULE, LUID, RECT};
use windows::Win32::Graphics::Direct3D::{D3D_DRIVER_TYPE_UNKNOWN, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_11_1};
use windows::Win32::Graphics::Direct3D11::{
    D3D11_BIND_RENDER_TARGET, D3D11_BIND_SHADER_RESOURCE, D3D11_CPU_ACCESS_READ, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
    D3D11_CREATE_DEVICE_VIDEO_SUPPORT, D3D11_MAP_READ, D3D11_MAPPED_SUBRESOURCE, D3D11_RESOURCE_MISC_SHARED,
    D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX, D3D11_RESOURCE_MISC_SHARED_NTHANDLE, D3D11_SDK_VERSION, D3D11_TEX2D_VPIV, D3D11_TEX2D_VPOV,
    D3D11_TEXTURE2D_DESC, D3D11_USAGE_DEFAULT, D3D11_USAGE_STAGING, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE, D3D11_VIDEO_PROCESSOR_CONTENT_DESC,
    D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC, D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC_0, D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC,
    D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC_0, D3D11_VIDEO_PROCESSOR_STREAM, D3D11_VIDEO_USAGE_OPTIMAL_SPEED, D3D11_VPIV_DIMENSION_TEXTURE2D,
    D3D11_VPOV_DIMENSION_TEXTURE2D, D3D11CreateDevice, ID3D11Device, ID3D11Device1, ID3D11DeviceContext, ID3D11Texture2D, ID3D11VideoContext,
    ID3D11VideoContext1, ID3D11VideoDevice, ID3D11VideoProcessor, ID3D11VideoProcessorEnumerator, ID3D11VideoProcessorInputView,
    ID3D11VideoProcessorOutputView,
};
use windows::Win32::Graphics::Dxgi::Common::{
    DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709, DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709, DXGI_FORMAT, DXGI_FORMAT_B8G8R8A8_UNORM,
    DXGI_FORMAT_NV12, DXGI_RATIONAL, DXGI_SAMPLE_DESC,
};
use windows::Win32::Graphics::Dxgi::{
    CreateDXGIFactory1, DXGI_SHARED_RESOURCE_READ, DXGI_SHARED_RESOURCE_WRITE, IDXGIAdapter1, IDXGIDevice, IDXGIFactory4, IDXGIKeyedMutex,
    IDXGIResource1,
};
use windows::core::Interface;

use crate::backend::{CpuPicture, Picture};

/// The encoder's size while it takes GPU pictures, and who set it (an encoder that goes clears only its own).
static TARGET: Mutex<(u64, Option<(u32, u32)>)> = Mutex::new((0, None));

/// The size the capture should convert to, while an encoder takes GPU pictures.
pub fn target() -> Option<(u32, u32)> {
    TARGET.lock().unwrap().1
}

/// An encoder takes GPU pictures of `size`; the token clears it ([`clear_target`]).
pub fn set_target(size: (u32, u32)) -> u64 {
    let mut t = TARGET.lock().unwrap();
    t.0 += 1;
    t.1 = Some(size);
    t.0
}

/// The encoder that set `token` no longer takes GPU pictures (a newer encoder's setting stays).
pub fn clear_target(token: u64) {
    let mut t = TARGET.lock().unwrap();
    if t.0 == token {
        t.1 = None;
    }
}

/// Whether GPU pictures are allowed at all: `SODIUM_REMOTE_GPU_INPUT=0` turns them off (for comparing).
pub fn allowed() -> bool {
    std::env::var("SODIUM_REMOTE_GPU_INPUT").map_or(true, |v| v != "0")
}

/// Our GPU work ahead of the desktop's own (the copy and conversion, and NVENC's input): without it the conversion
/// queues behind the apps' and DWM's rendering, and the encoder waits for it. 7 is the most a process may ask for
/// itself; failures are harmless.
pub fn raise_priority(device: &ID3D11Device) {
    if let Ok(d) = device.cast::<IDXGIDevice>() {
        let _ = unsafe { d.SetGPUThreadPriority(7) };
    }
    // The process's GPU scheduling class too, once: the thread priority alone left NVENC waiting 9–10 ms behind a
    // busy desktop. HIGH needs no administrator (REALTIME would). gdi32's D3DKMTSetProcessSchedulingPriorityClass,
    // looked up at run time (it is in the WDK headers, not the SDK's).
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| unsafe {
        use windows::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};
        use windows::Win32::System::Threading::GetCurrentProcess;
        const HIGH: i32 = 4; // D3DKMT_SCHEDULINGPRIORITYCLASS_HIGH
        let Ok(gdi) = LoadLibraryW(windows::core::w!("gdi32.dll")) else { return };
        let Some(f) = GetProcAddress(gdi, windows::core::s!("D3DKMTSetProcessSchedulingPriorityClass")) else { return };
        let f: unsafe extern "system" fn(windows::Win32::Foundation::HANDLE, i32) -> i32 = std::mem::transmute(f);
        let r = f(GetCurrentProcess(), HIGH);
        eprintln!("sodium-remote-host: GPU scheduling priority class high ({})", if r == 0 { "set".to_string() } else { format!("status {r:#x}") });
    });
}

/// How long a keyed mutex is waited for. The keys make a wait unusual; a timeout is reported as a failure.
const KEY_WAIT_MS: u32 = 100;
/// `AcquireSync`'s timeout code (a success HRESULT, so `windows` gives `Ok`).
const WAIT_TIMEOUT: i32 = 0x102;

fn acquire(km: &IDXGIKeyedMutex, key: u64) -> Result<()> {
    // Through the raw vtable: windows-rs folds WAIT_TIMEOUT (a success code) into Ok.
    let hr = unsafe { (Interface::vtable(km).AcquireSync)(Interface::as_raw(km), key, KEY_WAIT_MS) };
    if hr.0 == WAIT_TIMEOUT {
        bail!("the texture's keyed mutex: no key {key} within {KEY_WAIT_MS} ms");
    }
    hr.ok().context("AcquireSync")
}

/// An NT handle of a shared texture, closed when neither its owner nor any picture holds it (a picture may outlive
/// its converter: frames queued while the encoder reopens).
struct SharedHandle(usize);

impl Drop for SharedHandle {
    fn drop(&mut self) {
        let _ = unsafe { CloseHandle(HANDLE(self.0 as *mut _)) };
    }
}

fn share(t: &ID3D11Texture2D) -> Result<Arc<SharedHandle>> {
    let h = unsafe { t.cast::<IDXGIResource1>()?.CreateSharedHandle(None, DXGI_SHARED_RESOURCE_READ.0 | DXGI_SHARED_RESOURCE_WRITE.0, None) }
        .context("CreateSharedHandle")?;
    Ok(Arc::new(SharedHandle(h.0 as usize)))
}

/// An NV12 picture on the GPU.
pub struct GpuPicture {
    pub width: u32,
    pub height: u32,
    pub adapter: LUID,
    /// The NV12 texture's handle, and the key it was released with (the encoder takes that one, releases the next).
    nv12: Arc<SharedHandle>,
    key: Arc<AtomicU64>,
    /// The BGRA source's handle (the converter's copy of the desktop image), for a read-back.
    source: Arc<SharedHandle>,
    /// Held while the picture lives: the pool reuses the texture only after.
    _slot: Arc<()>,
}

impl Picture for GpuPicture {
    fn size(&self) -> (u32, u32) {
        (self.width, self.height)
    }
    fn bgra(&self) -> Option<(&[u8], usize)> {
        None
    }
    fn as_any(&self) -> &dyn Any {
        self
    }
}

struct Slot {
    held: Arc<()>,
    km: IDXGIKeyedMutex,
    key: Arc<AtomicU64>,
    nv12: Arc<SharedHandle>,
    view: ID3D11VideoProcessorOutputView,
}

/// How many NV12 textures at most: the media loop holds the newest picture (it may encode it again), the encoder
/// may still read one, frames queue while an encoder opens, and the capture writes the next.
const POOL: usize = 8;

/// Every NV12 texture is still held (the media loop is busy, e.g. opening an encoder): this frame is skipped, not an
/// error.
#[derive(Debug)]
pub struct Busy;

impl std::fmt::Display for Busy {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("every NV12 picture is still in use")
    }
}

impl std::error::Error for Busy {}

/// BGRA desktop images (one size) → NV12 pictures (another or the same size), on the capture's device and thread.
pub struct Converter {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    vdev: ID3D11VideoDevice,
    vctx: ID3D11VideoContext,
    input: (u32, u32),
    output: (u32, u32),
    source: ID3D11Texture2D,
    source_handle: Arc<SharedHandle>,
    enumerator: ID3D11VideoProcessorEnumerator,
    processor: ID3D11VideoProcessor,
    in_view: ID3D11VideoProcessorInputView,
    pool: Vec<Slot>,
    adapter: LUID,
}

impl Converter {
    pub fn new(device: &ID3D11Device, context: &ID3D11DeviceContext, input: (u32, u32), output: (u32, u32)) -> Result<Converter> {
        let vdev: ID3D11VideoDevice = device.cast().context("the capture's device has no video support")?;
        let vctx: ID3D11VideoContext = context.cast().context("no video context")?;
        // Without ID3D11VideoContext1 there is no way to say BT.709 limited for sure: the CPU path instead.
        let vctx1: ID3D11VideoContext1 = context.cast().context("the GPU's video processor can't take color spaces")?;
        raise_priority(device);
        let adapter = unsafe { device.cast::<IDXGIDevice>()?.GetAdapter()?.GetDesc()? }.AdapterLuid;
        let shared = (D3D11_RESOURCE_MISC_SHARED.0 | D3D11_RESOURCE_MISC_SHARED_NTHANDLE.0) as u32;
        let source = texture(device, input, DXGI_FORMAT_B8G8R8A8_UNORM, (D3D11_BIND_RENDER_TARGET.0 | D3D11_BIND_SHADER_RESOURCE.0) as u32, shared)?;
        let source_handle = share(&source)?;
        let rate = DXGI_RATIONAL { Numerator: 60, Denominator: 1 };
        let cd = D3D11_VIDEO_PROCESSOR_CONTENT_DESC {
            InputFrameFormat: D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE,
            InputFrameRate: rate,
            InputWidth: input.0,
            InputHeight: input.1,
            OutputFrameRate: rate,
            OutputWidth: output.0,
            OutputHeight: output.1,
            Usage: D3D11_VIDEO_USAGE_OPTIMAL_SPEED,
        };
        let enumerator = unsafe { vdev.CreateVideoProcessorEnumerator(&cd) }.context("CreateVideoProcessorEnumerator")?;
        let processor = unsafe { vdev.CreateVideoProcessor(&enumerator, 0) }.context("CreateVideoProcessor")?;
        let ivd = D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC {
            FourCC: 0,
            ViewDimension: D3D11_VPIV_DIMENSION_TEXTURE2D,
            Anonymous: D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC_0 { Texture2D: D3D11_TEX2D_VPIV { MipSlice: 0, ArraySlice: 0 } },
        };
        let mut in_view = None;
        unsafe { vdev.CreateVideoProcessorInputView(&source, &enumerator, &ivd, Some(&mut in_view)) }.context("CreateVideoProcessorInputView")?;
        let in_view = in_view.context("no input view")?;
        unsafe {
            let full = |(w, h): (u32, u32)| RECT { left: 0, top: 0, right: w as i32, bottom: h as i32 };
            vctx.VideoProcessorSetStreamFrameFormat(&processor, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
            vctx.VideoProcessorSetStreamAutoProcessingMode(&processor, 0, false);
            vctx.VideoProcessorSetStreamSourceRect(&processor, 0, true, Some(&full(input)));
            vctx.VideoProcessorSetStreamDestRect(&processor, 0, true, Some(&full(output)));
            vctx.VideoProcessorSetOutputTargetRect(&processor, true, Some(&full(output)));
            vctx1.VideoProcessorSetStreamColorSpace1(&processor, 0, DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709);
            vctx1.VideoProcessorSetOutputColorSpace1(&processor, DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709);
        }
        Ok(Converter {
            device: device.clone(),
            context: context.clone(),
            vdev,
            vctx,
            input,
            output,
            source,
            source_handle,
            enumerator,
            processor,
            in_view,
            pool: vec![],
            adapter,
        })
    }

    pub fn sizes(&self) -> ((u32, u32), (u32, u32)) {
        (self.input, self.output)
    }

    /// A free pool slot, or a new one while the pool has room.
    fn slot(&mut self) -> Result<usize> {
        if let Some(i) = self.pool.iter().position(|s| Arc::strong_count(&s.held) == 1) {
            return Ok(i);
        }
        if self.pool.len() >= POOL {
            bail!(Busy);
        }
        // NT-handle sharing (the legacy kind refuses NV12), with a keyed mutex for the order between the devices.
        let misc = (D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX.0 | D3D11_RESOURCE_MISC_SHARED_NTHANDLE.0) as u32;
        let t = texture(&self.device, self.output, DXGI_FORMAT_NV12, D3D11_BIND_RENDER_TARGET.0 as u32, misc)?;
        let ovd = D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC {
            ViewDimension: D3D11_VPOV_DIMENSION_TEXTURE2D,
            Anonymous: D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC_0 { Texture2D: D3D11_TEX2D_VPOV { MipSlice: 0 } },
        };
        let mut view = None;
        unsafe { self.vdev.CreateVideoProcessorOutputView(&t, &self.enumerator, &ovd, Some(&mut view)) }.context("CreateVideoProcessorOutputView")?;
        self.pool.push(Slot {
            held: Arc::new(()),
            km: t.cast().context("no keyed mutex")?,
            key: Arc::new(AtomicU64::new(0)),
            nv12: share(&t)?,
            view: view.context("no output view")?,
        });
        Ok(self.pool.len() - 1)
    }

    /// Converts `desktop` (BGRA at the input size) into a new NV12 picture at the output size.
    pub fn convert(&mut self, desktop: &ID3D11Texture2D) -> Result<GpuPicture> {
        let i = self.slot()?;
        let s = &self.pool[i];
        let key = s.key.load(Ordering::Acquire);
        acquire(&s.km, key)?;
        let r = unsafe {
            // Our own copy first: the desktop image goes back to DXGI at ReleaseFrame, and the video processor wants a
            // texture it may make a view of.
            self.context.CopyResource(&self.source, desktop);
            let mut stream: D3D11_VIDEO_PROCESSOR_STREAM = std::mem::zeroed();
            stream.Enable = true.into();
            stream.pInputSurface = ManuallyDrop::new(Some(self.in_view.clone()));
            let r = self.vctx.VideoProcessorBlt(&self.processor, &s.view, 0, std::slice::from_ref(&stream));
            ManuallyDrop::drop(&mut stream.pInputSurface);
            r
        };
        // Released to the encoder's key even on a failure, so the keys stay in step.
        unsafe { s.km.ReleaseSync(key + 1) }.context("ReleaseSync")?;
        s.key.store(key + 1, Ordering::Release);
        unsafe { self.context.Flush() };
        r.context("VideoProcessorBlt")?;
        Ok(GpuPicture {
            width: self.output.0,
            height: self.output.1,
            adapter: self.adapter,
            nv12: s.nv12.clone(),
            key: s.key.clone(),
            source: self.source_handle.clone(),
            _slot: s.held.clone(),
        })
    }
}

fn texture(device: &ID3D11Device, (w, h): (u32, u32), format: DXGI_FORMAT, bind: u32, misc: u32) -> Result<ID3D11Texture2D> {
    let desc = D3D11_TEXTURE2D_DESC {
        Width: w,
        Height: h,
        MipLevels: 1,
        ArraySize: 1,
        Format: format,
        SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
        Usage: D3D11_USAGE_DEFAULT,
        BindFlags: bind,
        CPUAccessFlags: 0,
        MiscFlags: misc,
    };
    let mut t = None;
    unsafe { device.CreateTexture2D(&desc, None, Some(&mut t)) }.with_context(|| format!("a {w}x{h} {format:?} texture"))?;
    t.context("no texture")
}

/// The encoder's side: its own D3D11 device on the pictures' GPU, and the shared textures opened on it.
pub struct EncoderDevice {
    pub device: ID3D11Device,
    context: ID3D11DeviceContext,
    adapter: LUID,
    opened: HashMap<usize, ID3D11Texture2D>,
    /// The encoder's own NV12 texture, which NVENC reads: the shared texture goes back to the capture right after a
    /// GPU copy (a fraction of a millisecond), not after the encode, so the pool is rarely short. (NVENC's time
    /// follows the frame's size in bits, not where the texture lives: 3.5 ms at 26 Mbit/s, 9 ms at 60 Mbit/s of
    /// full-screen motion at 2600x1536 on an RTX 5070 Ti.)
    own: Option<(ID3D11Texture2D, (u32, u32))>,
}

/// A picture's NV12 image on the encoder's device: copied from the shared texture into the encoder's own.
pub struct Held {
    pub texture: ID3D11Texture2D,
}

impl Held {
    /// Nothing left to hand back: the shared texture was released right after the copy.
    pub fn release(self) {}
}

impl EncoderDevice {
    /// A device on the GPU with `adapter`'s LUID.
    pub fn new(adapter: LUID) -> Result<EncoderDevice> {
        let factory: IDXGIFactory4 = unsafe { CreateDXGIFactory1() }.context("DXGI factory")?;
        let a: IDXGIAdapter1 = unsafe { factory.EnumAdapterByLuid(adapter) }.context("the pictures' GPU")?;
        let (mut device, mut context) = (None, None);
        unsafe {
            D3D11CreateDevice(
                &a,
                D3D_DRIVER_TYPE_UNKNOWN,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
                Some(&[D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0]),
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )
        }
        .context("the encoder's D3D11 device")?;
        let device: ID3D11Device = device.context("no device")?;
        raise_priority(&device);
        Ok(EncoderDevice { device, context: context.context("no context")?, adapter, opened: HashMap::new(), own: None })
    }

    pub fn adapter(&self) -> LUID {
        self.adapter
    }

    fn open(&mut self, h: &SharedHandle) -> Result<ID3D11Texture2D> {
        if let Some(t) = self.opened.get(&h.0) {
            return Ok(t.clone());
        }
        // A new pool (a new converter): the old handles are gone.
        if self.opened.len() >= 4 * POOL {
            self.opened.clear();
        }
        let d1: ID3D11Device1 = self.device.cast()?;
        let t: ID3D11Texture2D = unsafe { d1.OpenSharedResource1(HANDLE(h.0 as *mut _)) }.context("OpenSharedResource1")?;
        self.opened.insert(h.0, t.clone());
        Ok(t)
    }

    /// `p`'s NV12 image in the encoder's own texture: copied under the shared texture's keyed mutex, which goes back
    /// to the capture (with the next key) at once; the GPU runs the copy before the release.
    pub fn take(&mut self, p: &GpuPicture) -> Result<Held> {
        let shared = self.open(&p.nv12)?;
        if self.own.as_ref().is_none_or(|(_, size)| *size != (p.width, p.height)) {
            self.own = None;
            self.own = Some((texture(&self.device, (p.width, p.height), DXGI_FORMAT_NV12, 0, 0)?, (p.width, p.height)));
        }
        let own = self.own.as_ref().expect("own texture").0.clone();
        let km: IDXGIKeyedMutex = shared.cast().context("no keyed mutex")?;
        let taken = p.key.load(Ordering::Acquire);
        acquire(&km, taken)?;
        unsafe { self.context.CopyResource(&own, &shared) };
        let _ = unsafe { km.ReleaseSync(taken + 1) };
        p.key.store(taken + 1, Ordering::Release);
        unsafe { self.context.Flush() };
        Ok(Held { texture: own })
    }

    /// `p`'s BGRA source in system memory (an encoder that can't take the texture). It may be a newer frame than the
    /// picture's, which is harmless where it is used (a change of encoder, which sends a keyframe).
    pub fn read_bgra(&mut self, p: &GpuPicture) -> Result<CpuPicture> {
        let source = self.open(&p.source)?;
        let mut d = D3D11_TEXTURE2D_DESC::default();
        unsafe { source.GetDesc(&mut d) };
        let desc = D3D11_TEXTURE2D_DESC { Usage: D3D11_USAGE_STAGING, BindFlags: 0, CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32, MiscFlags: 0, ..d };
        let mut t = None;
        unsafe { self.device.CreateTexture2D(&desc, None, Some(&mut t)) }.context("staging texture")?;
        let staging = t.context("no staging texture")?;
        let mut pic = CpuPicture::new(d.Width, d.Height);
        let mut m = D3D11_MAPPED_SUBRESOURCE::default();
        unsafe {
            self.context.CopyResource(&staging, &source);
            self.context.Map(&staging, 0, D3D11_MAP_READ, 0, Some(&mut m)).context("Map")?;
            for y in 0..d.Height as usize {
                let s = std::slice::from_raw_parts((m.pData as *const u8).add(y * m.RowPitch as usize), pic.stride);
                pic.data[y * pic.stride..(y + 1) * pic.stride].copy_from_slice(s);
            }
            self.context.Unmap(&staging, 0);
        }
        Ok(pic)
    }
}
