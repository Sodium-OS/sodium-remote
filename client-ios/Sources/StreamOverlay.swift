// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteKit
import SwiftUI
import UIKit

// The Mac's cards over the stream (client-mac RemoteUI/StreamViews.swift: StreamConnectingCard, StreamCardParts) on a
// phone: the same glass card, icon tile, words and buttons, as wide as the screen allows and with the buttons sharing
// the row.

/// The one card over the stream, if any.
enum StreamCardKind: Equatable {
    case connecting
    /// Another device is streaming the computer now.
    case askTakeover(by: String)
    /// Another device connected and took the stream.
    case takenOver(by: String)
    /// Not online.
    case offline
    /// The session is over: why, and the button that starts it again ("Reconnect" or "Try again").
    case ended(title: String, body: String?, retry: String)
}

@MainActor
final class StreamOverlayModel: ObservableObject {
    @Published var card: StreamCardKind?
    /// A short note at the top (the computer can't take the controller), gone after a while.
    @Published var note: String?
    let hostName: String
    var close: () -> Void = {}
    var retry: () -> Void = {}
    var takeOver: () -> Void = {}

    init(hostName: String) {
        self.hostName = hostName
    }

    private var noteTask: Task<Void, Never>?

    func showNote(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.note = nil }
        }
    }
}

/// The scrim and the card, centred; nothing when no card is up (the view is then out of the way of touches).
@MainActor
struct StreamOverlayView: View {
    @ObservedObject var model: StreamOverlayModel

    var body: some View {
        ZStack {
            if let note = model.note, model.card == nil {
                VStack {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).foregroundColor(Theme.warning)
                        Text(verbatim: note).font(.subheadline).foregroundColor(Theme.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassSurface(Theme.toastGlass, radius: 12)
                    .frame(maxWidth: 440)
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    Spacer()
                }
                // Touches go on to the stream.
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            if let card = model.card {
                Theme.streamDim.ignoresSafeArea()
                ScrollView {
                    cardView(card)
                        .frame(maxWidth: 440)
                        .padding(16)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.card)
        .animation(.easeOut(duration: 0.15), value: model.note)
        .tint(Theme.accentInk)
        // A hosting controller of its own: the app's language is set here too.
        .environment(\.locale, Language.locale)
    }

    @ViewBuilder private func cardView(_ card: StreamCardKind) -> some View {
        let host = model.hostName
        switch card {
        case .connecting:
            ConnectingCard(host: host, cancel: model.close)
        case .askTakeover(let by):
            CardParts(symbol: "laptopcomputer", title: Text("In use by \(by). Take over?"),
                      text: Text("\(by) is streaming \(host) right now. Taking over ends that stream; nothing on the computer closes.")) {
                KitButton("Cancel", kind: .secondary, height: 48, action: model.close)
                KitButton("Take over", kind: .primary, height: 48, action: model.takeOver)
            }
        case .takenOver(let by):
            CardParts(symbol: "laptopcomputer", title: Text("Taken over by \(by)"), text: nil) {
                KitButton("Close", kind: .secondary, height: 48, action: model.close)
                KitButton("Take it back", kind: .primary, height: 48, action: model.takeOver)
            }
        case .offline:
            CardParts(symbol: "network.slash", title: Text("\(host) isn’t online"),
                      text: Text("It may be turned off or without internet.")) {
                KitButton("Close", kind: .secondary, height: 48, action: model.close)
                KitButton("Try now", kind: .primary, height: 48, action: model.retry)
            }
        case .ended(let title, let body, let retry):
            CardParts(symbol: "display", title: Text(verbatim: title), text: body.map { Text(verbatim: $0) }) {
                KitButton("Close", kind: .secondary, height: 48, action: model.close)
                KitButton(verbatim: retry, kind: .primary, height: 48, action: model.retry)
            }
        }
    }
}

/// The Mac's `StreamCardParts`: the icon tile, the title and the text, the buttons under them.
@MainActor
private struct CardParts<Buttons: View>: View {
    let symbol: String
    let title: Text
    let text: Text?
    let buttons: Buttons

    init(symbol: String, title: Text, text: Text?, @ViewBuilder buttons: () -> Buttons) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.buttons = buttons()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 14) {
                CardIcon(symbol)
                VStack(alignment: .leading, spacing: 4) {
                    title.font(.headline).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let t = text {
                        t.font(.subheadline).foregroundColor(Theme.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 10) {
                buttons
            }
            .kitButtonsWide()
        }
        .padding(20)
        .glassSurface(Theme.sheetGlass, radius: 18)
    }
}

/// The Mac's connecting card, without its four steps (the core doesn't report them to this app yet).
@MainActor
private struct ConnectingCard: View {
    let host: String
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                AppTile(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connecting to \(host)").font(.headline).foregroundColor(Theme.text)
                    Text("Usually under 2 s").font(.subheadline).foregroundColor(Theme.text2)
                }
                Spacer(minLength: 0)
                Spinner(size: 20)
            }
            KitButton("Cancel", kind: .secondary, height: 48, action: cancel)
                .kitButtonsWide()
        }
        .padding(20)
        .glassSurface(Theme.sheetGlass, radius: 18)
    }
}

/// The Graphite Glass tokens UIKit draws with on the stream (the round menu button over the picture).
extension Theme {
    static let hudGlassUI = dynNS(rgba(14, 15, 22, 0.74), rgba(250, 251, 254, 0.84))
    static let glassBorderUI = dynNS(white(0.10), ink(0.08))
    static let iconUI = dynNS(hex(0xE4E7EE), hex(0x2B2F3C))
}
