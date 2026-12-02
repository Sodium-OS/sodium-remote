// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.content.Context
import android.view.Surface

/** The two native calls UniFFI can't make (client-android/src/jni_entry.rs). */
object NativeBridge {
    init {
        System.loadLibrary("sodium_remote_android")
    }

    /** Once, before the core starts: the system trust store for TLS, and logcat for the log. */
    @JvmStatic external fun init(context: Context)

    /** The surface as an `ANativeWindow*` whose reference `AndroidVideo` takes over; 0 if it's gone. */
    @JvmStatic external fun windowFromSurface(surface: Surface): Long
}
