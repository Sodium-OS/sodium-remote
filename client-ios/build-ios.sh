#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Sodium Remote for iPhone and iPad, on a Mac with Xcode 15 or later and XcodeGen (`brew install xcodegen`; librsvg for the icon):
# builds the core for iOS (device and Apple-silicon simulator), writes the strings and makes SodiumRemote.xcodeproj.
# Then open the project, pick your team under Signing & Capabilities, and run it on a device or a simulator.
#
#   ./build-ios.sh                 the core, the strings and the project
#   ./build-ios.sh --skip-rust     reuse Generated/ (Swift-only changes): the strings and the project
#   ./build-ios.sh --check         off the Mac too: cargo check for iOS and the strings' checks, no project
#
# Debug is the test build (bundle ID com.sodiumos.remote.dev, "Sodium Remote (test)"), Release the release
# (com.sodiumos.remote): they never share data, Keychain items or pairings.
# Everything this writes is ignored by git: Generated/, SodiumRemote.xcodeproj/, the icon's AppIcon.png.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REMOTE=$(cd "$HERE/.." && pwd)
GEN="$HERE/Generated"
SKIP_RUST=0
CHECK=0
for a in "$@"; do
  case "$a" in
    --skip-rust) SKIP_RUST=1 ;;
    --check) CHECK=1 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

say() { printf '\n==> %s\n' "$*"; }

strings() {
  say "strings: the Mac's catalog and App/iOS.xcstrings"
  python3 -I "$REMOTE/client-mac/Tools/check-xcstrings-languages.py" "$HERE/App/iOS.xcstrings"
  python3 -I "$REMOTE/client-mac/Tools/check-xcstrings-languages.py" "$HERE/App/InfoPlist.xcstrings"
  local merged
  merged=$(mktemp)
  python3 -I "$HERE/Tools/strings.py" --merged "$merged"
  python3 -I "$REMOTE/client-mac/Tools/lint-swift-strings.py" "$merged" "$HERE/Sources"
  rm -f "$merged"
  rm -rf "$GEN/Resources"
  python3 -I "$HERE/Tools/strings.py" "$GEN/Resources"
}

if [ "$CHECK" = 1 ]; then
  "$REMOTE/core/build-swift.sh" check-ios
  strings
  say "checked (no project: that needs the Mac)"
  exit 0
fi

[ "$(uname)" = Darwin ] || { echo "build-ios.sh: needs a Mac with Xcode (or run --check)" >&2; exit 2; }
command -v xcodegen >/dev/null || { echo "build-ios.sh: needs XcodeGen (brew install xcodegen)" >&2; exit 2; }

if [ "$SKIP_RUST" = 0 ]; then
  say "remote-core for aarch64-apple-ios and aarch64-apple-ios-sim, and its Swift bindings"
  "$REMOTE/core/build-swift.sh" ios "$GEN"
fi
[ -d "$GEN/RemoteCoreFFI.xcframework" ] || { echo "build-ios.sh: Generated/ is missing: run without --skip-rust once" >&2; exit 2; }

strings

# The home-screen icon: iOS wants one full-bleed 1024 px PNG (it rounds the corners itself), drawn here from
# App/AppIcon.svg. rsvg-convert comes with `brew install librsvg`; without it the app builds with no icon.
ICON="$HERE/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
if command -v rsvg-convert >/dev/null; then
  say "app icon from App/AppIcon.svg"
  rsvg-convert -w 1024 -h 1024 -b '#0E1018' "$HERE/App/AppIcon.svg" -o "$ICON"
elif [ ! -f "$ICON" ]; then
  echo "build-ios.sh: no rsvg-convert (brew install librsvg): the app has no icon this time" >&2
fi

say "SodiumRemote.xcodeproj"
cd "$HERE"
xcodegen generate --spec project.yml

say "done"
echo "  open \"$HERE/SodiumRemote.xcodeproj\", set your team, and run (or: xcodebuild -scheme SodiumRemote -destination 'generic/platform=iOS Simulator' build)"
