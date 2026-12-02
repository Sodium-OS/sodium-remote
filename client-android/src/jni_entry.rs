// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The two calls UniFFI can't make, as plain JNI methods of
//! `org.sodiumos.remote.NativeBridge`:
//!
//! - `init(context)`, once at start: hands the app's `Context` to
//!   `rustls-platform-verifier`, so the rendezvous server's certificate is
//!   checked against the phone's own trust store (and any CA the user
//!   installed), and sends the core's log to logcat.
//! - `windowFromSurface(surface)`: the stream view's `Surface` as an
//!   `ANativeWindow*`, for `AndroidVideo`.

use jni::objects::{JClass, JObject};
use jni::EnvUnowned;
use std::ffi::{c_char, c_int, CString};
use std::io::Write;

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_sodiumos_remote_NativeBridge_init<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    context: JObject<'caller>,
) {
    init_logging();
    env.with_env(|env| -> Result<(), jni::errors::Error> { rustls_platform_verifier::android::init_with_env(env, context) })
        .resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}

/// The `ANativeWindow*` behind `surface`, with a reference that the receiver
/// (`AndroidVideo.new`, `AndroidVideo.setWindow`) takes over; 0 if the
/// surface is gone.
#[unsafe(no_mangle)]
pub extern "system" fn Java_org_sodiumos_remote_NativeBridge_windowFromSurface(
    env: *mut jni_sys::JNIEnv,
    _class: jni_sys::jclass,
    surface: jni_sys::jobject,
) -> jni_sys::jlong {
    // SAFETY: env and surface come from the JVM for this call.
    match unsafe { ndk::native_window::NativeWindow::from_surface(env, surface) } {
        Some(w) => {
            // Keep the reference from_surface acquired: the receiver owns it now.
            let p = w.ptr().as_ptr();
            std::mem::forget(w);
            p as jni_sys::jlong
        }
        None => 0,
    }
}

#[link(name = "log")]
unsafe extern "C" {
    fn __android_log_write(prio: c_int, tag: *const c_char, text: *const c_char) -> c_int;
}

/// One log line to logcat under the tag "SodiumRemote".
struct Logcat;

impl Write for Logcat {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let text = String::from_utf8_lossy(buf);
        let text = CString::new(text.trim_end().replace('\0', " ")).unwrap_or_default();
        // 4 is ANDROID_LOG_INFO: tracing puts the level in the line itself.
        // SAFETY: both strings are NUL-terminated and live through the call.
        unsafe { __android_log_write(4, c"SodiumRemote".as_ptr(), text.as_ptr()) };
        Ok(buf.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

fn init_logging() {
    let filter = tracing_subscriber::EnvFilter::new("info");
    let _ = tracing_subscriber::fmt().with_env_filter(filter).with_ansi(false).without_time().with_writer(|| Logcat).try_init();
}
