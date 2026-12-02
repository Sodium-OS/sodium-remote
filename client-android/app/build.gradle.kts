// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
// The app. Its dependencies are JNA (UniFFI's bindings call through it), kotlinx-coroutines
// (UniFFI's async calls) and rustls-platform-verifier's Kotlin component: nothing from Google
// Play Services or AndroidX. The native library and the bindings come from ../build-android.sh,
// run before every build.
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val crateDir = rootProject.projectDir
val generated = layout.buildDirectory.dir("generated/rust")

android {
    namespace = "org.sodiumos.remote"
    compileSdk = 35
    ndkVersion = "27.2.12479018"

    defaultConfig {
        applicationId = "org.sodiumos.remote"
        // Android 10: AMediaCodec_getName, MediaCodecInfo.isHardwareAccelerated.
        minSdk = 29
        targetSdk = 35
        versionCode = 1
        versionName = "0.2.4"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets["main"].apply {
        java.srcDir(generated.map { it.dir("kotlin") })
        jniLibs.srcDir(generated.map { it.dir("jniLibs") })
    }

    // Reproducible APKs for F-Droid: no dependency metadata blob signed by Google.
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }
}

kotlin { jvmToolchain(17) }

// The Rust library and its Kotlin bindings, from the crate in this directory.
val rustKotlin by tasks.registering(Exec::class) {
    workingDir = crateDir
    commandLine("./build-android.sh", "kotlin", generated.get().dir("kotlin").asFile.path)
}
val rustJni by tasks.registering(Exec::class) {
    workingDir = crateDir
    commandLine("./build-android.sh", "jni", generated.get().dir("jniLibs").asFile.path)
    environment("ANDROID_NDK_HOME", android.ndkDirectory.path)
}
tasks.named("preBuild") { dependsOn(rustKotlin, rustJni) }

// rustls-platform-verifier's Kotlin component must be the version Cargo.lock has.
abstract class RustlsVersion : ValueSource<String, RustlsVersion.Params> {
    interface Params : ValueSourceParameters {
        val lockFile: RegularFileProperty
    }

    override fun obtain(): String {
        val lines = parameters.lockFile.get().asFile.readLines()
        val i = lines.indexOfFirst { it.trim() == "name = \"rustls-platform-verifier-android\"" }
        return lines.drop(i + 1).firstOrNull { it.trimStart().startsWith("version = ") }
            ?.substringAfter('"')?.substringBefore('"')
            ?: error("rustls-platform-verifier-android not found in Cargo.lock")
    }
}

val rustlsVerifierVersion = providers.of(RustlsVersion::class.java) {
    parameters.lockFile.set(rootProject.layout.projectDirectory.file("../Cargo.lock"))
}

configurations.configureEach {
    resolutionStrategy.eachDependency {
        if (requested.group == "org.rustls" && requested.name == "rustls-platform-verifier") {
            useVersion(rustlsVerifierVersion.get())
        }
    }
}

dependencies {
    implementation("net.java.dev.jna:jna:5.15.0@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("org.rustls:rustls-platform-verifier:latest.release")
}
