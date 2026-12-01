#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Qt for Windows on UCRT, built once by a maintainer and served from remote.sodiumos.com/prebuilt/, so CI downloads it
# instead of compiling Qt for hours. The archive is exactly what build-qt-ucrt.sh installs (from its pinned sources, in
# an archlinux:latest container like CI's); its SHA-256 is pinned below, so CI only ever unpacks that one file.
#
#   qt-ucrt-prebuilt.sh fetch          download the pinned archive, check it, unpack it as remote/build/qt-win-ucrt/<version>/
#   qt-ucrt-prebuilt.sh pack OUTDIR    (maintainer) archive a finished build-qt-ucrt.sh output into OUTDIR and print the pin
#
# A new Qt version or a changed build-qt-ucrt.sh needs a new archive: build Qt (build-qt-ucrt.sh, in the container), pack
# it, bump QT_UCRT_BUILD, copy the archive to the server's /prebuilt/ and paste the printed SHA-256 below.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REMOTE=$(cd "$HERE/../.." && pwd)
QT_VER=$(sed -n 's/^QT_VER=//p' "$HERE/build-qt-ucrt.sh")
QT_UCRT_BUILD=1
QT_UCRT_SHA=d7f569e63b9107736c35e3fe3b9e0db04c1656f276fbc2caf788da5859ee1b75
URL=${QT_UCRT_URL:-https://remote.sodiumos.com/prebuilt}
NAME=qt-win-ucrt-$QT_VER-$QT_UCRT_BUILD.tar.zst
DEST=$REMOTE/build/qt-win-ucrt/$QT_VER
die() { echo "qt-ucrt-prebuilt: $*" >&2; exit 1; }

case ${1:-} in
  fetch)
    [[ $QT_UCRT_SHA =~ ^[0-9a-f]{64}$ ]] || die "no pinned archive for Qt $QT_VER yet"
    tmp=$REMOTE/build/$NAME
    mkdir -p "$REMOTE/build"
    if ! { [[ -f $tmp ]] && echo "$QT_UCRT_SHA  $tmp" | sha256sum -c --status; }; then
      curl -fL --retry 5 --retry-all-errors -o "$tmp.part" "$URL/$NAME"
      echo "$QT_UCRT_SHA  $tmp.part" | sha256sum -c --status || die "$NAME does not match its pinned SHA-256"
      mv "$tmp.part" "$tmp"
    fi
    rm -rf "$DEST"; mkdir -p "$DEST"
    tar --zstd -xf "$tmp" -C "$DEST"
    # The build's install prefix is written into some text files (CMake toolchain, pkg-config, qmake); point them here.
    old=$(cat "$DEST/.qt-prefix")
    grep -rIlF "$old" "$DEST" | xargs -r sed -i "s|$old|$DEST|g"
    echo "Qt $QT_VER for Windows (UCRT): $DEST"
    ;;
  pack)
    out=${2:?OUTDIR}; mkdir -p "$out"
    [[ -f $DEST/bin/Qt6Core.dll ]] || die "no finished build-qt-ucrt.sh output in $DEST"
    prefix=$(sed -n 's|^prefix=||p' "$DEST/lib/pkgconfig/Qt6Core.pc")
    [[ -n $prefix ]] || die "cannot read the build's install prefix"
    printf '%s\n' "$prefix" > "$DEST/.qt-prefix"
    tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 --exclude=./opengl32sw.dll \
      -C "$DEST" -cf - . | zstd -19 -T0 -q -o "$out/$NAME" -f
    sha256sum "$out/$NAME"
    ;;
  *) die "usage: qt-ucrt-prebuilt.sh fetch | pack OUTDIR" ;;
esac
