#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Select the heavy jobs for .github/workflows/ci.yml. PRs compare against their
# merge base; pushes compare the exact old/new trees (including a multi-commit push).
# Missing history or an unfamiliar file must not silently skip a required build.
set -euo pipefail

linux=false windows=false arch=false macos=false
emit() { printf 'linux=%s\nwindows=%s\narch=%s\nmacos=%s\n' "$linux" "$windows" "$arch" "$macos"; }
all_native() { linux=true; windows=true; arch=true; } # macOS is explicitly manual.

event=${1-} base=${2-} head=${3-} requested=${4:-all}
if [[ $event == workflow_dispatch ]]; then
  case "$requested" in
    all) all_native; macos=true ;;
    linux) linux=true ;;
    windows) windows=true ;;
    arch) arch=true ;;
    macos) macos=true ;;
    *) echo "Unknown manual build target: $requested" >&2; exit 2 ;;
  esac
  emit; exit 0
fi

# All-zero 'before' (new ref), stale force-push history, or missing objects:
# there is no trustworthy list of changes. Run all automatic build jobs.
if [[ -z $base || -z $head || $base =~ ^0+$ || $head =~ ^0+$ ]]; then all_native; emit; exit 0; fi
case "$event" in
  pull_request) range="$base...$head" ;;
  push) range="$base..$head" ;;
  *) all_native; emit; exit 0 ;;
esac
paths=$(mktemp)
trap 'rm -f "$paths"' EXIT
if ! git diff --no-ext-diff --no-renames --name-only -z "$range" -- > "$paths"; then
  all_native; emit; exit 0
fi

# --no-renames exposes both the old and new path; -z preserves unusual filenames.
while IFS= read -r -d '' path; do
  case "$path" in
    .github/workflows/ci.yml | tools/ci-changes.sh | tools/test-ci-changes.sh | Cargo.toml | */Cargo.toml)
      all_native; break ;; # cargo needs workspace manifests even for unselected members.
    LICENSING.md | TRADEMARKS.md) all_native; break ;; # shipped packaging inputs
    client-android/* | client-ios/* | client-mac/* | host-desktop/src/mac/* | host-desktop/tests/mac/* | \
    host-desktop/build-opus-mac.sh | host-desktop/build-swift.sh | core/build-swift.sh | tests/e2e/mac_stages.py)
      continue ;;
    packaging/windows/*) windows=true ;;
    packaging/arch/*) arch=true ;;
    docs/* | README.md | README.*.md | CHANGELOG.md | AGENTS.md | CLA.md | CODE_OF_CONDUCT.md | CONTRIBUTING.md | SECURITY.md | llms.txt | .github/*)
      continue ;;
    relay/* | host/* | fcitx5-remote/* | wlclip/* | linux-media/* | client-linux/* | host-desktop/src/linux/*)
      linux=true; arch=true ;;
    *) all_native ;; # includes shared code, unknown directories and tooling
  esac
done < "$paths"
emit
