<!--
  Simplified Chinese README. It follows README.md: whenever README.md changes, update this file with it.
  简体中文版 README，内容与 README.md 一一对应。修改 README.md 时，请同步修改本文件。
-->
<p align="center"><a href="README.md">English</a> | 简体中文</p>

<a href="https://sodiumos.com/remote/">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/banner-light.jpg">
    <img src="docs/assets/readme/banner-dark.jpg" alt="Sodium Remote：用起来就像坐在那台电脑前的远程桌面" width="100%">
  </picture>
</a>

<p align="center">
  <a href="#下载与安装"><b>下载</b></a> •
  <a href="#快速上手"><b>快速上手</b></a> •
  <a href="#自建服务器"><b>自建服务器</b></a> •
  <a href="docs/README.md"><b>文档</b></a> •
  <a href="#从源码构建"><b>构建</b></a> •
  <a href="#截图"><b>截图</b></a> •
  <a href="https://sodiumos.com/remote/"><b>官网</b></a>
</p>

<p align="center">
  <a href="https://github.com/sodium-os/sodium-remote/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/sodium-os/sodium-remote/ci.yml?branch=main&style=flat-square&label=CI&labelColor=151229"></a>
  <a href="LICENSE"><img alt="许可证：AGPL-3.0-only" src="https://img.shields.io/badge/license-AGPL--3.0--only-ffb84d?style=flat-square&labelColor=151229"></a>
  <a href="CHANGELOG.md"><img alt="版本 0.2.5 预览版" src="https://img.shields.io/badge/version-0.2.5_preview-9aa8ff?style=flat-square&labelColor=151229"></a>
  <a href="#支持的平台"><img alt="Windows、macOS 和 Linux" src="https://img.shields.io/badge/platforms-Windows_·_macOS_·_Linux-9aa8ff?style=flat-square&labelColor=151229"></a>
  <a href="docs/translating.md"><img alt="十种界面语言" src="https://img.shields.io/badge/languages-10-9aa8ff?style=flat-square&labelColor=151229"></a>
</p>

<p align="center">
  开源、低延迟的远程桌面，支持 Windows、macOS 和 Linux。<br>
  自研加密协议，指针在本地绘制，画质逐帧自适应，无需端口转发。
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/shot-main-light.jpg">
  <img src="docs/assets/readme/shot-main-dark.jpg" alt="Sodium Remote 主界面：列出四台已配对的电脑及各自的画面预览，另有一台在局域网中被发现" width="100%">
</picture>

Sodium Remote 是一款开源（AGPL-3.0）远程桌面软件，支持 Windows 11、macOS 13 及以上版本和 Linux，可以完全自建服务器，可作为 RustDesk、TeamViewer、AnyDesk、Parsec、Chrome 远程桌面以及 Moonlight + Sunshine 的替代方案。两台电脑用六位配对码配对，会话端到端加密（Noise IK + ChaCha20-Poly1305）；局域网内或知道地址时直接连接，跨网络时先打洞直连，打不通再走你自己服务器上的中继。软件不发送任何遥测数据。

