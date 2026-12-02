# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# JNA and the UniFFI bindings are reached by reflection and from native code.
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-dontwarn java.awt.**
-keep class org.sodiumos.remote.core.** { *; }
-keep class org.sodiumos.remote.android.** { *; }
-keep class org.sodiumos.remote.NativeBridge { *; }
# rustls-platform-verifier calls its Kotlin side over JNI.
-keep, includedescriptorclasses class org.rustls.platformverifier.** { *; }
