<p align="center">English | <a href="README.zh-CN.md">简体中文</a></p>

<a href="https://sodiumos.com/remote/">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/banner-light.jpg">
    <img src="docs/assets/readme/banner-dark.jpg" alt="Sodium Remote: remote desktop that feels like sitting there." width="100%">
  </picture>
</a>

<p align="center">
  <a href="#download-and-install"><b>Download</b></a> •
  <a href="#quick-start"><b>Quick start</b></a> •
  <a href="#your-own-server"><b>Self-hosting</b></a> •
  <a href="docs/README.md"><b>Documentation</b></a> •
  <a href="#build-from-source"><b>Build</b></a> •
  <a href="#screenshots"><b>Screenshots</b></a> •
  <a href="https://sodiumos.com/remote/"><b>Website</b></a>
</p>

<p align="center">
  <a href="https://github.com/sodium-os/sodium-remote/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/sodium-os/sodium-remote/ci.yml?branch=main&style=flat-square&label=CI&labelColor=151229"></a>
  <a href="LICENSE"><img alt="License: AGPL-3.0-only" src="https://img.shields.io/badge/license-AGPL--3.0--only-ffb84d?style=flat-square&labelColor=151229"></a>
  <a href="CHANGELOG.md"><img alt="Version 0.2.5 preview" src="https://img.shields.io/badge/version-0.2.5_preview-9aa8ff?style=flat-square&labelColor=151229"></a>
  <a href="#platforms"><img alt="Windows, macOS and Linux" src="https://img.shields.io/badge/platforms-Windows_·_macOS_·_Linux-9aa8ff?style=flat-square&labelColor=151229"></a>
  <a href="docs/translating.md"><img alt="Ten languages" src="https://img.shields.io/badge/languages-10-9aa8ff?style=flat-square&labelColor=151229"></a>
</p>

<p align="center">
  An open-source, low-latency remote desktop for Windows, macOS and Linux.<br>
  Its own encrypted protocol, a cursor drawn on your side, quality that adapts on every frame, and no port forwarding.
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/shot-main-light.jpg">
  <img src="docs/assets/readme/shot-main-dark.jpg" alt="The Sodium Remote app, listing four paired computers with a picture of each, and one more found on the network" width="100%">
</picture>

Sodium Remote is an open-source (AGPL-3.0) remote desktop for Windows 11, macOS 13 or later and Linux, and a self-hostable alternative to RustDesk, TeamViewer, AnyDesk, Parsec, Chrome Remote Desktop and Moonlight with Sunshine. Computers pair with a six-digit code, sessions are encrypted end to end (Noise IK with ChaCha20-Poly1305), and they connect directly on your network or by address, through hole punching, or through a relay on a server you run. It sends no telemetry.

