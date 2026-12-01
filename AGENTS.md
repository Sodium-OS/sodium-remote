# Working on Sodium Remote with a coding agent

This file is for coding agents (and the people who run them) working in this repository. It sums up how the project is laid out, built, tested and checked, and the rules a change has to follow. Where it and another file disagree, the other file wins: [CONTRIBUTING.md](CONTRIBUTING.md), [docs/building/](docs/building/), [docs/compatibility.md](docs/compatibility.md) and [SECURITY.md](SECURITY.md).

## What the project is

Sodium Remote is an open-source remote desktop for Windows, macOS and Linux, under AGPL-3.0-only. Each computer can control the others and be controlled, over its own end-to-end encrypted protocol, with a rendezvous and relay server that people run themselves.

## Layout

The Rust workspace is at the repository root (`Cargo.toml`). [docs/architecture.md](docs/architecture.md) has the full picture.

| Path | What it is |
|---|---|
| `core/` | `remote-core`: the session, crypto (Noise IK, packet sealing), ICE, pairing (SPAKE2), the rendezvous client, mDNS, keys and the `connect` API. Sans-IO; platform code depends on it, never the other way. `brand.rs` holds every public name and path |
| `client-engine/` | `remote-engine`: the stream engine every client shares (connect, pair, decode through FFmpeg, clipboard, the click-to-photon test) |
| `client-linux/` | `remote-client`: the Linux platform layer (Wayland, EGL) and a command-line test client |
| `client-windows/` | `client-windows`: the Windows platform layer (Win32, Direct3D 11, Raw Input, WASAPI) and a command-line test client |
| `client-qt/` | `remote-qt`: the C interface the Qt app drives |
| `host-desktop/` | `host-desktop` and the program `sodium-remote-host`: the host for Windows, macOS and other Linux desktops (through the desktop portal) |
| `host/` | `remoted`: the SodiumOS host. Not a default workspace member |
| `wlclip/` | `remote-wlclip`: a Wayland clipboard for the Linux hosts and clients. Not a default member |
| `linux-media/` | `remote-linux-media`: PipeWire audio and screen capture, shared by the Linux hosts |
| `relay/` | `remote-rendezvous` and the program `sodium-remote-server`, with `relay/deploy/` (deploy scripts, coturn templates) |
| `fcitx5-remote/` | The C++ input-method add-on a SodiumOS host drives (CMake) |
| `app/` | The Qt/QML app for Linux and Windows (CMake) |
| `sodium-ui/` | Sodium UI, the part of the SodiumOS design library the app uses, vendored |
| `client-mac/` | The native Swift app for macOS |
| `packaging/` | `arch/` (the `PKGBUILD`) and `windows/` (the mingw-w64 cross build and staging scripts) |
| `i18n/` | Translation catalogs, glossaries, style guides and their tools |
| `docs/` | User and developer documentation; `docs/reference/` has the protocol and the internals |
| `tests/e2e/` | End-to-end test beds (a separate Cargo project) |
| `tools/` | `spdx-headers.py`, the VM helpers in `tools/vm/`, `sync-sodium-ui.py` |

## Build and test

Exact steps per platform are in [docs/building/linux.md](docs/building/linux.md), [docs/building/windows.md](docs/building/windows.md) and [docs/building/macos.md](docs/building/macos.md). The commands CI runs (`.github/workflows/ci.yml`):

```sh
# Linux (CI uses an Arch Linux container)
cargo build --locked
cargo test --locked
cargo build --locked -p remoted -p remote-wlclip      # the SodiumOS-only crates, not default members
cargo test --locked -p remoted -p remote-wlclip
cmake -S fcitx5-remote -B build/fcitx5-remote -G Ninja && cmake --build build/fcitx5-remote
ctest --test-dir build/fcitx5-remote --output-on-failure
cmake -S app -B build-app -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build-app
ctest --test-dir build-app --output-on-failure
app/tests/smoke.sh build-app                          # needs cage, dbus and mesa

# Windows: cross-compiled from Linux with mingw-w64; there is no MSVC build
packaging/windows/cargo-win.sh build --release -p client-windows
packaging/windows/cargo-win.sh build --release -p host-desktop --bins
packaging/windows/stage-app.sh                        # the whole app; needs build-deps.sh, build-icu.sh and Qt first

# macOS, on a Mac
cd client-mac && ./build-app.sh --test --test-id
```

A plain `cargo build` builds the default members only, and a Linux build machine compiles the Windows client too, for the type check.

## Checks CI runs

On every push to `main` and every pull request, CI runs the build and tests above, the Windows cross build with its "no msvcrt" gate, and the Arch package. The Linux job also runs:

