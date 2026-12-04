# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/) from 1.0.

## [Unreleased]

Nothing yet.

## [0.2.6] - 2026-12-05

### Security

- **Relays from the rendezvous server are checked.** The app takes a bounded relay list from the server and no longer contacts a relay at a private or local network address unless the server itself is on one, as a server you run on your own network is. A tampered server could otherwise have used your computers to reach other devices on their networks.
- **A pairing window closes on time.** An open pairing code now expires even while a device on the local network keeps a pairing connection open.
- **Windows: the display helper writes only its own log.** The helper that **Match the display to the connecting computer** starts with administrator rights no longer writes to a file its caller names.
- **The rendezvous server keeps paired lists and tokens safe.** It limits how often a computer may update its paired list, confirms an update only once it is saved, and an enrolment token revoked while a computer was using it stays revoked.
- **Local network discovery is bounded.** The list of computers found on the local network holds a limited number of entries, so a device flooding the network can't grow it without end.

### Changed

- **Android: the stream's ⋯ button moves.** Drag it anywhere over the picture and it stays there, the next time too. Drop it against an edge and it tucks away, leaving a small tab; tap or drag the tab to bring it back.

### Fixed

- **Android: switches in Settings leave their text the whole row.** Game mode's description had only part of the row beside its switch and wrapped to seven narrow lines.

## [0.2.5] - 2026-12-03

The Mac disk image is still **not signed or notarized**: macOS blocks it on first open. Open it once, then choose **Open Anyway** in System Settings › Privacy & Security.

### Added

- **Sodium Remote for Android.** Control your computers from an Android phone or tablet (Android 10 or later): `SodiumRemote-0.2.5-android.apk` on the release. It runs without Google services.
- **Game controllers.** A controller plugged into the client (Xbox, PlayStation, Switch and other pads) shows up on the other computer as an Xbox 360 controller while the stream window has focus, and a game's rumble comes back to it. Up to four at once. A Windows computer needs the ViGEmBus driver; a Linux or SodiumOS computer needs write access to `/dev/uinput` (a udev rule); a Mac can't take controllers yet. The Windows client reads XInput controllers, the Linux client evdev gamepads and the Mac client GameController pads.
- **Game mode, kept for each computer.** Turn it on from the keyboard menu in the stream bar (View › Game Mode on a Mac, the stream menu on Android, iPhone and iPad) and the other computer sends only fresh frames: no sharpening pass when the picture stops moving, so the link is never busy with a still frame when the game moves again. **Game mode** in Settings turns it on for every computer that has no choice of its own. The Linux and Windows clients take `--game-mode`. Windows, macOS, Linux and SodiumOS computers follow it.
- **The mouse locks for games.** When a Windows or Mac computer's cursor stays hidden while the mouse moves (a game, a 3D view), the stream locks the mouse and sends relative movement, and lets go when the cursor comes back. **Game mouse** in the Keyboard menu, or Ctrl+Alt+Shift+M (⌃⌥⌘G on a Mac), locks it by hand; the other computer's cursor is then drawn into the picture (Windows and Linux apps), and your pointer goes back to where it was when the lock ends.
- **Choose the app's language.** Settings › Language switches Sodium Remote to any of its ten languages, or back to the system's, and the first launch asks which language to use, with the system's preselected. Until now the app always followed the system language. The Windows and Linux app switches at once; the Mac app reopens in the new language.
- **The Mac app runs on Intel Macs.** It is one universal app for Apple silicon and Intel, so Macs that can't update past macOS 13 (2017 models) can use it. Where an Intel Mac's hardware has no HEVC 4:4:4 decoder, the app picks HEVC 4:2:0 or H.264 as it already does.
- **The app says when the other computer can't take a controller or game mode.** The other computer now tells the app what it can do. Use a controller, or turn game mode on, with a computer that can't, and a notice says so once: "update Sodium Remote there" for a computer on 0.2.4 or earlier, which ignores both, or that it can't take them (a Mac with controllers, a Windows computer without ViGEmBus). The iPhone, iPad and Android apps say it for the on-screen controller.

