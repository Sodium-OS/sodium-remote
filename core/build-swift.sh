#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# The Swift side of remote-core.
#
#   build-swift.sh bindings <out dir>   generate RemoteCore.swift, RemoteCoreFFI.h and
#                                       RemoteCoreFFI.modulemap (works on Linux)
#   build-swift.sh check-mac            cargo check for aarch64-apple-darwin (no linking)
#   build-swift.sh mac <out dir>        on the Mac: the static library for Xcode (libremote_ffi.a,
#                                       core only; host-desktop/build-swift.sh makes the app's), plus bindings
#   build-swift.sh check-ios            cargo check for aarch64-apple-ios and aarch64-apple-ios-sim (no linking)
#   build-swift.sh ios <out dir>        on the Mac: RemoteCoreFFI.xcframework (device and Apple-silicon simulator,
#                                       with the C header and module map) and RemoteCore.swift, for client-ios
#
# The bindings come from the compiled library's metadata, so they always match
# the Rust they were generated from.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WS=$(cd "$HERE/.." && pwd)
MANIFEST="$WS/Cargo.toml"

bindings() {
  local out=${1:?out dir}
  local profile=${2:-debug}
  local flag=()
  [ "$profile" = release ] && flag=(--release)
  # A cdylib only for the bindgen to read; the crate itself stays an rlib.
  cargo rustc --manifest-path "$MANIFEST" -p remote-core --lib --features ffi "${flag[@]}" --crate-type cdylib
  local lib="$WS/target/$profile/libremote_core.so"
  [ -f "$lib" ] || lib="$WS/target/$profile/libremote_core.dylib"
  mkdir -p "$out"
  out=$(cd "$out" && pwd)
  # The bindgen reads uniffi.toml through `cargo metadata` in the workspace.
  cd "$WS"
  cargo run --manifest-path "$MANIFEST" -q -p remote-core --features uniffi-cli --bin uniffi-bindgen -- \
    generate --library "$lib" --language swift --out-dir "$out"
  echo "wrote $(ls "$out" | tr '\n' ' ')to $out"
}

# Off the Mac there's no Apple SDK, so ring's build script can't compile its C
# for an Apple target. `cargo check` never links, so a stub compiler that
# writes empty objects is enough to type-check every Rust crate.
stub_cc() {
  [ "$(uname)" = Darwin ] && return 0
  stub=$(mktemp -d)
  trap 'rm -rf "$stub"' EXIT
  cat > "$stub/cc" <<'STUB'
#!/bin/sh
# cc-rs first asks the compiler family (answer: clang, not clang-cl), then
# compiles with -o.
case " $* " in
  *detect_compiler_family.c*) echo '"clang"'; echo '"gcc"'; exit 0 ;;
  *" -? "*) exit 1 ;;
esac
out=""
while [ $# -gt 0 ]; do [ "$1" = -o ] && { out=$2; shift; }; shift; done
[ -n "$out" ] && : > "$out"
exit 0
STUB
  # cc-rs asks xcrun for the SDK of an iOS target: any directory will do, nothing is compiled. (Its own
  # directory: the host's linker is `cc` on the PATH and must stay the real one.)
  mkdir "$stub/bin"
  printf '#!/bin/sh\necho %s\n' "$stub" > "$stub/bin/xcrun"
  chmod +x "$stub/cc" "$stub/bin/xcrun"
  export PATH="$stub/bin:$PATH"
  local t
  for t in "$@"; do
    t=${t//-/_}
    export "CC_$t=$stub/cc" "AR_$t=ar"
  done
}

need_targets() {
  local t
  for t in "$@"; do
    rustup target list --installed | grep -qx "$t" || rustup target add "$t"
  done
}

IOS_TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim)

case "${1:-}" in
  bindings) bindings "${2:-}" ;;
  check-mac)
    need_targets aarch64-apple-darwin
    stub_cc aarch64-apple-darwin
    cargo check --manifest-path "$MANIFEST" -p remote-core --features ffi --target aarch64-apple-darwin
    ;;
  check-ios)
    need_targets "${IOS_TARGETS[@]}"
    stub_cc "${IOS_TARGETS[@]}"
    for t in "${IOS_TARGETS[@]}"; do
      cargo check --manifest-path "$MANIFEST" -p remote-core --features ffi --target "$t"
    done
    ;;
  ios)
    out=${2:?out dir}
    [ "$(uname)" = Darwin ] || { echo "build-swift.sh ios: needs a Mac with Xcode (xcodebuild makes the xcframework)" >&2; exit 2; }
    need_targets "${IOS_TARGETS[@]}"
    # The C in the core (ring's) is built for the app's minimum (project.yml), not the SDK's own version.
    export IPHONEOS_DEPLOYMENT_TARGET=${IPHONEOS_DEPLOYMENT_TARGET:-17.0}
    mkdir -p "$out"
    out=$(cd "$out" && pwd)
    gen=$(mktemp -d)
    bindings "$gen" release
    rm -rf "$out/RemoteCoreFFI.xcframework" "$out/headers"
    mkdir -p "$out/headers" "$out/RemoteCore"
    cp "$gen/RemoteCoreFFI.h" "$out/headers/"
    # Xcode adds an xcframework's Headers to the module search path: `import RemoteCoreFFI` then finds this map.
    cp "$gen/RemoteCoreFFI.modulemap" "$out/headers/module.modulemap"
    cp "$gen/RemoteCore.swift" "$out/RemoteCore/"
    args=()
    for t in "${IOS_TARGETS[@]}"; do
      # rustc names the system libraries the archive needs; project.yml links them (native-static-libs.txt to compare).
      cargo rustc --manifest-path "$MANIFEST" -p remote-core --lib --features ffi --release --crate-type staticlib --target "$t" \
        -- --print native-static-libs 2>&1 | tee "$gen/rustc-$t.log"
      if grep -q 'native-static-libs:' "$gen/rustc-$t.log"; then
        grep -h 'native-static-libs:' "$gen/rustc-$t.log" | sed 's/.*native-static-libs: //' > "$out/native-static-libs.txt"
      fi
      args+=(-library "$WS/target/$t/release/libremote_core.a" -headers "$out/headers")
    done
    xcodebuild -create-xcframework "${args[@]}" -output "$out/RemoteCoreFFI.xcframework"
    rm -rf "$gen" "$out/headers"
    echo "wrote RemoteCoreFFI.xcframework and RemoteCore/RemoteCore.swift to $out"
    ;;
  mac)
    out=${2:?out dir}
    cargo rustc --manifest-path "$MANIFEST" -p remote-core --lib --features ffi --release --crate-type staticlib \
      --target aarch64-apple-darwin
    mkdir -p "$out"
    cp "$WS/target/aarch64-apple-darwin/release/libremote_core.a" "$out/libremote_ffi.a"
    bindings "$out" release
    ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
