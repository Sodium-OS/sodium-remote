<!-- SPDX-License-Identifier: AGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: 2026 Ning Bao -->
# Windows Media Foundation decoder probe

A standalone Rust developer diagnostic for a Windows viewer migration. It does **not** implement a viewer, open a network connection, accept remote bitstreams, display pixels, or modify live sessions. No Qt or FFmpeg library is linked. The built-in Microsoft H.264 decoder is activated through COM. No codec pack, FFmpeg fallback or bundled decoder is attempted.

## Use on a real Windows 10/11 x64 machine

Choose a Windows installation with Media Foundation / the Media Feature Pack installed. Copy the provided unsigned test executable, or build the independent workspace using stable Rust and the MSVC x64 C++ build tools:

```powershell
cargo build --release --locked --target x86_64-pc-windows-msvc
.\target\x86_64-pc-windows-msvc\release\sodium-mf-probe.exe --inspect
.\target\x86_64-pc-windows-msvc\release\sodium-mf-probe.exe --self-test
.\target\x86_64-pc-windows-msvc\release\sodium-mf-probe.exe --gpu-surfaces
```

Alternatively, `& .\tools\windows-smoke.ps1 -Exe .\sodium-mf-probe.exe -Gpu` runs all three modes from the supplied PE and prints its hash. Omit `-Gpu` for a machine without a video-capable GPU. No installer or admin privileges are needed. If a system DLL is absent, Windows may refuse to load the program before it can print a diagnostic.

- **`--inspect`** (any OS): splits only the built-in bounded Annex-B clip, reports 493 bytes and one IDR plus five non-IDR pictures; no decoder is exercised.
- **`--self-test`** (Windows): supplies SPS/PPS in-band, submits one timestamped access unit per sample, handles transform backpressure/format change, and drains delayed output. Requires six NV12 pictures in order, logical Y **and interleaved UV** exactly matching 36,864 golden bytes, and PTS within one 100-ns tick. CPU readback is intentional for validation. It is not a render benchmark. Accepting an MF low-latency attribute is not a latency measurement.
- **`--gpu-surfaces`** (Windows + compatible driver): creates a hardware D3D11 video device, enables multithread protection, gives an MF DXGI device manager to the transform **before** media-type negotiation, asks it for shader-readable output textures (`MF_SA_D3D11_BINDFLAGS`: decoder and shader resource), and requires six timestamped, device-matched, non-staging NV12 textures with valid subresource indexes and that binding. On each one it creates the luma (R8) and chroma (R8G8) shader views a presenter would sample. The application does not read back pixels, do an intermediate GPU copy or present. No silent software-device/system-memory fallback. A pass shows that the decoder's own textures can be sampled by a shader on the same device without a copy, not proof of internal zero copies, use of a dedicated decode engine, displayed pixels or latency improvements. A given driver may not accelerate this tiny fixture; no production codec/capability claim follows from either result.

The executable exits nonzero on usage errors, MF failures or content mismatches. Record OS build, GPU and driver, exit code and full stdout/stderr separately for each mode. Production acceptance still requires real network streams, resolution changes/device loss, larger scenes and same-hardware old/new capture-to-present traces. Only 8-bit H.264/NV12 is covered here, not HEVC, AV1, 10-bit or HDR.

## Reproduce from Linux

In the project directory, use stable Rust with the `x86_64-pc-windows-gnu` standard library, a matching MinGW x64 linker, GNU objdump, Python 3, and the `file` utility:

```sh
rustup target add x86_64-pc-windows-gnu
# If your distro names the compiler differently, set CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER.
bash tools/verify-cross.sh
python3 tools/make-fixture.py --check   # optional independent reference; needs ffmpeg + ffprobe
```

The script checks formatting, runs portable release tests and the actual inspector, builds the Windows PE and checks **direct imports** against an explicit allowlist. Set `CARGO_NET_OFFLINE=true` once the locked dependencies are fetched. Release settings: opt-level 3, thin LTO, one codegen unit, abort on panic and strip symbols. No build-machine CPU tuning. The GNU cross-build suppresses the linker timestamp and remaps the source/dependency-cache paths; reproducibility across *different* compilers or SDKs is not promised.

The delivered x64 GNU development PE directly imports Windows system libraries: D3D11, MFPlat, Ole32, OleAut32, Kernel32, Ntdll, the Win32 synchronization API set and **msvcrt.dll**. A system CRT import is expected for this toolchain: this is not a CRT-free executable and does not prove the production viewer's eventual package footprint. Check production MSVC release imports and transitive loads separately. The OS supplies the actual decoder at runtime; a missing Media Feature Pack or unsupported driver is a meaningful failure, not something this inspector can verify statically.

## Fixture and safety boundaries

All original 64×64 synthetic planes are specified in `tools/make-fixture.py`. The committed compressed sample is a Rust byte array; no generator is needed to build or run the probe. The optional independent check decodes the **committed** bytes to planar YUV420 and NV12, verifies every byte, and checks the I/P picture types. `--regenerate` additionally invokes FFmpeg/libx264 on the **developer's** machine and strips encoder SEI. Those tools are not part of the executable or runtime requirements. Codec license/patent or OS distribution obligations for a shipping product are a separate assessment.

The splitter is deliberately limited to the embedded access-unit-delimited test dialect. Do not copy it into a network receive path. The actual client should consume the protocol's existing access-unit boundaries, recovery/keyframe handling, and its own timestamp contract. The decoder reads only this embedded source; COM references/locks and buffer bounds are managed within the probe.

Microsoft references: [H.264 decoder](https://learn.microsoft.com/en-us/windows/win32/medfound/h-264-video-decoder), [basic transform pump](https://learn.microsoft.com/en-us/windows/win32/medfound/basic-mft-processing-model), [Direct3D 11 video decoding](https://learn.microsoft.com/en-us/windows/win32/medfound/direct3d-11-video-decoding-in-media-foundation), [DXGI media buffer](https://learn.microsoft.com/en-us/windows/win32/api/mfobjects/nn-mfobjects-imfdxgibuffer).
