#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# SPDX-FileCopyrightText: 2026 Ning Bao
# Signs an unsigned build of the matched display's driver (the "sodium-remote-display-unsigned" artifact of
# .github/workflows/sudovda.yml) with Sodium Remote's own key, on the machine that keeps it: the DLL and the catalog, with
# osslsigncode, SHA-256, timestamped. Records the artifact's SHA-256 and the commit it was built from in UPSTREAM, and puts
# the signed files in OUT for pin.sh and stage-app.sh.
#
#   packaging/windows/sudovda/sign.sh --run RUN_ID [--out DIR] [--no-timestamp]
#   packaging/windows/sudovda/pin.sh --write
#
# --run takes the workflow run's ID (the number in its address) and signs only an artifact of a run of sudovda.yml on main
# of Sodium-OS/sodium-remote, started by a push or by hand, never a pull request's: the BUILDINFO and SHA256SUMS that the
# checks below read are written by the build itself, so they say nothing about which source it ran. The zip is fetched with
# gh and must match the digest GitHub recorded for the artifact. For a build of your own (build.ps1's output zipped), pass
# --local ZIP instead.
#
# OUT defaults to remote/build/sudovda. The key: signing.pfx in $SODIUM_REMOTE_SIGNING_DIR (default
# ~/.local/share/sodium-remote-signing, from make-cert.sh), its password in $SODIUM_REMOTE_SIGNING_PASS (asked for when
# unset; handed to osslsigncode through a pipe, never on a command line). Needs osslsigncode (2.5 or later), python3,
# sha256sum and openssl, and gh with --run.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REMOTE=$(cd "$HERE/../../.." && pwd)
REPO=Sodium-OS/sodium-remote ARTIFACT=sodium-remote-display-unsigned
OUT=$REMOTE/build/sudovda ZIP= RUN= TS=http://timestamp.digicert.com
usage() { echo "usage: sign.sh --run RUN_ID | --local ARTIFACT.zip [--out DIR] [--no-timestamp]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case $1 in
    --run) RUN=${2:?--run needs a run ID}; shift 2 ;;
    --local) ZIP=${2:?--local needs a zip}; shift 2 ;;
    --out) OUT=${2:?--out needs a folder}; shift 2 ;;
    --no-timestamp) TS=; shift ;;
    *) usage ;;
  esac
done
[[ -n $RUN && -z $ZIP || -z $RUN && -f $ZIP ]] || usage
for t in osslsigncode python3 sha256sum openssl ${RUN:+gh}; do command -v $t >/dev/null || { echo "missing tool: $t" >&2; exit 1; }; done
KEYDIR=${SODIUM_REMOTE_SIGNING_DIR:-$HOME/.local/share/sodium-remote-signing}
PFX=$KEYDIR/signing.pfx
[[ -f $PFX ]] || { echo "no key at $PFX: run make-cert.sh first" >&2; exit 1; }
FILES=(SodiumRemoteDisplay.inf SodiumRemoteDisplay.dll sodiumremotedisplay.cat)

mkdir -p "$REMOTE/build"
work=$(mktemp -d "$REMOTE/build/sign.XXXXXX")
trap 'rm -rf "$work"' EXIT