> [!NOTE]
> **Version 0.2.5 is a preview.** Windows has been tested on one real PC and in virtual machines, and the generic Linux host in virtual machines only. See [Status and known limits](#status-and-known-limits).

## What it does

Each computer can control the others, and be controlled. Sodium Remote streams over its own encrypted protocol, draws the cursor on your side and re-tunes quality on every frame.

<table>
<tr>
<td width="50%" valign="top">

**Pair once.** Two computers pair with a six-digit code, or by typing the other one's address. From then on they find each other, and you never open a port on your router.

</td>
<td width="50%" valign="top">

**Built for latency.** Hardware video encoding and decoding where the platform provides it, and only what changed is sent. An idle desktop costs almost nothing, text stays sharp while it scrolls, and when an area stops moving, extra frames sharpen it until text is exact.

</td>
</tr>
<tr>
<td valign="top">

**The cursor is yours.** The pointer is drawn by your own computer and only its position crosses the network, so pointing never waits for video.

</td>
<td valign="top">

**Adapts on every frame.** Bitrate and error correction follow the measured network frame by frame. Quality gives way before smoothness does.

</td>
</tr>
<tr>
<td valign="top">

**Encrypted end to end.** Sessions use the Noise protocol with ChaCha20-Poly1305. A server that introduces your devices cannot read the stream.

</td>
<td valign="top">

**The things you expect.** Sound plays on your side, the clipboard is shared both ways (text and images), and when the other computer has several displays you choose which one to see.

</td>
</tr>
<tr>
<td valign="top">

**Your own server, or none.** On your network and by address, nothing else is needed. Away from home, a rendezvous and relay server you run yourself connects you, and it can't read what passes through.

</td>
<td valign="top">

**Ten languages.** English (US, UK, Australia), Chinese (Simplified and Traditional), Japanese, Korean, Spanish, French and German.

</td>
</tr>
</table>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/stats-light.jpg">
  <img src="docs/assets/readme/stats-dark.jpg" alt="39 ms ahead of RustDesk: 80 ms from click to screen against RustDesk's 119 ms; 73 ms from scroll to screen against 103 ms; 60 fps out of the box against 30 fps; full color 4:4:4 against 4:2:0." width="100%">
</picture>

One measurement, not a benchmark: a MacBook Air M3 controlling a SodiumOS desktop (NVIDIA) on one home network on November 24, 2026, against RustDesk 1.5.3 on its own server at 60 fps. Other computers and networks will give other numbers. [The full comparison](https://sodiumos.com/remote/) is on the website.

## Screenshots

<table>
<tr>
<td width="50%" valign="top">
  <img src="docs/assets/readme/shot-pairing-dark.jpg" alt="This computer: remote control switched on, and a six-digit pairing code that expires in five minutes" width="100%">
  <p align="center"><sub><b>Pair with a code.</b> Turn on remote control and the other computer types the six digits.</sub></p>
</td>
<td width="50%" valign="top">
  <img src="docs/assets/readme/shot-live-dark.jpg" alt="This computer while a MacBook Air controls it, with a Disconnect button" width="100%">
  <p align="center"><sub><b>Always in view.</b> The computer being controlled says who is in, and one click ends it.</sub></p>
</td>
</tr>
</table>

The same app controls other computers and lets this one be controlled. Each card on the list keeps the last picture of its computer, so you can tell them apart at a glance (turn off **Show previews** and none is saved).

## Platforms

Each computer can control the others and be controlled.

| Platform | Control another computer | Be controlled | Status |
|---|---|---|---|
| Windows 11 | Available | Available | Preview. Tested on one real PC (an RTX 5070 Ti) and in virtual machines |
| macOS 13 or later, Apple silicon or Intel | Available | Available | Preview. An unsigned disk image, or build from source |
| SodiumOS | Available | Available | Preview. Hosting needs an NVIDIA graphics card and SodiumOS's window manager (`sodiumwm`) |
| Android 10 or later | Available | Not available | Preview. A phone or tablet controls your computers |
| Other Linux desktops | Available (Wayland session) | Available on GNOME and KDE Plasma 6 (Wayland), through the desktop's screen-sharing portal | Preview. Tested in virtual machines only so far |

Details for each host are in [docs/hosts/](docs/hosts/).

## Download and install

Version 0.2.5 is a preview.

| Platform | How |
|---|---|
| Windows 11 | Download `SodiumRemote-0.2.5-win64.zip` from [Releases](https://github.com/sodium-os/sodium-remote/releases), unzip it and run `SodiumRemote.exe`. The build is **not signed yet**, so Windows SmartScreen warns on first run: choose More info, then Run anyway. Compare the file with the checksum on the release page first |
| macOS | Download `Sodium-Remote-0.2.5.dmg` from [Releases](https://github.com/sodium-os/sodium-remote/releases) and drag the app to Applications. The build is **not signed or notarized yet**, so macOS blocks it the first time: open it once, then choose Open Anyway in System Settings › Privacy & Security. Or [build it from source](docs/building/macos.md) |
| Arch Linux | Build the packages from the `PKGBUILD` in `packaging/arch/`: the app, the server, and the SodiumOS host |
| Other Linux | [Build it from source](docs/building/linux.md) |
| Android | Download `SodiumRemote-0.2.5-android.apk` from [Releases](https://github.com/sodium-os/sodium-remote/releases) and open it. Android asks you to allow installs from your browser or file manager the first time |

There is no automatic updater and nothing is sent anywhere to check for updates. Watch the [Releases](https://github.com/sodium-os/sodium-remote/releases) page (or this repository's release notifications) and update yourself. The full steps are in [docs/install.md](docs/install.md).

### Install with an AI agent

If you use a coding agent, you can paste this into it. It installs from this repository's releases or source only, and asks before anything that changes what your computer trusts.

```text
Install Sodium Remote, an open-source remote desktop, on this computer. Follow these steps and rules exactly.

1. Find out which operating system this is.
2. Windows 11:
   - Open https://github.com/sodium-os/sodium-remote/releases and use the newest release (it may be marked Pre-release).
     From that release only, download SodiumRemote-<version>-win64.zip and SHA256SUMS.
   - Run Get-FileHash -Algorithm SHA256 on the zip and compare it with the zip's line in SHA256SUMS.
     If they differ, stop and tell me.
   - Unzip it into %LOCALAPPDATA%\Programs (the zip holds a SodiumRemote folder) and run SodiumRemote.exe.
     The build is not code-signed, so SmartScreen warns: tell me to choose More info, then Run anyway.
3. macOS 13 or later: clone https://github.com/sodium-os/sodium-remote and follow docs/building/macos.md in it.
4. Arch Linux: clone https://github.com/sodium-os/sodium-remote and build the package from packaging/arch/,
   as docs/install.md says under "Arch Linux".
5. Other Linux (a Wayland session): clone https://github.com/sodium-os/sodium-remote and follow docs/building/linux.md.

Rules:
- Never download Sodium Remote, or anything that says it is Sodium Remote, from any other site, mirror or package registry.
- Ask me before installing system packages or running anything with sudo or as administrator.
- Don't open or forward ports on my router, and don't change firewall rules yourself.
- On Windows, never turn on "Match the display to the connecting computer" yourself. If I ask for it, first explain
  that it installs Sodium Remote's display driver and adds its self-signed certificate to this computer's
  Trusted Root Certification Authorities and Trusted Publishers stores (after an administrator prompt),
  and wait for my yes.

When it is installed, tell me in two lines how to pair: on the computer to be controlled, open the app, turn on
Allow remote control and choose Pair a device; on the other computer, choose Add a computer, pick it (or type its
address) and type the six-digit code, which works once, for five minutes.
```

## Quick start

1. Install Sodium Remote on both computers.
2. On the computer you want to control, open the app, turn on **Allow remote control**, and choose **Pair a device**. It shows a six-digit code. The code works once, for five minutes, and three wrong tries withdraw it.
3. On the other computer, choose **Add a computer**, pick the one that appears under your network (or type its address, for example `192.0.2.10:47311`) and type the code.
4. Double-click the computer to connect.

From then on the two stay paired. The [user guide](docs/user-guide.md) covers displays, keyboard modes, the clipboard and full screen.

## How it connects

Sodium Remote picks the path that works, in this order of preference:

- **On your local network**, computers appear in the app and connect directly. This takes under half a second.
- **Direct by address.** Type the other computer's address and, if it isn't the default, its port.
- **Hole punching.** Through home routers, directly, with no port forwarding.
- **A relay**, when no direct path exists: an encrypted TURN relay on a server you run.

The Windows and Mac downloads include **Sodium SmartRoute**, our hosted solution: sign in, and your computers reach each other from anywhere with no server of your own. Or use your own server, or connect on your network or by address.

The details, including ports and firewalls, are in [docs/networking.md](docs/networking.md).

## Your own server

Away from your own network, computers find each other through a rendezvous server and fall back to a relay. The server and its deploy scripts are open source and live in `relay/`. It is one binary, `sodium-remote-server`, plus coturn for relaying, and `relay/deploy/deploy.sh` sets both up on a Debian-family server you own, over SSH. It supports enrolment tokens, several relay regions, a TLS certificate from Let's Encrypt or a private CA, and quotas in the coturn template.

Whoever runs a server can hand you a `sodium-remote://` link: open it, or paste it in Settings › Server, and the app asks before it saves anything. With no server configured, Sodium Remote still works on your network and by address, and Settings › Server says so. Nothing is compiled in, and nothing dials a server unless you configure one. See [docs/self-hosting.md](docs/self-hosting.md).

## Security in brief

- Two computers pair with a six-digit code through a SPAKE2 key exchange. The code never leaves your devices, not even hashed, so a server cannot learn it.
- Each device has an Ed25519 key. Sessions use Noise IK with ChaCha20-Poly1305, and a paired host accepts only keys it has pinned.
- The rendezvous server is untrusted by design: it sees which devices talk to each other, and when, and never the content.
- One device controls a computer at a time. A SodiumOS host can hide its own screen while a session runs, and lock the desktop when that session ends.
- No telemetry, and no automatic updates.
- On Windows, matching the display to the connecting computer (off by default) adds Sodium Remote's self-signed driver certificate to the trusted stores while it is on, so it is trusted for code signing on that computer ([details](docs/hosts/windows.md#matching-the-display-to-the-connecting-computer)).

The threat model and the details are in [docs/security.md](docs/security.md). To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Build from source

- [Linux](docs/building/linux.md)
- [Windows](docs/building/windows.md)
- [macOS](docs/building/macos.md)

The Rust workspace is at the repository root, the Qt app for Linux and Windows is in `app/`, the Mac app is in `client-mac/`, and packaging is in `packaging/`.

## Documentation

The full index is [docs/README.md](docs/README.md). The most useful pages:

- [Install](docs/install.md) and the [user guide](docs/user-guide.md)
- [Networking](docs/networking.md) and [self-hosting](docs/self-hosting.md)
- [Configuration](docs/configuration.md)
- [Security](docs/security.md)
- [Troubleshooting and FAQ](docs/troubleshooting.md)
- [Compared with other remote desktops](docs/comparison.md)
- [Architecture](docs/architecture.md), and the protocol and internals in [docs/reference/](docs/reference/)
- [Translating](docs/translating.md)

## Status and known limits

Version 0.2.5 is a preview.

- Windows has been tested on one real PC (an RTX 5070 Ti, controlled from a MacBook Air) and in virtual machines.
- Hosting from SodiumOS needs an NVIDIA graphics card.
- Hosting from other Linux desktops works on GNOME and KDE Plasma 6 under Wayland, and has been tested in virtual machines only. Hyprland, Sway, X11 sessions and the sign-in screen are not supported yet.
- The Windows build is not signed, and there is no signed macOS build yet.
- On a Windows host, **Match the display to the connecting computer** is off by default. Turning it on installs Sodium Remote's own display driver and adds its self-signed signing certificate to the computer's Trusted Root Certification Authorities and Trusted Publishers stores, after an administrator prompt. Turning it off removes both. See [hosting on Windows](docs/hosts/windows.md#matching-the-display-to-the-connecting-computer).
- No automatic updates.
- The interface is available in ten languages; translations are reviewed over time, so wording can still change.

Each release lists its changes in the [changelog](CHANGELOG.md). From protocol version 6 on, every release also speaks the previous version, so computers on adjacent releases keep working together; see [docs/compatibility.md](docs/compatibility.md).

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first. Every contributor signs the [Contributor License Agreement](CLA.md) once, which is what makes the commercial license possible; a bot asks for your signature on your first pull request. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

### Working on this repository with a coding agent

If you use a coding agent on this code, point it at [AGENTS.md](AGENTS.md) first. It has the layout, the build and test commands, the checks CI runs, the conventions and the security-sensitive areas, taken from the files above.

## License

Sodium Remote is licensed under the [GNU Affero General Public License v3.0 only](LICENSE) (`AGPL-3.0-only`), which allows commercial use. If you can't meet the AGPL's conditions, a commercial license is available: write to **enterprise@sodiumos.com**. [LICENSING.md](LICENSING.md) explains both, including how the licenses treat codecs and patents. The documentation is licensed under CC-BY-SA-4.0.

## Trademarks

"Sodium Remote", "SodiumOS" and "Sodium UI", and the app icon, are trademarks. The licenses don't grant any right to them. See [TRADEMARKS.md](TRADEMARKS.md) for what you may do, and what a fork must change.
