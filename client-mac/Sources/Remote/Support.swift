// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import RemoteCore
import RemoteKit
import RemoteUI

// MARK: - Core ↔ RemoteKit / RemoteUI

extension RouteKind {
    init(_ p: Path) {
        switch p {
        case .lan: self = .lan
        case .direct: self = .direct
        case .vpn: self = .vpn
        case .tailscale: self = .tailscale
        case .relayUdp: self = .relayUDP
        case .relayTcp: self = .relayTCP
        case .relayTls: self = .relayTLS
        }
    }
}

extension KeyRuleModel {
    init(_ r: KeyRule) {
        let when: KeyConditionModel
        switch r.when {
        case .any: when = .any
        case .terminal: when = .terminal
        case .class(let c): when = .appClass(c)
        }
        self.init(when: when, from: KeyChordModel(mods: r.from.mods, key: r.from.key),
                  to: r.to.map { KeyChordModel(mods: $0.mods, key: $0.key) })
    }

    var core: KeyRule {
        let w: KeyCondition
        switch when {
        case .any: w = .any
        case .terminal: w = .terminal
        case .appClass(let c): w = .class(c)
        }
        return KeyRule(when: w, from: KeyChord(mods: from.mods, key: from.key), to: to.map { KeyChord(mods: $0.mods, key: $0.key) })
    }
}

extension HostStatsSnapshot {
    init(_ h: HostStats) {
        self.init(captureUs: h.captureUs, convertUs: h.convertUs, encodeUs: h.encodeUs, sendUs: h.sendUs, fps: h.fps,
                  bitrateBps: h.bitrateBps, qp: h.qp, optimisedLook: h.optimisedLook, readableMs: h.readableMs, losslessMs: h.losslessMs,
                  settledMs: h.settledMs, settledEnd: h.settledEnd,
                  targetBps: h.targetBps, cEstBps: h.cEstBps, probeCeilingBps: h.probeCeilingBps)
    }
}

extension HomeMode {
    var core: HomeMonitorMode {
        switch self {
        case .mirror: return .mirror
        case .privacy: return .privacy
        case .off: return .off
        }
    }

    init(_ m: HomeMonitorMode) {
        switch m {
        case .mirror: self = .mirror
        case .privacy: self = .privacy
        case .off: self = .off
        }
    }
}

extension UISizeChoice {
    var core: UiSize {
        switch self {
        case .matchMac: return .matchMac
        case .larger: return .larger
        case .smaller: return .smaller
        case .sameAsDesk: return .sameAsDesk
        }
    }
}

extension Codec {
    var label: String {
        switch self {
        case .hevc420: return "HEVC 4:2:0"
        case .hevc444: return "HEVC 4:4:4"
        case .av1: return "AV1 4:2:0"
        case .h264: return "H.264 4:2:0"
        }
    }
}

/// A disconnect reason as the Disconnected card's title and text. `os` is what the computer runs when this Mac
/// knows (a remembered `Welcome.host_os`): it names the place to act in the control-switched-off card.
func disconnectedCard(_ r: DisconnectReason, host: String, os: HostOS? = nil) -> StreamCard {
    switch r {
    case .holdExpired:
        return .disconnected(title: String(localized: "Disconnected"), body: String(localized: "\(host)’s 2-minute hold ended, so it put the desk back. Reconnect starts a new session."))
    case .hostShutdown:
        return .disconnected(title: String(localized: "Disconnected"), body: String(localized: "Remote stopped on \(host). Reconnect when it’s back."))
    case .hostSleeping:
        return .disconnected(title: String(localized: "\(host) went to sleep"), body: String(localized: "It told this Mac it was going to sleep. Reconnect once it’s awake."))
    case .endedAtComputer:
        return .disconnected(title: String(localized: "Ended at the computer"), body: String(localized: "Someone typed the password at \(host), which ends the remote session."))
    case .hostLocked:
        // The computer's screen is locked (generic Linux): the typed reason, consent and the saved choice stay on that computer.
        return .disconnected(title: String(localized: "\(host) is locked"), body: String(localized: "Unlock it at that computer, then reconnect."))
    case .user:
        return .disconnected(title: String(localized: "Disconnected"), body: String(localized: "\(host) ended the session."))
    case .error(let e):
        return .disconnected(title: String(localized: "Disconnected"), body: e)
    case .controlOff:
        // The typed reason: "Allow remote control" is off on the host. No text is matched.
        return .controlOff(os: os)
    case .permissionMissing(let screenRecording, let accessibility):
        // A Mac host without a permission turns this Mac away; the flags say which one (either or both).
        return .hostNeedsPermission(screenRecording: screenRecording, accessibility: accessibility)
    case .takenOver(let by):
        return .takenOver(by: by, at: HostLine.whenShort(Date()))
    case .revoked:
        return .removed
    case .versionMismatch(let h, let c):
        return .versionMismatch(host: Int(h), client: Int(c), updateThisMac: versionMismatchUpdateSide(host: h, client: c) == .client)
    }
}