# The run: sudovda.yml on main of this repository, from a push or by hand. Then its artifact, checked against its digest.
if [[ -n $RUN ]]; then
  [[ $RUN =~ ^[0-9]+$ ]] || { echo "--run takes the run's number" >&2; exit 2; }
  IFS=$'\t' read -r wf event branch from sha < <(gh api "repos/$REPO/actions/runs/$RUN" \
    --jq '[.path, .event, .head_branch, .head_repository.full_name, .head_sha] | @tsv')
  [[ $wf == .github/workflows/sudovda.yml ]] || { echo "run $RUN is $wf, not sudovda.yml" >&2; exit 1; }
  [[ $event == push || $event == workflow_dispatch ]] || { echo "run $RUN was started by $event, not a push or by hand" >&2; exit 1; }
  [[ $branch == main && ${from,,} == "${REPO,,}" ]] || { echo "run $RUN built $from:$branch, not $REPO:main" >&2; exit 1; }
  IFS=$'\t' read -r id digest < <(gh api "repos/$REPO/actions/runs/$RUN/artifacts" \
    --jq ".artifacts[] | select(.name == \"$ARTIFACT\" and (.expired | not)) | [.id, .digest] | @tsv")
  [[ -n ${id:-} && ${digest:-} == sha256:* ]] || { echo "run $RUN has no $ARTIFACT artifact with a digest" >&2; exit 1; }
  ZIP=$work/$ARTIFACT.zip
  gh api "repos/$REPO/actions/artifacts/$id/zip" >"$ZIP"
  [[ $(sha256sum "$ZIP" | cut -d' ' -f1) == "${digest#sha256:}" ]] || { echo "the downloaded zip doesn't match the artifact's digest" >&2; exit 1; }
  echo "run $RUN: sudovda.yml on $REPO main at $sha ($event), artifact $id"
fi
python3 -I -m zipfile -e "$ZIP" "$work/in"
in=$work/in
for f in "${FILES[@]}" BUILDINFO SHA256SUMS; do [[ -f $in/$f ]] || { echo "the artifact has no $f" >&2; exit 1; }; done
# Written by PowerShell: CRLF.
sed -i 's/\r$//' "$in/BUILDINFO" "$in/SHA256SUMS"
(cd "$in" && sha256sum --quiet -c SHA256SUMS) || { echo "the artifact's files don't match its SHA256SUMS" >&2; exit 1; }

# Built from the pinned commit with exactly this tree's patches.
commit=$(sed -n 's/^pub const COMMIT: &str = "\(.*\)";/\1/p' "$REMOTE/host-desktop/src/vdd_pin.rs")
read -r _ _ built <<<"$(grep '^upstream ' "$in/BUILDINFO")"
[[ $built == "$commit" ]] || { echo "built from SudoVDA $built, but vdd_pin.rs pins $commit" >&2; exit 1; }
want=$(cd "$HERE/patches" && for p in *.patch; do echo "patch $(sha256sum "$p" | cut -d' ' -f1) $p"; done)
[[ $(grep '^patch ' "$in/BUILDINFO") == "$want" ]] || { echo "built with other patches than packaging/windows/sudovda/patches/" >&2; exit 1; }
self=$(sed -n 's/^sodium-remote //p' "$in/BUILDINFO")
run=$(sed -n 's/^run //p' "$in/BUILDINFO")

if [[ -z ${SODIUM_REMOTE_SIGNING_PASS:-} ]]; then
  read -r -s -p "Password for the signing key: " SODIUM_REMOTE_SIGNING_PASS; echo
fi
sign() {
  osslsigncode sign -pkcs12 "$PFX" -readpass <(printf '%s' "$SODIUM_REMOTE_SIGNING_PASS") -h sha256 \
    ${TS:+-ts "$TS"} -in "$in/$1" -out "$in/$1.signed" >/dev/null
  mv "$in/$1.signed" "$in/$1"
}
# The DLL first. The catalog holds the DLL's Authenticode hash, which leaves out the signature, so it should stay valid
# (Windows checks it at install; docs/reference/host-desktop.md, "Building the driver").
sign SodiumRemoteDisplay.dll
sign sodiumremotedisplay.cat

rm -rf "$OUT"
mkdir -p "$OUT"
for f in "${FILES[@]}"; do cp "$in/$f" "$OUT/"; done
cp "$in/BUILDINFO" "$OUT/"
zipsum=$(sha256sum "$ZIP" | cut -d' ' -f1)
line="signed build $(date -u +%F): artifact sha256 $zipsum, built from sodium-remote $self${run:+ ($run)}"
sed -i '/^signed build /d' "$HERE/UPSTREAM"
echo "$line" >>"$HERE/UPSTREAM"
echo "artifact zip SHA-256: $zipsum"
echo "signed into $OUT; recorded in $HERE/UPSTREAM. Next: packaging/windows/sudovda/pin.sh --write"
