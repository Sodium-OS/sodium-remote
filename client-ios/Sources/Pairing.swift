// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import RemoteCore
import RemoteKit

/// Where the pairing sheet stands: the Mac's `PairingPhase`, the same steps and the same words.
enum PairPhase: Equatable {
    case entering
    case checking
    case wrong
    case tooMany
    case expired
    case noComputer
    case failed(String)
    case paired(Device)

    /// Typing does nothing now.
    var blocksInput: Bool {
        switch self {
        case .checking, .tooMany, .expired, .noComputer, .paired: return true
        default: return false
        }
    }

    /// A wrong or failed code: the next key clears the boxes.
    var clearsOnNextKey: Bool {
        switch self {
        case .wrong, .failed: return true
        default: return false
        }
    }

    /// The boxes are dimmed.
    var dimsBoxes: Bool {
        switch self {
        case .checking, .tooMany, .expired, .noComputer: return true
        default: return false
        }
    }

    /// Close and "Try a new code" instead of Cancel.
    var offersNewCode: Bool {
        switch self {
        case .tooMany, .expired, .noComputer: return true
        default: return false
        }
    }
}

/// The pairing sheet's state and the Mac's way of pairing: type the six digits, and at the sixth the computers
/// with a pairing window open (on this network and through the server) are found and tried with the code, which
/// never leaves this device (SPAKE2 runs with it).
@MainActor
final class PairingFlow: ObservableObject, Identifiable {
    let id = UUID()
    @Published var digits = ""
    @Published var phase = PairPhase.entering
    private let core: RemoteClient
    private var task: Task<Void, Never>?

    init(core: RemoteClient) {
        self.core = core
    }

    func submit(_ code: String) {
        guard task == nil else { return }
        phase = .checking
        let c = core
        task = Task { [weak self] in
            var hosts: [PairingHost] = []
            var failure: RemoteError?
            do {
                hosts = try await c.discoverPairing(timeoutMs: 1500)
            } catch let e as RemoteError {
                failure = e
            } catch {
                failure = .Failed(message: "\(error)")
            }
            var result: Device?
            for h in hosts {
                do {
                    result = try await c.pair(host: h, code: code)
                    break
                } catch let e as RemoteError {
                    failure = e
                    if case .WrongCode = e { continue }
                    break
                } catch {
                    failure = .Failed(message: "\(error)")
                    break
                }
            }
            guard let self = self, !Task.isCancelled else { return }
            self.task = nil
            if let d = result {
                Log.info("paired with \(d.name) (\(deviceCode(id: d.id)))")
                self.phase = .paired(d)
            } else if hosts.isEmpty, !PairingFlow.isServerBusy(failure) {
                self.phase = .noComputer
            } else {
                self.phase = PairingFlow.phase(for: failure)
            }
        }
    }

    /// Too many tries or an expired code: clear the boxes and keep the sheet open.
    func tryNew() {
        digits = ""
        phase = .entering
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private static func isServerBusy(_ e: RemoteError?) -> Bool {
        if case .ServerBusy = e { return true }
        return false
    }

    /// The Mac's mapping (AppController.phase(for:)).
    static func phase(for e: RemoteError?) -> PairPhase {
        guard let e = e else { return .noComputer }
        switch e {
        case .WrongCode:
            return .wrong
        case .PairingClosed(let reason):
            if reason.contains("attempts") || reason.contains("too_many") { return .tooMany }
            if reason.contains("expired") { return .expired }
            if reason.contains("not found") || reason.contains("not_found") { return .noComputer }
            return .failed(String(localized: "The computer closed its pairing window. Make a new code there."))
        case .ServerBusy:
            return .failed(String(localized: "The server is busy. Try again in a minute."))
        case .Failed(let message):
            return .failed(message)
        default:
            return .failed("\(e)")
        }
    }
}