> [!NOTE]
> **0.2.5 是预览版。** Windows 已在一台实体 PC 和虚拟机中测试过，其他 Linux 桌面上的被控端只在虚拟机中测试过。详见[现状与已知限制](#现状与已知限制)。

## 它能做什么

每台电脑既能控制别的电脑，也能被控制。Sodium Remote 用自己的加密协议传输画面，鼠标指针在你这一端绘制，画质逐帧重新调整。

<table>
<tr>
<td width="50%" valign="top">

**配对一次就够。** 两台电脑用六位配对码配对，或者直接输入对方的地址。之后它们会自己找到对方，你永远不需要在路由器上开端口。

</td>
<td width="50%" valign="top">

**为低延迟而生。** 平台支持时使用硬件视频编码和解码，只发送变化的部分。桌面静止时几乎不占资源，滚动时文字依然清晰；某块区域停止变化后，会追加几帧把它补清楚，直到文字完全精确。

</td>
</tr>
<tr>
<td valign="top">

**指针在你这边。** 鼠标指针由你自己的电脑绘制，网络上只传它的位置，所以移动指针不用等视频画面。

</td>
<td valign="top">

**逐帧自适应。** 码率和纠错强度逐帧跟随实测的网络状况。网络变差时先让出画质，保住流畅。

</td>
</tr>
<tr>
<td valign="top">

**端到端加密。** 会话使用 Noise 协议和 ChaCha20-Poly1305。负责帮设备互相找到对方的服务器读不到画面内容。

</td>
<td valign="top">

**该有的都有。** 声音在你这边播放，剪贴板双向共享（文字和图片），对方有多个显示器时可以选择看哪一个。

</td>
</tr>
<tr>
<td valign="top">

**用自己的服务器，或者不用服务器。** 在局域网内或通过地址连接时，什么都不需要。离开自己的网络时，由你自己运行的会合（rendezvous）与中继服务器把电脑连起来，它同样看不到经过的内容。

</td>
<td valign="top">

**十种界面语言。** 英语（美国、英国、澳大利亚）、简体中文、繁體中文、日语、韩语、西班牙语、法语和德语。应用界面本身就有简体中文和繁體中文。

</td>
</tr>
</table>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/stats-light.jpg">
  <img src="docs/assets/readme/stats-dark.jpg" alt="比 RustDesk 快 39 毫秒：点击到画面 80 ms，RustDesk 为 119 ms；滚动到画面 73 ms，对 103 ms；默认 60 fps，对 30 fps；全彩 4:4:4，对 4:2:0。" width="100%">
</picture>

这是一次测量，不是基准测试：2026 年 11 月 24 日，在一个家庭网络中，用 MacBook Air M3 控制一台 SodiumOS 桌面（NVIDIA 显卡），对照的是使用自己服务器、60 fps 的 RustDesk 1.5.3。换一套电脑和网络，数字也会不同。[完整对比](https://sodiumos.com/remote/)见官网。

## 截图

<table>
<tr>
<td width="50%" valign="top">
  <img src="docs/assets/readme/shot-pairing-dark.jpg" alt="“这台电脑”页面：远程控制已打开，显示一个五分钟后过期的六位配对码" width="100%">
  <p align="center"><sub><b>用配对码配对。</b>打开远程控制，另一台电脑输入这六位数字即可。</sub></p>
</td>
<td width="50%" valign="top">
  <img src="docs/assets/readme/shot-live-dark.jpg" alt="这台电脑正被一台 MacBook Air 控制，页面上有断开连接按钮" width="100%">
  <p align="center"><sub><b>始终看得见。</b>被控的电脑会显示是谁连了进来，点一下就能断开。</sub></p>
</td>
</tr>
</table>

同一个应用既能控制其他电脑，也能让这台电脑被控制。列表里的每张卡片都会保留那台电脑的最后一帧画面，方便一眼分清（关闭“显示预览”后不会保存任何画面）。

## 支持的平台

每台电脑既能控制别的电脑，也能被控制。

| 平台 | 控制其他电脑 | 被控制 | 状态 |
|---|---|---|---|
| Windows 11 | 支持 | 支持 | 预览版。已在一台实体 PC（RTX 5070 Ti）和虚拟机中测试 |
| macOS 13 及以上（Apple 芯片或 Intel） | 支持 | 支持 | 预览版。提供未签名的磁盘映像，也可以从源码构建 |
| SodiumOS | 支持 | 支持 | 预览版。作为被控端需要 NVIDIA 显卡和 SodiumOS 的窗口管理器（`sodiumwm`） |
| Android 10 及以上 | 支持 | 不支持 | 预览版。用手机或平板控制你的电脑 |
| 其他 Linux 桌面 | 支持（Wayland 会话） | GNOME 和 KDE Plasma 6（Wayland）上支持，通过桌面自带的屏幕共享门户（portal） | 预览版。目前只在虚拟机中测试过 |

各平台被控端的详细说明见 [docs/hosts/](docs/hosts/)（英文）。

## 下载与安装

0.2.5 是预览版。

| 平台 | 方式 |
|---|---|
| Windows 11 | 从 [Releases](https://github.com/sodium-os/sodium-remote/releases) 下载 `SodiumRemote-0.2.5-win64.zip`，解压后运行 `SodiumRemote.exe`。程序**还没有代码签名**，第一次运行时 Windows SmartScreen 会弹出警告：点“更多信息”，再点“仍要运行”。运行前请先用发布页上的校验和核对文件 |
| macOS | 从 [Releases](https://github.com/sodium-os/sodium-remote/releases) 下载 `Sodium-Remote-0.2.5.dmg`，把应用拖进“应用程序”。程序**还没有签名和公证**，第一次打开会被 macOS 拦下：先打开一次，再到“系统设置 › 隐私与安全性”里点“仍要打开”。也可以[从源码构建](docs/building/macos.md) |
| Arch Linux | 用 `packaging/arch/` 中的 `PKGBUILD` 构建软件包：应用本体、服务器，以及 SodiumOS 被控端 |
| 其他 Linux | [从源码构建](docs/building/linux.md) |
| Android | 从 [Releases](https://github.com/sodium-os/sodium-remote/releases) 下载 `SodiumRemote-0.2.5-android.apk` 并打开。第一次安装时，Android 会请你允许浏览器或文件管理器安装应用 |

没有自动更新，也不会为了检查更新而向任何地方发送数据。请关注 [Releases](https://github.com/sodium-os/sodium-remote/releases) 页面（或订阅本仓库的发布通知），自行更新。完整步骤见 [docs/install.md](docs/install.md)。

### 让 AI 助手帮你安装

如果你在用编程助手，可以把下面这段话直接粘贴给它。它只会从本仓库的发布页或源码安装，凡是会改变电脑信任设置的操作都会先问你。

```text
请在这台电脑上安装 Sodium Remote（一款开源远程桌面软件）。严格按照下面的步骤和规则执行。

1. 先确定这台电脑的操作系统。
2. Windows 11：
   - 打开 https://github.com/sodium-os/sodium-remote/releases ，使用最新的一个发布版本（它可能标着 Pre-release）。
     只从这个发布版本下载 SodiumRemote-<版本号>-win64.zip 和 SHA256SUMS。
   - 对 zip 文件运行 Get-FileHash -Algorithm SHA256，与 SHA256SUMS 中这个 zip 对应的那一行比对。
     不一致就停下来告诉我。
   - 解压到 %LOCALAPPDATA%\Programs（zip 里是一个 SodiumRemote 文件夹），然后运行 SodiumRemote.exe。
     程序没有代码签名，SmartScreen 会警告：告诉我点“更多信息”，再点“仍要运行”。
3. macOS 13 及以上：克隆 https://github.com/sodium-os/sodium-remote ，按仓库里的 docs/building/macos.md 构建。
4. Arch Linux：克隆 https://github.com/sodium-os/sodium-remote ，按 docs/install.md 中“Arch Linux”一节，
   用 packaging/arch/ 构建软件包。
5. 其他 Linux（Wayland 会话）：克隆 https://github.com/sodium-os/sodium-remote ，按 docs/building/linux.md 构建。

规则：
- 绝不从任何其他网站、镜像或软件包仓库下载 Sodium Remote，或任何自称是 Sodium Remote 的东西。
- 安装系统软件包、使用 sudo 或以管理员身份运行任何程序之前，先问我。
- 不要在我的路由器上开放或转发端口，也不要自行修改防火墙规则。
- 在 Windows 上，绝不要自行打开“使显示器与连接的电脑匹配”（英文界面为 Match the display to the connecting computer）。
  如果我要开，先向我说明：它会安装 Sodium Remote 的显示驱动，并把它的自签名证书加入这台电脑的
  “受信任的根证书颁发机构”和“受信任的发布者”证书存储（会弹出管理员权限提示），等我同意后再操作。

安装完成后，用两行话告诉我怎么配对：在要被控制的电脑上打开应用，打开“允许远程控制”，选择“配对设备”；
在另一台电脑上选择“添加电脑”，选中它（或输入它的地址），再输入六位配对码。配对码只能用一次，五分钟内有效。
```

## 快速上手

1. 在两台电脑上都安装 Sodium Remote。
2. 在要被控制的电脑上打开应用，打开 **允许远程控制**，选择 **配对设备**。它会显示一个六位配对码。配对码只能用一次，五分钟内有效，输错三次就会作废。
3. 在另一台电脑上选择 **添加电脑**，选中出现在“此网络中”的那台电脑（或输入它的地址，例如 `192.0.2.10:47311`），再输入配对码。
4. 双击这台电脑即可连接。

之后这两台电脑会一直保持配对。显示器、键盘模式、剪贴板和全屏等用法见[用户指南](docs/user-guide.md)（英文）。

## 如何连接

Sodium Remote 会自动选择能走通的路径，优先顺序如下：

- **局域网内**：电脑会自动出现在应用里，直接连接，用时不到半秒。
- **通过地址直连**：输入对方的地址；如果不是默认端口，再加上端口号。
- **打洞（NAT 穿透）**：穿过家用路由器直接连接，不需要端口转发。
- **中继**：找不到直连路径时，走你自己服务器上的加密 TURN 中继。

Windows 和 Mac 安装包自带我们的托管服务**全球智联（Sodium SmartRoute）**：登录后，你的电脑在任何地方都能互相连接，不需要自建服务器。也可以使用自建服务器，或在局域网内、通过地址连接。

端口、防火墙等细节见 [docs/networking.md](docs/networking.md)。

## 自建服务器

离开自己的网络后，电脑通过会合服务器（rendezvous）互相找到对方，必要时退回中继。服务器及其部署脚本都是开源的，在 `relay/` 目录里。服务器只有一个二进制文件 `sodium-remote-server`，中继由 coturn 负责；`relay/deploy/deploy.sh` 会通过 SSH 把两者部署到你自己的 Debian 系服务器上。支持注册令牌（enrolment token）、多个中继区域、Let's Encrypt 或私有 CA 签发的 TLS 证书，以及 coturn 模板中的配额。

服务器的运维者可以给你一个 `sodium-remote://` 链接：打开它，或者粘贴到 设置 › 服务器，应用会先问过你再保存。没有配置服务器时，Sodium Remote 照样可以在局域网内和通过地址使用，设置 › 服务器 里也会这样提示。程序里没有内置任何服务器，除非你自己配置，否则它不会去连接任何服务器。详见 [docs/self-hosting.md](docs/self-hosting.md)。

## 安全概要

- 两台电脑通过 SPAKE2 密钥交换、用六位配对码配对。配对码不会离开你的设备，连哈希值也不会，所以服务器无从得知。
- 每台设备都有一把 Ed25519 密钥。会话使用 Noise IK 和 ChaCha20-Poly1305，已配对的被控端只接受它固定（pin）过的密钥。
- 会合服务器在设计上就是不被信任的：它能看到哪些设备在通信、什么时候通信，但永远看不到内容。
- 同一时间只有一台设备能控制一台电脑。SodiumOS 被控端可以在会话期间隐藏自己的屏幕，并在这次会话结束时锁定桌面。
- 没有遥测，也没有自动更新。
- 在 Windows 上，“使显示器与连接的电脑匹配”（默认关闭）打开期间，Sodium Remote 的自签名驱动证书会被加入受信任的证书存储，这台电脑因此会信任由它签名的代码（[详情](docs/hosts/windows.md#matching-the-display-to-the-connecting-computer)）。

威胁模型和细节见 [docs/security.md](docs/security.md)。报告安全漏洞请看 [SECURITY.md](SECURITY.md)。

## 从源码构建

- [Linux](docs/building/linux.md)
- [Windows](docs/building/windows.md)
- [macOS](docs/building/macos.md)

Rust 工作区在仓库根目录，Linux 和 Windows 的 Qt 应用在 `app/`，Mac 应用在 `client-mac/`，打包相关的内容在 `packaging/`。

## 文档

文档目前只有英文版。完整索引见 [docs/README.md](docs/README.md)。最常用的几页：

- [安装](docs/install.md)和[用户指南](docs/user-guide.md)
- [网络](docs/networking.md)和[自建服务器](docs/self-hosting.md)
- [配置](docs/configuration.md)
- [安全](docs/security.md)
- [故障排查与常见问题](docs/troubleshooting.md)
- [与其他远程桌面的比较](docs/comparison.md)
- [架构](docs/architecture.md)，以及 [docs/reference/](docs/reference/) 中的协议和内部实现
- [翻译](docs/translating.md)

## 现状与已知限制

0.2.5 是预览版。

- Windows 已在一台实体 PC（RTX 5070 Ti，由一台 MacBook Air 控制）和虚拟机中测试过。
- 以 SodiumOS 作为被控端需要 NVIDIA 显卡。
- 以其他 Linux 桌面作为被控端，支持 Wayland 下的 GNOME 和 KDE Plasma 6，目前只在虚拟机中测试过。Hyprland、Sway、X11 会话和登录界面暂不支持。
- Windows 版和 macOS 版都还没有签名。
- 在 Windows 被控端上，**使显示器与连接的电脑匹配** 默认关闭。打开它会安装 Sodium Remote 自己的显示驱动，并把它的自签名签名证书加入这台电脑的“受信任的根证书颁发机构”和“受信任的发布者”证书存储，期间会弹出管理员权限提示。关闭时两者都会被移除。见 [Windows 被控端说明](docs/hosts/windows.md#matching-the-display-to-the-connecting-computer)。
- 没有自动更新。
- 界面支持十种语言；翻译会持续校对，措辞仍可能调整。

每个版本的改动都写在[更新日志](CHANGELOG.md)里。从协议版本 6 起，每个版本都同时支持上一个协议版本，所以相邻版本的电脑可以继续互通；见 [docs/compatibility.md](docs/compatibility.md)。

## 参与贡献

欢迎贡献。请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。每位贡献者需要签署一次[贡献者许可协议](CLA.md)（CLA），商业许可正是因此才得以提供；你第一次提交 pull request 时，机器人会请你签署。所有参与者都需遵守[行为准则](CODE_OF_CONDUCT.md)。

### 用 AI 编程助手参与开发

如果你用编程助手修改这份代码，请先让它读 [AGENTS.md](AGENTS.md)。里面汇总了目录结构、构建和测试命令、CI 会跑的检查、开发约定，以及与安全相关的代码。

## 许可证

Sodium Remote 以 [GNU Affero 通用公共许可证 v3.0 only](LICENSE)（`AGPL-3.0-only`）发布，允许商业使用。如果你无法满足 AGPL 的条件，可以购买商业许可：请写信到 **enterprise@sodiumos.com**。[LICENSING.md](LICENSING.md) 解释了这两种许可，包括它们如何对待编解码器和专利。文档以 CC-BY-SA-4.0 发布。

## 商标

“Sodium Remote”“SodiumOS”“Sodium UI”以及应用图标都是商标，上述许可证不授予任何商标权利。你可以做什么、分支（fork）需要改什么，见 [TRADEMARKS.md](TRADEMARKS.md)。
