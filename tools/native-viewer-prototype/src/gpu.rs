// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Strict, optional surface smoke: no WARP fallback, no locks/readback, no swap chain.
//! Each output texture must be shader-readable, and its luma and chroma planes must take shader views.
use super::{Step, R};
use sodium_mf_probe::{H, W};
use windows::{
    core::{IUnknown, Interface},
    Win32::{
        Foundation::HMODULE,
        Graphics::{
            Direct3D::{D3D_DRIVER_TYPE_HARDWARE, D3D_SRV_DIMENSION_TEXTURE2DARRAY},
            Direct3D11::*,
            Dxgi::Common::{
                DXGI_FORMAT, DXGI_FORMAT_NV12, DXGI_FORMAT_R8G8_UNORM, DXGI_FORMAT_R8_UNORM,
            },
        },
        Media::MediaFoundation::*,
    },
};

pub(super) struct Gpu {
    manager: IMFDXGIDeviceManager,
    device: ID3D11Device,
    identity: IUnknown,
}
/// What the presenter needs: decoder output it can sample as luma and chroma planes.
const BIND: u32 = (D3D11_BIND_DECODER.0 | D3D11_BIND_SHADER_RESOURCE.0) as u32;
impl Gpu {
    pub(super) unsafe fn new() -> R<Self> {
        let mut dev = None;
        let mut ctx = None;
        D3D11CreateDevice(
            None,
            D3D_DRIVER_TYPE_HARDWARE,
            HMODULE::default(),
            D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            None,
            D3D11_SDK_VERSION,
            Some(&mut dev),
            None,
            Some(&mut ctx),
        )
        .at("create D3D11 hardware video device")?;
        let dev = dev.ok_or("D3D11 returned null device")?;
        let ctx = ctx.ok_or("D3D11 returned null context")?;
        // Serialize immediate-context access: MF may make D3D calls from its own threads.
        let mt = ctx.cast::<ID3D11Multithread>().at("ID3D11Multithread")?;
        let _previous = mt.SetMultithreadProtected(true);
        if !mt.GetMultithreadProtected().as_bool() {
            return Err("D3D multithread protection not enabled".into());
        }
        let mut token = 0;
        let mut manager = None;
        MFCreateDXGIDeviceManager(&mut token, &mut manager).at("MFCreateDXGIDeviceManager")?;
        let manager = manager.ok_or("null DXGI device manager")?;
        manager
            .ResetDevice(&dev, token)
            .at("associate video device with MF")?;
        Ok(Self {
            manager,
            identity: dev.cast::<IUnknown>().at("D3D device identity")?,
            device: dev,
        })
    }
    pub(super) unsafe fn attach(&self, mft: &IMFTransform) -> R<()> {
        let aware = mft
            .GetAttributes()
            .and_then(|a| a.GetUINT32(&MF_SA_D3D11_AWARE))
            .at("query MFT D3D11 awareness")?;
        if aware == 0 {
            return Err("this H.264 MFT is not D3D11-aware".into());
        }
        mft.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, self.manager.as_raw() as usize)
            .at("attach D3D manager before negotiation")?;
        // Without this the decoder may allocate decoder-only textures, which a shader can't read.
        mft.GetOutputStreamAttributes(0)
            .and_then(|a| a.SetUINT32(&MF_SA_D3D11_BINDFLAGS, BIND))
            .at("ask for shader-readable output textures")
    }
    /// Create the views the presenter would sample: luma as R8 and interleaved chroma as R8G8.
    unsafe fn sample_planes(
        &self,
        tex: &ID3D11Texture2D,
        d: &D3D11_TEXTURE2D_DESC,
        slice: u32,
    ) -> R<()> {
        for (format, plane) in [
            (DXGI_FORMAT_R8_UNORM, "luma"),
            (DXGI_FORMAT_R8G8_UNORM, "chroma"),
        ] {
            self.plane_view(tex, d, slice, format)
                .map_err(|e| format!("{plane} shader view: {e}"))?;
        }
        Ok(())
    }
    unsafe fn plane_view(
        &self,
        tex: &ID3D11Texture2D,
        d: &D3D11_TEXTURE2D_DESC,
        slice: u32,
        format: DXGI_FORMAT,
    ) -> R<()> {
        let mut desc = D3D11_SHADER_RESOURCE_VIEW_DESC {
            Format: format,
            ViewDimension: D3D_SRV_DIMENSION_TEXTURE2DARRAY,
            ..Default::default()
        };
        // D3D11CalcSubresource: subresource = mip + array slice * mip levels.
        desc.Anonymous.Texture2DArray = D3D11_TEX2D_ARRAY_SRV {
            MostDetailedMip: slice % d.MipLevels,
            MipLevels: 1,
            FirstArraySlice: slice / d.MipLevels,
            ArraySize: 1,
        };
        let mut view = None;
        self.device
            .CreateShaderResourceView(tex, Some(&desc), Some(&mut view))
            .at("CreateShaderResourceView")?;
        view.map(drop).ok_or_else(|| "null view".into())
    }
    pub(super) unsafe fn surface(&self, s: &IMFSample, i: usize) -> R<()> {
        if s.GetBufferCount().at("DXGI buffer count")? != 1 {
            return Err("expected a single DXGI buffer".into());
        }
        let b = s.GetBufferByIndex(0).at("read GPU sample buffer")?;
        let dx = b
            .cast::<IMFDXGIBuffer>()
            .at("MFT returned system memory; DXGI surface required")?;
        let mut raw = std::ptr::null_mut();
        dx.GetResource(&ID3D11Texture2D::IID, &mut raw)
            .at("IMFDXGIBuffer texture")?;
        if raw.is_null() {
            return Err("DXGI returned a null texture".into());
        }
        // GetResource IID requested above transfers one ID3D11Texture2D reference.
        let tex = ID3D11Texture2D::from_raw(raw);
        let mut d = D3D11_TEXTURE2D_DESC::default();
        tex.GetDesc(&mut d);
        let slice = dx.GetSubresourceIndex().at("DXGI subresource index")?;
        let same_dev = tex
            .GetDevice()
            .at("texture device")?
            .cast::<IUnknown>()
            .at("texture device identity")?;
        if same_dev.as_raw() != self.identity.as_raw()
            || d.Format != DXGI_FORMAT_NV12
            || d.Width < W as u32
            || d.Height < H as u32
            || d.Usage == D3D11_USAGE_STAGING
            || d.CPUAccessFlags != 0
            || d.BindFlags & BIND != BIND
            || d.MipLevels
                .checked_mul(d.ArraySize)
                .is_none_or(|n| slice >= n)
        {
            return Err(format!(
                "frame {i}: unexpected texture ({}x{}, format {}, usage {}, bind 0x{:x}, slice {})",
                d.Width, d.Height, d.Format.0, d.Usage.0, d.BindFlags, slice
            ));
        }
        self.sample_planes(&tex, &d, slice)
            .map_err(|e| format!("frame {i}: {e}"))?;
        if i == 0 {
            println!(
                "DXGI first output: {}x{} format=NV12 array={} slice={} bind=0x{:x}",
                d.Width, d.Height, d.ArraySize, slice, d.BindFlags
            );
        }
        // No Map, copy, CPU lock or presentation. The sample stays alive while using the texture.
        Ok(())
    }
}
