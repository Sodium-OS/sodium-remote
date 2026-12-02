// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Combine
import Foundation
import RemoteCore
import RemoteKit
import UIKit

/// One `RemoteClient` for the app's life, and what the screens show of it. Its events come from a Rust thread
/// through `CoreListener` (Shared/Runtime.swift): video frames go straight to a stream's decoder, everything else
/// to the main thread and on to whoever listens.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var core: RemoteClient?
    @Published private(set) var hosts: [Device] = [] {
        didSet { cards = makeCards() }
    }
    @Published private(set) var presence: [String: HostPresence] = [:] {
        didSet { cards = makeCards() }
    }
    /// The rows and cards: each computer with its state and line.
    @Published private(set) var cards: [HostCard] = []
    /// A message for an alert (an error, or a note such as the server's).
    @Published var notice: String?
    /// A server link to someone else's server: shown with its warning before it is kept.
    @Published var pendingServer: ServerLinkInfo?
    /// The app's language: `Language.system` or one of `Language.codes`.
    @Published private(set) var language = Language.choice
    /// Whether the first launch's language question has been answered: until then it is all the app shows.
    @Published private(set) var languageAsked: Bool

    let listener = CoreListener()
    let prefs = Prefs()
    private var observers: [UUID: (RemoteEvent) -> Void] = [:]
    private var waiting: [(RemoteClient) -> Void] = []

    init() {
        // Asked once, existing installs included; not when a language is set already (in iOS Settings, say).
        if Language.isSet { Language.asked = true }
        languageAsked = Language.asked
        listener.handler = { [weak self] e in self?.dispatch(e) }
        // The core (and the Local Network prompt it brings) waits for the language.
        if languageAsked { start() }
    }

    private func start() {
        let settings = makeSettings()
        let listener = self.listener
        // The core's start reads the key and opens sockets: off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let c = try RemoteClient(settings: settings, store: DeviceStore(), listener: listener)
                onMain { [weak self] in self?.started(c) }
            } catch {
                Log.error("the core didn't start: \(error)")
                let text = "\(error)"
                onMain { [weak self] in self?.notice = String(localized: "Remote couldn’t start: \(text)") }
            }
        }
    }

    private func started(_ c: RemoteClient) {
        core = c
        Log.info("core started as \(deviceCode(id: c.id()))")
        waiting.forEach { $0(c) }
        waiting.removeAll()
        refresh()
    }

    /// Runs `f` on the main thread once the core is up.
    func withCore(_ f: @escaping (RemoteClient) -> Void) {
        if let c = core { f(c) } else { waiting.append(f) }
    }

    func listen(_ f: @escaping (RemoteEvent) -> Void) -> UUID {
        let id = UUID()
        observers[id] = f
        return id
    }

    func unlisten(_ id: UUID) {
        observers[id] = nil
    }

    private func dispatch(_ e: RemoteEvent) {
        switch e {
        case .presence, .revoked:
            refresh()
        default:
            break
        }
        for f in observers.values { f(e) }
    }

    // MARK: The computers

    /// The paired computers by name, and then whether each is online.
    func refresh() {
        guard let c = core else { return }
        hosts = c.paired().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        Task {
            let p = await c.presence()
            presence = Dictionary(p.map { ($0.host, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }

    private func makeCards() -> [HostCard] {
        let now = Date()
        return hosts.map { HostCard.make($0, presence: presence[$0.id], connecting: false, now: now) }
    }

    // MARK: The language

    /// What SwiftUI's text uses. It changes with `language`, which views watch.
    var locale: Locale {
        Language.locale
    }

    /// Settings › Language: shows at once, and the app opens in it from then on.
    func chooseLanguage(_ code: String) {
        guard code != language else { return }
        Language.set(code)
        language = code
        // The rows' lines are words looked up in the code.
        cards = makeCards()
    }

    /// The first launch's question answered: the language, then the computers.
    func finishLanguageStep(_ code: String) {
        guard !languageAsked else { return }
        chooseLanguage(code)
        Language.asked = true
        languageAsked = true
        start()
    }

    func forget(id: String) {
        do {
            try core?.forget(host: id)
        } catch {
            Log.error("forget \(deviceCode(id: id)): \(error)")
        }
        refresh()
    }

    // MARK: Settings › Server

    private func makeSettings() -> ClientSettings {
        let s = prefs.server
        return ClientSettings(name: UIDevice.current.name, rendezvous: s != nil, rendezvousUrl: s?.url ?? "",
                              rendezvousCaPem: s?.caPem ?? "", rendezvousToken: s?.token ?? "", mdns: true, fps: 60,
                              lanHints: [], relayOnly: false)
    }

    /// A link from whoever runs the server. The hosted service is kept at once; anyone else's server is shown with
    /// what it can see (and the certificate it pins) first, in `pendingServer`.
    func openServerLink(_ link: String) {
        let info: ServerLinkInfo
        do {
            info = try parseServerLink(link: link.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            notice = String(localized: "That isn’t a Sodium Remote server link.")
            return
        }
        if info.official {
            keepServer(info)
        } else {
            pendingServer = info
        }
    }

    func keepServer(_ info: ServerLinkInfo) {
        pendingServer = nil
        prefs.server = Prefs.Server(url: info.url, caPem: info.caPem, token: info.token)
        // The core reads the server when it starts.
        notice = String(localized: "The new server is used when this session ends.")
    }

    func removeServer() {
        prefs.server = nil
        notice = String(localized: "The new server is used when this session ends.")
    }
}
