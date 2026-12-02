#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# The Android app's native library and its Kotlin bindings.
#
#   build-android.sh check                  cargo check for arm64 and x86_64 Android (no NDK needed)
#   build-android.sh kotlin <out dir>       the Kotlin bindings (remote-core's and this crate's)
#   build-android.sh jni <jniLibs dir>      on a machine with the NDK ($ANDROID_NDK_HOME): release
#                                           libsodium_remote_android.so for arm64-v8a and x86_64
#
# The app (android/) runs `kotlin` and `jni` before Gradle builds it. The bindings come from the
# compiled library's metadata, so they always match the Rust they were generated from.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WS=$(cd "$HERE/.." && pwd)
MANIFEST="$WS/Cargo.toml"
# The oldest Android the app runs on (android/app/build.gradle.kts minSdk).
API=29
TARGETS=(aarch64-linux-android x86_64-linux-android)

abi() {
  case "$1" in
    aarch64-linux-android) echo arm64-v8a ;;
    x86_64-linux-android) echo x86_64 ;;
  esac
}

case "${1:-}" in
  check)
    # Without the NDK, ring's build script can't compile its C for Android.
    # `cargo check` never links, so a stub compiler that writes empty objects
    # is enough to type-check every Rust crate.
    stub=$(mktemp -d)
    trap 'rm -rf "$stub"' EXIT
    cat > "$stub/cc" <<'STUB'
#!/bin/sh
case " $* " in
  *detect_compiler_family.c*) echo '"clang"'; echo '"gcc"'; exit 0 ;;
  *" -? "*) exit 1 ;;
esac
out=""
while [ $# -gt 0 ]; do [ "$1" = -o ] && { out=$2; shift; }; shift; done
[ -n "$out" ] && : > "$out"
exit 0
STUB
    chmod +x "$stub/cc"
    for t in "${TARGETS[@]}"; do
      rustup target list --installed | grep -qx "$t" || rustup target add "$t"
      v=${t//-/_}
      env "CC_$v=$stub/cc" "AR_$v=ar" cargo check --manifest-path "$MANIFEST" -p client-android --target "$t"
    done
    ;;
  kotlin)
    out=${2:?out dir}
    # A host build of the library only for the bindgen to read.
    cargo build --manifest-path "$MANIFEST" -p client-android --lib
    mkdir -p "$out"
    out=$(cd "$out" && pwd)
    cd "$WS"
    cargo run --manifest-path "$MANIFEST" -q -p remote-core --features uniffi-cli --bin uniffi-bindgen -- \
      generate --library "$WS/target/debug/libsodium_remote_android.so" --language kotlin --out-dir "$out" --no-format
    ;;
  jni)
    out=${2:?jniLibs dir}
    ndk=${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the NDK (r27 or later)}
    case "$(uname -s)" in
      Linux) host=linux-x86_64 ;;
      Darwin) host=darwin-x86_64 ;;
      *) echo "build on Linux or macOS" >&2; exit 2 ;;
    esac
    bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
    for t in "${TARGETS[@]}"; do
      rustup target list --installed | grep -qx "$t" || rustup target add "$t"
      v=${t//-/_}
      V=$(echo "$v" | tr a-z A-Z)
      env "CC_$v=$bin/$t$API-clang" "AR_$v=$bin/llvm-ar" "CARGO_TARGET_${V}_LINKER=$bin/$t$API-clang" \
        cargo build --manifest-path "$MANIFEST" -p client-android --lib --release --target "$t"
      mkdir -p "$out/$(abi "$t")"
      cp "$WS/target/$t/release/libsodium_remote_android.so" "$out/$(abi "$t")/"
    done
    ;;
  *) sed -n '4,11p' "$0"; exit 2 ;;
esac
