#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Exercise the selector with real Git history, not a hand-fed path list.
set -euo pipefail
script=$(cd -- "$(dirname -- "$0")" && pwd)/ci-changes.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q
git config user.email ci@example.invalid
git config user.name CI
git config commit.gpgsign false
put() { mkdir -p "$(dirname -- "$1")"; printf '%s\n' "${2:-test}" > "$1"; }
commit() { git add -A; git commit -qm test; git rev-parse HEAD; }
count=0
check() {
  local label=$1 expected=$2 got
  shift 2
  got=$(bash "$script" "$@")
  [[ $got == "$expected" ]] || { printf '%s\nExpected:\n%s\nGot:\n%s\n' "$label" "$expected" "$got" >&2; exit 1; }
  ((count+=1))
}
jobs() { printf 'linux=%s\nwindows=%s\narch=%s\nmacos=%s' "$1" "$2" "$3" "$4"; }
none=$(jobs false false false false); native=$(jobs true true true false)
win=$(jobs false true false false); mac=$(jobs false false false true); arch=$(jobs false false true false)

put client-mac/App.swift; put host-desktop/src/mac/input.rs; put relay/src/main.rs
base=$(commit)
put client-mac/App.swift second
mac1=$(commit)
git mv client-mac/App.swift 'client-mac/renamed app.swift'
mac2=$(commit)
git rm -q 'host-desktop/src/mac/input.rs'
mac3=$(commit)
check 'Mac-only PR including deletion and rename' "$none" pull_request "$base" "$mac3"
check 'Mac-only push including deletion and rename' "$none" push "$base" "$mac3"
check 'Empty push' "$none" push "$mac3" "$mac3"
check 'Zero before on new branch' "$native" push 0000000000000000000000000000000000000000 "$mac3"
check 'Missing historical object' "$native" push deadbeef "$mac3" 2>/dev/null

put packaging/windows/test.sh
win1=$(commit)
put client-mac/Other.swift
mac4=$(commit)
check 'Multi-commit push includes earlier Windows change' "$win" push "$mac3" "$mac4"
check 'Earlier Windows change not on newest commit alone' "$none" push "$win1" "$mac4"
git mv packaging/windows/test.sh 'client-mac/test.sh'
renamed=$(commit)
check 'Cross-platform rename includes old Windows path' "$win" push "$mac4" "$renamed"
put $'packaging/arch/a\nb\tfile'
arch1=$(commit)
check 'Unusual filename retains its directory' "$arch" push "$renamed" "$arch1"
put core/src/session.rs
shared=$(commit)
check 'Shared Rust core' "$native" push "$arch1" "$shared"
put client-android/Cargo.toml
manifest=$(commit)
check 'Mobile member manifest still affects workspace' "$native" push "$shared" "$manifest"
put new-subsystem/file
unknown=$(commit)
check 'Unknown path fails open' "$native" push "$manifest" "$unknown"
put relay/src/main.rs changed
relay=$(commit)
check 'Relay-only' "$(jobs true false true false)" push "$unknown" "$relay"
put docs/readme.md
doc=$(commit)
check 'Documentation only' "$none" push "$relay" "$doc"
put LICENSING.md
license=$(commit)
check 'Shipped license text' "$native" push "$doc" "$license"

# A diverged base has an unrelated shared change. Its removal matters for a
# force-push (two endpoints) but not for a PR from the Mac branch (merge base).
git checkout -q --detach "$base"
put core/src/base-only.rs
diverged=$(commit)
check 'PR excludes divergence on base' "$none" pull_request "$diverged" "$mac2"
check 'Force-push includes changes removed from previous tip' "$native" push "$diverged" "$mac2"
check 'Manual macOS only' "$mac" workflow_dispatch '' '' macos
check 'Manual Windows only' "$win" workflow_dispatch '' '' windows
check 'Manual Arch only' "$arch" workflow_dispatch '' '' arch
check 'Manual Linux only' "$(jobs true false false false)" workflow_dispatch '' '' linux
check 'Manual default remains all platforms' "$(jobs true true true true)" workflow_dispatch
printf 'CI platform selection: %s checks passed\n' "$count"
