# Sodium Remote compared with other remote desktops

What Sodium Remote is and isn't, and when another program may suit you better. Facts about Sodium Remote come from this repository. Facts about other programs come from their own websites and repositories, as they read on November 30, 2026; each is linked, and they can change. Anything we couldn't check there is left out.

## What Sodium Remote is

- **Your own computers, controlling each other.** Windows 11, macOS 13 or later, SodiumOS, and GNOME or KDE Plasma 6 on Wayland. One app controls other computers and lets this one be controlled ([platforms](../README.md#platforms)).
- **Its own protocol.** Hardware-encoded video over UDP with error correction, a cursor drawn by the computer you sit at, and bitrate and error correction that follow the network frame by frame. HEVC 4:4:4 where the client decodes it in hardware ([architecture](architecture.md), [design decisions](design-decisions.md)).
- **Encrypted end to end.** Pairing with a six-digit code through SPAKE2, so a server never learns the code; sessions with Noise IK and ChaCha20-Poly1305; a host accepts only keys it pinned at pairing ([security](security.md)).
- **No server needed on your network or by address.** Away from it, a rendezvous and relay server that you run yourself connects your computers, and it can't read the stream ([networking](networking.md), [self-hosting](self-hosting.md)).
- **Open source.** AGPL-3.0-only, with a commercial license for those who can't meet its conditions ([LICENSING.md](../LICENSING.md)).
- **Nothing sent home.** No telemetry and no update check ([security](security.md#no-telemetry-no-updater)).

## What it isn't, yet

Version 0.2.5 is a preview ([status and known limits](../README.md#status-and-known-limits)).

- **Hosted service.** Sodium SmartRoute, our hosted solution, is in the Windows and Mac downloads. Builds from this source reach computers away from your network through a server of your own.
- **No phone or tablet apps.** The clients are for Windows, macOS and Linux.
- **No file transfer.** The clipboard carries text, HTML and images both ways; files can't be sent or dropped onto the stream.
- **One controller at a time.** A second paired device that connects takes the session over ([user guide](user-guide.md)).
- **Signed in, not at the sign-in screen.** The Windows, Mac and Linux hosts run in a signed-in session. Lock screens, sign-in screens and UAC prompts can't be shown or controlled on Windows and macOS. A SodiumOS host can be unlocked inside the session.
- **No signed builds.** The Windows zip is not code-signed, there is no Mac binary (you [build it](building/macos.md)), and on Linux you build the Arch package or from source ([install](install.md)).
- **Testing.** Windows has been tested on one real PC and in virtual machines, other Linux desktops in virtual machines only.
- **No independent security audit** yet.

## When to choose something else

- **You need to reach your computers over the internet today, without running a server.** Sodium Remote can't do that until its hosted service exists. RustDesk's README says you can use its rendezvous and relay server, or run your own ([RustDesk on GitHub](https://github.com/rustdesk/rustdesk)).
- **You want to control a computer from a phone or tablet.** Chrome Remote Desktop has a mobile app ([Google's help](https://support.google.com/chrome/answer/1649523?hl=en)). AnyDesk lists Android and iOS ([AnyDesk](https://anydesk.com/en/all-platforms)). Parsec lists Android among its clients ([Parsec's feature matrix](https://support.parsec.app/hc/en-us/articles/4407194154253-Feature-Matrix)).
- **You need to send files**, or several people in one session. Sodium Remote does neither.
- **You need signed installers.** Sodium Remote's Windows build is unsigned, and there is no Mac binary yet.
- **You stream games.** Sunshine is "a self-hosted game stream host for Moonlight" ([Sunshine on GitHub](https://github.com/LizardByte/Sunshine)), and Moonlight is "an open source implementation of NVIDIA's GameStream protocol" with clients for many devices ([moonlight-stream.org](https://moonlight-stream.org/)).

## Other programs, from their own pages

| Program | What its own site or repository says |
|---|---|
| RustDesk | "An open-source remote desktop application designed for self-hosting, as an alternative to TeamViewer", under the AGPL-3.0 ([GitHub](https://github.com/rustdesk/rustdesk)). Its Pro server is a paid license, while "the open source version will continue to be open source" ([RustDesk Server Pro FAQ](https://rustdesk.com/docs/en/self-host/rustdesk-server-pro/faq)) |
| Sunshine | A self-hosted game stream host for Moonlight, under the GPL-3.0; its requirements list Windows, macOS and Linux ([GitHub](https://github.com/LizardByte/Sunshine)) |
| Moonlight | An open-source GameStream client, under the GPLv3, for computers, phones, tablets, TVs and consoles; Sunshine is its recommended host ([moonlight-stream.org](https://moonlight-stream.org/)) |
| Parsec | Hosts on Windows and macOS; joins from Windows, macOS, Ubuntu, Android and the web ([feature matrix](https://support.parsec.app/hc/en-us/articles/4407194154253-Feature-Matrix)) |
| Chrome Remote Desktop | Remote access to Mac, Windows and Linux computers, from a computer or the mobile app ([Google's help](https://support.google.com/chrome/answer/1649523?hl=en)) |
| TeamViewer | Free for personal use, with commercial plans for business ([TeamViewer](https://www.teamviewer.com/en-us/info/free-for-personal-use)) |
| AnyDesk | Windows, macOS, Linux, Android, iOS, Raspberry Pi and Apple TV ([AnyDesk](https://anydesk.com/en/all-platforms)) |

## Latency

The README's comparison with RustDesk is one measurement, on one setup and one day; the [full comparison](https://sodiumos.com/remote/) is on the website. Your computers and network will give their own numbers.
