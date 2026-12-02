#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# The LGPL asks for the exact source of the Qt and FFmpeg DLLs in the Windows zip. They are served from
# https://remote.sodiumos.com/sources/, not attached to the GitHub release. This checks that every archive pinned in
# build-qt-ucrt.sh and build-deps.sh is there under its pinned SHA-256, and each of our FFmpeg patches (patches/ffmpeg-*.patch)
# under its own, so a release can't go out without its sources.
#
#   check-hosted-sources.sh          exit 0: all there; exit 1: lists what is missing
#
# To add a new version: `build-qt-ucrt.sh --sources DIR`, `FFMPEG_SOURCE_DIR=DIR build-deps.sh ffmpeg-source`, then
# copy DIR's archives to the server and add their lines to its SHA256SUMS.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
URL=${SOURCES_URL:-https://remote.sodiumos.com/sources}

qt_ver=$(sed -n 's/^QT_VER=//p' "$HERE/build-qt-ucrt.sh")
ff_ver=$(sed -n 's/^FFMPEG_VER=//p' "$HERE/build-deps.sh")
ff_sha=$(sed -n 's/^FFMPEG_SHA=//p' "$HERE/build-deps.sh")
want=("$ff_sha  ffmpeg-$ff_ver.tar.xz")
patches=0
for p in "$HERE"/patches/ffmpeg-*.patch; do want+=("$(sha256sum "$p" | cut -d' ' -f1)  $(basename "$p")"); patches=$((patches + 1)); done
while read -r mod sha; do want+=("$sha  $mod-everywhere-src-$qt_ver.tar.xz"); done \
  < <(sed -n 's/^  \[\([a-z]*\)\]=\([0-9a-f]\{64\}\)$/\1 \2/p' "$HERE/build-qt-ucrt.sh")
(( ${#want[@]} == 5 + patches )) || { echo "check-hosted-sources: expected 4 Qt pins, 1 FFmpeg pin and $patches patches, found ${#want[@]}" >&2; exit 1; }

sums=$(curl -fsSL "$URL/SHA256SUMS") || { echo "check-hosted-sources: cannot fetch $URL/SHA256SUMS" >&2; exit 1; }
bad=0
for line in "${want[@]}"; do
  f=${line#*  }
  if ! grep -qxF "$line" <<<"$sums"; then echo "not listed with its pinned SHA-256: $URL/$f" >&2; bad=1
  elif ! curl -fsSI -o /dev/null "$URL/$f"; then echo "not downloadable: $URL/$f" >&2; bad=1
  else echo "ok  $f"; fi
done
exit $bad