```sh
cargo deny --locked check                 # licenses and advisories (deny.toml)
reuse lint                                # licensing of every file (REUSE.toml)
python3 tools/spdx-headers.py --check     # SPDX headers on source files
i18n/i18n.sh check --strict               # every language present, placeholders and plurals right
i18n/i18n.sh release --strict
```

The Mac job runs only by hand (workflow_dispatch).

There is no formatting or lint step in CI, and the code is not laid out by `rustfmt`'s defaults. Don't run `cargo fmt` or another formatter over the tree: it rewrites files you didn't change. Match the style of the code around your change.

## Licensing headers

New source files carry two SPDX lines in their own comment syntax:

```
SPDX-License-Identifier: AGPL-3.0-only
SPDX-FileCopyrightText: 2026 Ning Bao
```

`python3 tools/spdx-headers.py` adds them and `--check` verifies. Markdown, images, translation catalogs and other files that can't carry a header are covered by `REUSE.toml` instead (documentation is CC-BY-SA-4.0). `reuse lint` must pass.

## Conventions

From [CONTRIBUTING.md](CONTRIBUTING.md) and the history:

- **One change per pull request**, and per commit. Say what changed and why.
- **Commit messages:** a short summary line, then a blank line and a few lines of why. The history leads the summary with the area where it helps ("Windows client: …", "Mac: …", "README: …", "Docs: …"). No trailers are required.
- **Tests:** only what covers the main happy path and the critical boundary cases. No speculative, redundant or defensive tests.
- **Build and test** on the platforms your change touches.
- **The changelog** (`CHANGELOG.md`, Keep a Changelog) lists user-visible changes under `[Unreleased]`. Releases move them under a version; don't change the version in `Cargo.toml` outside a release ([docs/releasing.md](docs/releasing.md)).
- **The CLA.** Every contributor signs the [Contributor License Agreement](CLA.md) once; a bot asks on the first pull request. The CLA is still a draft, and until it has been reviewed the project merges no pull requests from outside contributors.
- **UI text in ten languages.** Every visible string goes through `qsTr`, `tr` or `String(localized:)`, as a whole US English sentence with `%1` or `%n`. Never join pieces of text, never use translated text as data, and size layouts to their content. Read [docs/translating.md](docs/translating.md) before changing any UI.
- **Documentation** describes behaviour in short plain sentences, and is honest about limits. Keep the README's platform table and status list true when behaviour changes.

## Protocol compatibility

[docs/compatibility.md](docs/compatibility.md) is the rule. From control protocol version 6, every release speaks its own version and the one before (N and N−1), so computers one release apart keep working together. The rendezvous API (v1) changes only by addition: new fields, frames, error codes and requests, which older devices and servers ignore. Pairings, keys and the data directory carry across versions. A change that breaks any of this is not a small change: say so, and document it in the protocol reference and the changelog.

## Security-sensitive areas

Changes here need the most care, and a reviewer who understands them:

- `core/src/crypto.rs` and `session.rs`: the Noise IK handshake, packet sealing, nonces, the replay window and rekeying.
- `core/src/pairing.rs`: SPAKE2 pairing. The code must never leave the two devices, not even hashed; a window is one use, five minutes, three attempts.
- `core/src/keys.rs`, `keyprotect.rs`: device keys (DPAPI on Windows, the Keychain on a Mac, mode 0600 files on Linux).
- `core/src/rendezvous.rs`, `server_config.rs`: server trust, CA pinning, signatures bound to the server's name, and where a redirect may go.
- `core/src/lanlimit.rs` and `relay/src/limits.rs`, `tokens.rs`, `turn.rs`: rate limits, enrolment and relay credentials.
- `host-desktop/src/openh264_pin.rs` and `vdd_pin.rs`: pinned SHA-256 values for downloaded or installed binaries.
- `packaging/windows/sudovda/`: the matched display's driver and Sodium Remote's driver-signing certificate.

Don't:

- weaken or skip pairing, key pinning, the Noise handshake, sealing or the replay checks, even for a test or a debug path;
- let a server, relay or log see a pairing code, keys, the stream or clipboard content, or let the server's logs gain IP addresses or secrets;
- download a trust anchor from the server it is meant to check, or add a code path that dials a server nobody configured;
- add telemetry, an update check or any other outbound connection;
- change pinned checksums, signing certificates or their hashes without the maintainer's say;
- commit secrets, private keys or tokens.

Report a vulnerability privately as [SECURITY.md](SECURITY.md) says, never in a public issue or pull request.

## Names and trademarks

"Sodium Remote", "SodiumOS" and "Sodium UI" and the app icon are trademarks ([TRADEMARKS.md](TRADEMARKS.md)). Product names are never translated. Public names and paths live in `core/src/brand.rs`.
