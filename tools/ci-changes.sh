#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Which CI jobs a pull request's changes can affect (.github/workflows/ci.yml).
#
#   tools/ci-changes.sh BASE HEAD    prints linux=, windows= and arch= (true or false) for the files changed from
#                                    the merge base of BASE and HEAD to HEAD
#
# No job builds the Android, iOS or Mac apps, the docs or the other workflows, so edits there run none of them;
# client-android/Cargo.toml still counts, as cargo reads every workspace member's manifest. Each job also leaves
# out what only another platform builds. A deleted or renamed file, a change to this script or to ci.yml, or a
# diff that fails runs every job.
set -uo pipefail

all() { printf 'linux=true\nwindows=true\narch=true\n'; exit 0; }

changes=$(git diff --no-renames --name-status "$1...$2") || all
linux=false windows=false arch=false
while IFS=$'\t' read -r status path; do
  [ -n "$path" ] || continue
  case "$status" in D*) all ;; esac
  case "$path" in
    .github/workflows/ci.yml | tools/ci-changes.sh) all ;;
    client-android/Cargo.toml) ;;
    client-android/* | client-ios/* | client-mac/* | docs/* | *.md | llms.txt | .github/*) continue ;;
  esac
  case "$path" in packaging/windows/* | packaging/arch/*) ;; *) linux=true ;; esac
  case "$path" in relay/* | host/* | fcitx5-remote/* | packaging/arch/*) ;; *) windows=true ;; esac
  case "$path" in packaging/windows/*) ;; *) arch=true ;; esac
done <<< "$changes"
printf 'linux=%s\nwindows=%s\narch=%s\n' "$linux" "$windows" "$arch"
