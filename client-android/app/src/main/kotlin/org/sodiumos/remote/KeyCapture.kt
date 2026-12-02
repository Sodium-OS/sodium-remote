// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.content.ComponentName
import android.os.Build

/**
 * System shortcuts (Alt+Tab, the Meta key, Meta+D) go to the computer while the stream has focus, where the
 * phone lets an app take them: Android 16 QPR1's keyboard capture (the CAPTURE_KEYBOARD permission), or the
 * Meta key request Samsung's phones have for DeX. Elsewhere the phone keeps them. Both are reached by
 * reflection: the first is newer than the SDK the app builds with, the second is Samsung's own.
 */
internal object KeyCapture {
    fun set(activity: Activity, on: Boolean) {
        if (Build.VERSION.SDK_INT >= 36 && window(activity, on)) return
        samsung(activity, on)
    }

    private fun window(a: Activity, on: Boolean): Boolean = try {
        val p = a.window.attributes
        p.javaClass.getMethod("setKeyboardCaptureEnabled", Boolean::class.javaPrimitiveType).invoke(p, on)
        a.window.attributes = p
        true
    } catch (_: ReflectiveOperationException) {
        false
    } catch (_: SecurityException) {
        false
    }

    private fun samsung(a: Activity, on: Boolean) {
        try {
            val c = Class.forName("com.samsung.android.view.SemWindowManager")
            val m = c.getMethod("getInstance").invoke(null) ?: return
            c.getDeclaredMethod("requestMetaKeyEvent", ComponentName::class.java, Boolean::class.javaPrimitiveType)
                .invoke(m, a.componentName, on)
        } catch (_: ReflectiveOperationException) {
        } catch (_: SecurityException) {
        }
    }
}
