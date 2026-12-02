// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The Android client's native library (`libsodium_remote_android.so`).
//!
//! One `.so` holds remote-core's UniFFI surface (`RemoteClient`, pairing,
//! presence, input, the message types) and this crate's own: the video path,
//! which never leaves Rust. Kotlin creates the stream view's `SurfaceView`,
//! turns its `Surface` into a window with `NativeBridge.windowFromSurface`,
//! and hands that to [`AndroidVideo::new`]; from then on every video frame goes
//! from the core's thread to `AMediaCodec` and straight onto that surface
//! (`video.rs`), with no copy into the JVM and nothing for the garbage
//! collector.
//!
//! Only what every Android phone has is used: the NDK's media and window APIs
//! and the system trust store (through `rustls-platform-verifier`). Nothing
//! from Google Play Services, so the app runs on phones without it.
//!
//! The JNI entry points (`Java_org_sodiumos_remote_NativeBridge_*`) are the
//! two calls UniFFI can't make: one takes a `Surface`, the other the app's
//! `Context`.

uniffi::setup_scaffolding!("sodium_remote_android");

pub mod annexb;
#[cfg(target_os = "android")]
mod jni_entry;
#[cfg(target_os = "android")]
mod video;

use remote_core::ffi::{RemoteClient, RemoteError};
use remote_core::msg::Codec;
use std::collections::HashMap;
use std::sync::Arc;

/// The keyboard-page HID usage for a hardware key's scan code
/// (`KeyEvent.getScanCode()`, an evdev code on Android), or none.
#[uniffi::export]
pub fn usage_for_scan_code(code: u32) -> Option<u16> {
    remote_core::hid::evdev_to_hid(code)
}

/// What the decoder is doing, for the stream screen's details.
#[derive(uniffi::Record, Clone, Debug, Default)]
pub struct DecoderInfo {
    /// The decoder's name (`c2.qti.hevc.decoder.low_latency`), empty until one runs.
    pub name: String,
    /// The low-latency settings it accepted ("low-latency", a vendor key), empty if none.
    pub low_latency: String,
    pub frames_shown: u64,
    /// Decoded but replaced by a newer picture before it was shown (latest wins).
    pub frames_skipped: u64,
    pub decode_errors: u64,
    /// Median last packet → decoded over the last 120 frames, microseconds.
    pub decode_us_p50: u32,
}

/// The stream's decoder: frames from `client` go to `AMediaCodec`, which
/// draws into the stream view's surface.
#[derive(uniffi::Object)]
pub struct AndroidVideo {
    client: Arc<RemoteClient>,
    #[cfg(target_os = "android")]
    dec: Arc<video::Decoder>,
}

#[uniffi::export]
impl AndroidVideo {
    /// Decode into `window` (from `NativeBridge.windowFromSurface`; this takes
    /// its reference). `decoders` maps a MIME type ("video/hevc") to the
    /// decoder the app picked for it with `MediaCodecList` (hardware and low
    /// latency first); a type it leaves out takes the system's default. Video
    /// frames stop reaching `ClientListener.onEvent` until [`AndroidVideo::stop`].
    #[uniffi::constructor]
    pub fn new(client: Arc<RemoteClient>, window: u64, decoders: HashMap<String, String>) -> Result<Arc<Self>, RemoteError> {
        #[cfg(target_os = "android")]
        {
            let dec = video::Decoder::start(client.clone(), window, decoders).map_err(|message| RemoteError::Failed { message })?;
            client.set_video_output(Some(dec.clone()));
            Ok(Arc::new(AndroidVideo { client, dec }))
        }
        #[cfg(not(target_os = "android"))]
        {
            let _ = (client, window, decoders);
            Err(RemoteError::Failed { message: "AndroidVideo runs only on Android".into() })
        }
    }

    /// The stream's codec (`Welcome`, `Msg::Format`). A change starts a new
    /// decoder at the next keyframe.
    pub fn set_codec(&self, codec: Codec) {
        #[cfg(target_os = "android")]
        self.dec.set_codec(codec);
        #[cfg(not(target_os = "android"))]
        let _ = codec;
    }

    /// A new connection: frame ids start over and a keyframe comes first.
    pub fn reconnected(&self) {
        #[cfg(target_os = "android")]
        self.dec.reconnected();
    }

    /// The surface was recreated: decode into `window` from the next keyframe
    /// on (this takes its reference).
    pub fn set_window(&self, window: u64) {
        #[cfg(target_os = "android")]
        self.dec.set_window(window);
        #[cfg(not(target_os = "android"))]
        let _ = window;
    }

    pub fn info(&self) -> DecoderInfo {
        #[cfg(target_os = "android")]
        return self.dec.info();
        #[cfg(not(target_os = "android"))]
        DecoderInfo::default()
    }

    /// Stop decoding and give frames back to `ClientListener.onEvent`. Call it
    /// before the surface is destroyed.
    pub fn stop(&self) {
        self.client.set_video_output(None);
        #[cfg(target_os = "android")]
        self.dec.stop();
    }
}
