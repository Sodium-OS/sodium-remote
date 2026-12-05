#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Requires stable Rust with x86_64-pc-windows-gnu std, a compatible MinGW linker and GNU objdump.
set -euo pipefail
cd "$(dirname "$0")/.."
target=x86_64-pc-windows-gnu
cargo_home="${CARGO_HOME:-$HOME/.cargo}"
target_dir="${CARGO_TARGET_DIR:-target}"
# No host CPU features; zero PE timestamp and hide private builder paths in Rust panic strings.
export RUSTFLAGS="--remap-path-prefix=$PWD=. --remap-path-prefix=$cargo_home=vendor"
cargo fmt --all --check
cargo test --release --locked
cargo run --locked --release -- --inspect
export RUSTFLAGS="$RUSTFLAGS -C link-arg=-Wl,--no-insert-timestamp"
cargo build --locked --release --target "$target"
exe="$target_dir/$target/release/sodium-mf-probe.exe"
objdump="${OBJDUMP:-x86_64-w64-mingw32-objdump}"
file "$exe"
"$objdump" -p "$exe" | awk '/DLL Name:/ {print tolower($3)}' | sort -u
"$objdump" -p "$exe" | awk '/DLL Name:/ {print tolower($3)}' | sort -u | python3 -c '
import sys
seen=set(x.strip() for x in sys.stdin if x.strip())
allowed={"kernel32.dll","msvcrt.dll","ntdll.dll","d3d11.dll","mfplat.dll","ole32.dll","oleaut32.dll","api-ms-win-core-synch-l1-2-0.dll"}
if not {"mfplat.dll","d3d11.dll"} <= seen or seen-allowed:
    raise SystemExit("unexpected or missing direct imports: "+str(sorted(seen)))
'
wc -c <"$exe"
sha256sum "$exe" | awk '{print $1}'