### Changed

- **The Mac app runs on macOS 13 Ventura.** It needed macOS 14 before. On 13 frames are timed with a `CVDisplayLink` (14 and later keep the screen's display link, so nothing changes there), and the `link` present mode falls back to `paced`.
- **NVIDIA GPUs on a Windows host follow the link frame by frame.** The bundled FFmpeg carries a small patch so NVENC changes its rate without a keyframe, and the host now gives it a new rate on any frame instead of opening a new encoder (and sending a keyframe) after a lasting change. When the link narrows, frames shrink at once instead of queueing for up to 2 s, and there is no keyframe burst. The patch is in `packaging/windows/patches/` and with the FFmpeg source on remote.sodiumos.com.

### Fixed

- **29 more of the Windows and Linux app's words are translated.** Buttons and messages such as Connect by address, Cancel, Paired, the resolution settings and some connection errors were missing from the translations, so they showed in English whatever the language.

### Security

- **The Noise handshake uses snow 0.10.3**, which fixes RUSTSEC-2026-0626: a failed handshake message no longer leaves the cipher state changed, so tampered packets can't break a handshake in progress.

## [0.2.4] - 2026-12-01

The Mac app is on the release for the first time, as a disk image that is **not signed or notarized**: macOS blocks it on first open. Open it once, then choose **Open Anyway** in System Settings › Privacy & Security.

### Added

- **A Simplified Chinese README**, with a language switch at the top of both READMEs.
- **AGENTS.md**, with the layout, builds, checks and conventions for anyone working on the code with a coding agent, and a prompt in the README for installing Sodium Remote with one.
- **llms.txt**, a summary and an index of the docs, and **a comparison with other remote desktops** (`docs/comparison.md`).

### Changed

- **Lower latency on a LAN and in the Windows client.** The Windows client presents without waiting for a vsync slot (DWM still composes, so nothing tears), and a connection through the LAN sends each video frame at once instead of spreading it over half a frame interval. On two Windows VMs this took about 14 ms off the glass-to-glass time. Other routes are paced as before.

### Security

- **A self-hosted server holds little memory per connection.** A request's head is capped at 16 KB and a connection serves one request, so a few addresses can no longer run the server out of memory.
- **WebSocket connections count against the server's connection limits**, and a peer that stops reading is closed after 10 s.
- **Pairing windows on a server can't be squatted.** An attempt counts from the client's first message and times out, and a full client table makes room by forgetting the longest idle unpaired client.
- **The relay's egress guard refuses the server's own addresses** except the relay ports.
- **A peer can't freeze or exhaust the other side with video packets.** Frame IDs far ahead start over, frame sizes and shard counts are checked before anything is allocated, and a host takes no video, sound or cursor from a client.
- **A Windows host checks a clipboard picture's size before decoding it.**
- **Matching the display trusts only the driver certificate that was checked**, and the elevated helper no longer follows a link when it writes its log.
- **A client's button codes are mouse buttons only** on Linux and SodiumOS hosts, and pointer input with a NaN or an infinity is dropped.
- **The clipboard goes only to a client the computer is serving.**
- **Release builds start cold, the Mac signing key is imported after the build and can't be exported, and checkouts don't keep the job's token.** `sign.sh` checks which CI run it signs.

### Fixed

- **A relayed connection keeps working after a TURN permission lapses.** It was asked for only once, so a minute's outage around a refresh dropped the relayed route for the rest of the session.
- **A datagram flood can't starve a session**, and a message from the rendezvous server is limited to 256 KiB.
- **Mac: pairing goes to the computer you chose**, even if the list refreshed while you typed the code, and releasing the client from an event no longer stops the app. A host's frame send time can no longer crash the decoder.
- **A key or pairing list that can't be read stops the start** instead of being replaced with a new identity or an empty list.
- **One future-dated offer no longer locks a client out of a host until it restarts.**
- **LAN connections no longer ask the rendezvous server for a relay.**
- **The app keeps its own handling of SIGTERM and SIGINT after a session**, writes no per-frame CSV, and keeps its stats in bounded memory.
- **Windows client: cursors are freed** when the scale changes and when the window closes, and cursor shapes from the host stop at 64 MiB.
- **Names from other computers are shown as plain text** in the app.
- **SodiumOS host:** a call to the IME add-on gives up after a second, and Welcome carries the computer's name when none is set.
- **A host runs one wait for a client's resizes**, not a task for each.
- **A reconnect no longer rewrites a server's whole state file.**
- **The pills on a computer's picture in the light theme.** Online, Asleep and the system's name were dark text on a dark pill; on the light theme the pill is light again.
- **"On this network" under your computers.** With computers paired, the list of computers nearby sits at the left under them instead of centred on its own.
- **The Windows client on a PC without a GPU uses far less CPU.** With the software renderer (WARP) every frame's colour conversion and clear ran on the CPU's worker threads, over 1.5 cores at 1080p. The picture is now converted with SIMD and copied straight into the window, and only the bars around it are cleared.
- **Fewer lost frames on weak Wi-Fi.** At the edge of a router's range a stream sent 150 Mbit/s of a 3K picture and the Mac lost 7–9% of its frames, each loss costing about ten frames; at 30–100 Mbit/s the same link lost none. The stream's rate now stops at 1.5 × the 0.2 bit per pixel per frame the picture asks for (87 Mbit/s at 2940 × 1652 at 60 fps, not 300), backs off when loss stays above 1.5% over 2 seconds (not only above 10% in half a second), and the keyframe after a lost frame comes after the round trip plus 4 frames (75 ms on Wi-Fi) instead of 250 ms. A keyframe that was itself lost is sent again: it used to be taken for a loss it had already answered, and the picture froze for seconds (up to 12 s) until the encoder next restarted. The client's retransmission threshold needs a client update and is unchanged.

## [0.2.3] - 2026-11-29

The Windows client: the stream bar on every connection, and a fixed resolution to choose. Settings on the Mac fits small windows.

### Added

- **A fixed resolution of your choice.** Settings › Display has the two choices the design has: "Match the window", with its size now in pixels, and "A fixed size" with a list from 1280 × 720 to 3840 × 2160. The stream stays that size and the picture is scaled to the window.

### Fixed

- **The stream window's bar on Windows from the second connection on.** Closing the stream window gave its bar and menus a new window that the next connection didn't attach, so the bar was a black strip over the picture with no controls, and menus and notices didn't show.
- **Settings on the Mac stays inside its window.** It was always 720 × 560, so in a smaller window it reached past the window's edges; it now shrinks with the window and its section scrolls.

## [0.2.2] - 2026-11-29

Windows hosts on real hardware: NVENC that opens, a matched display that resizes in place at the client's scale, the picture encoded straight from the GPU, and about half the latency (tested on an RTX 5070 Ti PC with a MacBook Air client over Wi-Fi: capture to on screen 74 ms at 31 fps in 0.2.1, 32 ms at 60 fps now, in full screen). And the Windows app as designed.

### Fixed

- **NVENC opens on NVIDIA drivers with NVENC API 13.0.** The Windows build used 13.1 headers, and FFmpeg refuses NVENC on an older driver ("Function not implemented"), so such PCs (driver 591.74 among them) encoded with Quick Sync on the integrated GPU or in software. The headers are 13.0 now; a host whose NVENC won't open says which API version the driver has.
- **The matched display renders on the discrete GPU**, not whichever adapter Windows picks (often the integrated one, so every frame crossed between GPUs).
- **The matched display resizes in place.** Every resize used to add a new monitor, and each mode change woke the physical screen for a moment, moving windows across and back; maximized windows now follow the new size and the physical screen stays off.
- **Windows' scaling follows the client** on the matched display: 200% on a Retina Mac (it was 100%, so everything looked half-size), one step larger or smaller with "UI size", on connect and on every resize.
- **"New code" keeps a pairing window open.** It (and "Pair a device" while a window was open) showed "No pairing code is open" and deleted the code file while a window was open.
- **No more stall every few seconds while the picture moves.** A Windows host re-opened its encoder for every rise in the network budget, a 50–90 ms stall and a keyframe each time; it now does so only when the encoder is short of rate.
- **The window moves while Settings or a dialog is open.** They took the title bar's clicks too, so the window couldn't be dragged, maximised or closed until they were.
- **The minimize, maximize and close buttons sit at the window's right edge.** Space was left after them, more the wider the window.
- **The connecting card shows its steps' marks on Windows.** The icon it used isn't shipped there, so waiting and current steps had no mark.
- **Mac: the expanded stats no longer slow the picture down.** With the panel over the picture every frame was shown two refreshes late and some were dropped; the panel now opens in its own window beside the stream (over it only when there is no room, then refreshing once a second).

### Changed

- **The Windows app follows the design.** Settings lists its sections down the side, in one size for every section (680 × 560, smaller only when the window is), with Done at the top. The window has Windows' own 40 px title bar. The computers list, the centred "No computers yet", Add a computer and pairing, the stream window's bar and its connecting, failure, secure-screen and full-screen views, This computer, the tray menu and the being-controlled notice match the design boards. Text is drawn by Windows (DirectWrite): Qt's own text drew it lighter and greyer than designed.
- **Windows: the picture stays on the GPU.** The desktop image is converted to the encoder's format by the GPU's video processor (in BT.709, as the stream says) and handed to NVENC as a GPU texture: no copy to system memory and no conversion on the CPU (about 10 ms less per frame). Other encoders, and any frame that can't take this path, use system memory as before; `SODIUM_REMOTE_GPU_INPUT=0` turns it off.
- **Windows: lower latency.** The matched display refreshes at twice the client's rate (120 Hz for a 60 Hz client) while the stream keeps the client's rate, so each frame is fresher; a captured frame is encoded at once instead of waiting for the next frame interval (about 8 ms); conversions that stay on the CPU run on several threads.


## [0.2.1] - 2026-11-27

The first binaries since 0.1.0: everything in 0.2.0 below (matched display on Windows hosts, Windows sessions that resize and go full screen, sharp Intel Quick Sync), plus fixes that let a Windows host register and pair through a server on the first try.

### Fixed

- **A host registers on the first try on a freshly installed Windows.** The server's certificate chain was checked against the roots in Windows' store at start, and a new Windows has not installed Let's Encrypt's ISRG Root X1 yet, so the first start failed with `UnknownIssuer` until the app was restarted. On Windows and macOS the operating system now verifies the chain, fetching a missing root itself; this covers the server, TURN over TLS and the server check in Settings › Server. A pinned CA works as before.
- **A one-use enrolment token registers the host.** The app's own client connection read the same `server.toml` and spent the token before the host's connection arrived, which was then refused as expired. Only the host's connection sends the token now, and the server redeems a token only for a host (a client that presents one is treated as without).
- **A refused token no longer locks the address out.** A host with a wrong, expired or missing token retried in a loop and used up the server's five new devices an hour, so a good token entered later got `rate_limited` for up to an hour. The host now stops after `token_invalid`, `token_expired` and `host_not_allowed` until Settings › Server names a new server or token (or hosting is turned off and on), and waits at least five minutes after `rate_limited`, which Settings › Server shows in words.
- **Pairing through the server works when the host and the client share an address.** The app looked for pairing windows every 5 s even on a computer used only as a host, which used up the server's 10 lookups a minute per address, so the other computer's pairing screen saw "No computer has a pairing window open" and the host never saw an attempt. The background refresh now asks the server every 30 s (the local network every time), the server allows 30 lookups a minute per address, and a lookup the person asked for that is still refused says "The server is busy. Try again in a minute." instead of finding nothing.

## [0.2.0] - 2026-11-27

Tagged, but never released as binaries; 0.2.1 ships it with the fixes above.

Windows hosts can match their display to the client's window, Windows sessions resize and go full screen like SodiumOS ones, and Intel Quick Sync encodes sharply. Windows and the generic Linux host have so far been tested in virtual machines.

### Added

- **Windows host: "Match the display to the connecting computer"** (This computer, off by default). While someone is connected, Windows uses a virtual display the size of their window as the only display, so the picture is 1:1 at any window size; this computer's screens are off meanwhile and its keyboard and mouse keep working. The virtual display follows the window 400 ms after a resize, falls back to the real screens and scaling when it can't start, and goes away with the host if the app stops. Turning it on installs Sodium Remote Display (SudoVDA with Sodium Remote's own IDs and an in-place resize, built and signed by Sodium Remote) with one administrator prompt, beside any other program's SudoVDA; turning it off removes it. One Sodium Remote host runs on a Windows computer at a time. A video encoder that won't open after a resize is tried once more, then software H.264 takes over for the session instead of ending it.
- **Arch package `sodium-remote-sodiumos`**: the SodiumOS host, `remoted`, in `/usr/bin`, with its systemd user unit (`sodiumos-remoted.service`), the D-Bus activation file for `org.sodiumos.Remote` and the fcitx5 input-method add-on. Installing enables nothing; Settings › Remote starts it when it opens.
- **Windows client: zero copy.** The D3D11VA decoder now decodes on the presenter's own Direct3D 11 device, and each picture is drawn straight from the decoder's texture instead of being copied to system memory and uploaded again. Where the GPU or driver can't do that, pictures are copied as before. `--no-zero-copy` turns it off for comparing.
- **Windows client: picks the GPU that decodes.** It decodes (and, with zero copy, presents) on the first GPU that has a hardware video decoder, the display's GPU when it has one, instead of always the display's GPU, which left PCs whose display adapter has no video decoder on software decoding.
- **Windows client: present path timing** on stderr every 5 s and on the HUD (to the GPU, ready → drawn, drawn → shown, last packet → shown).
- **Windows client: `--no-vsync`** presents without waiting for the vsync where DXGI allows tearing (full screen). Off by default.

### Changed

- **Windows, Mac and Linux-desktop hosts follow the client's window.** When the client resizes its window or goes full screen, the host re-encodes the stream at the largest size with the display's aspect that fits the window (never above the display's own size), about 150 ms after the resizing stops. The client shows it 1:1 instead of scaling the host's full-size picture. Shrunk text stays clean (area scaling).
- **Windows app:** built with Qt 6.12.1 (was 6.12.0), the version Arch now ships for the host tools the cross build needs.
- The `sodiumos-remoted` unit runs `/usr/bin/remoted` instead of a SodiumOS checkout's build, and `host/install.links` is gone (SodiumOS no longer carries Sodium Remote in its tree).
- **LAN signalling** now starts with `SignalHelloV2`, and the host answers with a fresh nonce that goes into the seal context of that connection. Hosts refuse the 0.1.0 `SignalHello`, so connecting over the LAN needs both computers on this version.
- **Server.** `--enrol open` is refused unless `--listen` is a loopback or private address, or `--open-enrol-on-public-address` is given.

### Fixed

- **Windows host, Intel Quick Sync.** The default codec (HEVC, `hevc_qsv`) no longer ends the session within seconds with "Invalid FrameType:0", and `h264_qsv`'s picture is no longer smeared and soft (vertical streaks through static text): the encoder's one-frame VBV, which FFmpeg also uses as Quick Sync's output buffer, left no room for a keyframe. Quick Sync now gets half a second, and static text is as sharp as with Media Foundation. Any HEVC encode error now switches the session to H.264 instead of ending it.
- **Apps.** "Try again" and "Take over" on a failed or ended session no longer leave the new session running with no window: the session window stays open while the old session is cleared.
- **Hosts.** Switching a host off and straight back on no longer fails with "address already in use": switching off now waits until the LAN port is released.
- **Windows app.** The session window opens fitted to and centred on its screen at any display scale, instead of wider than a 150–200% laptop screen and partly off it. Its edges resize it, it maximises and snaps, it follows a move to a monitor with another scale, and full screen goes in and out with the previous size restored.
- **Mac client.** Full screen no longer tears while content scrolls. Frames are shown with vsync on, drawn 5 ms before the vsync (`RemotePaceMs`); the old presenter is still there as `RemotePresentMode` `tearing`.
- **Linux host (NVIDIA).** Scrolling text no longer shimmers on a fast link. While content keeps moving, the encoder's quality can drop by only a small step from one frame to the next.

### Security

- The server reuses a device's TURN username for half the credential lifetime, so coturn's per-user quota limits each device.
- The server limits open connections per address (256, IPv6 per /64) and in total (3584) from the moment it accepts them.
- A forged handshake response no longer ends the client's handshake attempt.
- A client takes a host's name from its `Welcome` on every connection, so a name changed during pairing doesn't stick.
- `server-setup.sh` writes its apt log with `mktemp`.

## [0.1.0] - Preview

The first public preview. Windows and the generic Linux host have so far been tested in virtual machines.

### Added

- Remote desktop sessions between your own computers: video, audio, keyboard, mouse and clipboard (text, HTML and images, both ways).
- **Platforms.** Windows 11, macOS 14 or later, SodiumOS and other Linux desktops. Each computer can control the others and be controlled.
- **Clients.** A Qt app built on Sodium UI for Linux and Windows, and a native app for macOS.
- **Hosts.**
  - Windows and macOS: the app hosts the computer from its **This computer** page (Windows) or its host pane (Mac).
  - SodiumOS: its own host, which needs an NVIDIA graphics card and the SodiumOS window manager.
  - Other Linux desktops: GNOME and KDE Plasma 6 on Wayland, through the desktop portals (screen sharing, remote input and clipboard) and PipeWire. The desktop asks for permission, and the app's **This computer** page shows the state and has **Forget permission…**. Hyprland, Sway, X11 sessions and the sign-in screen are not supported in 0.1.
- **Server.** A rendezvous and relay server you run yourself (`sodium-remote-server`, with deploy scripts and coturn), for connections across the internet. It supports enrollment tokens, several relay regions and quotas. The apps have no server built in: add one in **Settings › Server**, with a `sodium-remote://` link, a file or by hand.
- Each computer's card shows what it runs (SodiumOS, Windows, macOS or Linux). Linux computers send their distribution ID as `os_flavor`.
- Hardware video encoding and decoding where the platform provides it.
- Pairing with a six-digit code, end-to-end encrypted connections, and direct connection on your network or by address.
- The device key is encrypted with DPAPI on Windows and kept in the Keychain on a Mac.
- On Windows, the software H.264 encoder (Cisco's OpenH264) is downloaded on first need, checked against a pinned SHA-256, and refused if the download is larger than 8 MiB.
- The interface in ten languages: English (US, UK, Australia), Chinese (Simplified and Traditional), Japanese, Korean, Spanish, French and German.
- Licensed under AGPL-3.0-only, with a commercial license available (see LICENSING.md).

### Not included

- No hosted relay service yet; one is planned at remote.sodiumos.com.
- No signed Windows build and no signed macOS build; the Mac app is built from source.
- No automatic updates and no telemetry.
