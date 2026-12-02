// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import RemoteCore
import RemoteKit

/// A paired computer as its row or card shows it: the Mac's `HostCardModel` without the picture and the path,
/// which this device doesn't keep yet.
struct HostCard: Identifiable, Equatable {
    let id: String
    let name: String
    /// `XXXX-XXXX`.
    let code: String
    let state: HostState
    /// "Last connected today, 09:12", "Asleep since 22:40", "Last seen 3 weeks ago".
    let line: String

    /// The state and the second line as the Mac works them out (RemoteKit's `HostLine`), from what the core knows:
    /// online or on this network, asleep since when, last seen and last connected.
    static func make(_ d: Device, presence p: HostPresence?, connecting: Bool, now: Date = Date()) -> HostCard {
        var state: HostState = .offline
        if connecting {
            state = .connecting
        } else if let since = p?.asleepSince {
            state = .asleep(since: Date(timeIntervalSince1970: TimeInterval(since)))
        } else if p?.online == true || p?.onLan == true {
            state = .online
        }
        let connected = d.lastConnected.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let seen = p?.lastSeen.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        return HostCard(id: d.id, name: d.name, code: deviceCode(id: d.id), state: state,
                        line: HostLine.line(state, lastConnected: connected, lastSeen: seen, now: now))
    }
}
