// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
// Sodium Remote for Android. Plain framework views, no AndroidX and nothing from Google Play
// Services, so it runs on phones without them. The Rust side is this directory's crate
// (src/, Cargo.toml); app/ is the Kotlin app.
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        // The Android Gradle plugin's own libraries only: the app depends on nothing from here.
        google()
        mavenCentral()
        // rustls-platform-verifier's small Kotlin component (the system trust store over JNI).
        maven { url = uri("https://github.com/rustls/rustls-platform-verifier/raw/maven-archive/android-release-support/maven/") }
    }
}

rootProject.name = "SodiumRemote"
include(":app")
