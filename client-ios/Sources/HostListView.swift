// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteCore
import RemoteKit
import SwiftUI
import UIKit

// RemoteCore has its own Button, Axis and Path: SwiftUI's are named in full in this file.
//
// The Mac's main window (client-mac RemoteUI/HostListView.swift) on a phone and a tablet: the same Graphite Glass
// tokens and kit, the same words. Under 600 pt of width each computer is a row with its tile (the Mac's narrow
// window); wider, the Mac's cards, two or three to a line.

/// The computer a stream is for.
struct StreamTarget: Identifiable, Equatable {
    let id: String
    let name: String
}

@MainActor
struct HostListView: View {
    @EnvironmentObject var model: AppModel
    @State private var streaming: StreamTarget?
    @State private var forgetting: HostCard?
    @State private var pairing: PairingFlow?
    @State private var serverSheet = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                TopBar(pair: openPairing, settings: { serverSheet = true })
                content(width: geo.size.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // A new language: the bar and the list are built again, so every word is looked up in it.
            .id(model.language)
        }
        .background(Theme.ground.ignoresSafeArea())
        .tint(Theme.accentInk)
        .task {
            // Online and asleep states, while the list is on screen.
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .fullScreenCover(item: $streaming) { t in
            StreamScreen(target: t)
                .environmentObject(model)
                .ignoresSafeArea()
                .persistentSystemOverlays(.hidden)
        }
        .sheet(item: $pairing) { flow in
            PairingSheet(flow: flow) { device, connect in
                flow.cancel()
                pairing = nil
                model.refresh()
                if connect, let d = device {
                    // After the sheet has gone: one presentation at a time.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        streaming = StreamTarget(id: d.id, name: d.name)
                    }
                }
            }
        }
        .sheet(isPresented: serverShown) {
            ServerSheet().environmentObject(model)
        }
        .sheet(item: $forgetting) { card in
            ConfirmSheet(title: String(localized: "Forget \(card.name)?"),
                         message: String(localized: "This device stops trusting its key and can’t connect until you pair again. \(card.name) still lists this device until you remove it there."),
                         confirm: String(localized: "Forget")) {
                forgetting = nil
                model.forget(id: card.id)
            } cancel: {
                forgetting = nil
            }
        }
        .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            SwiftUI.Button("Done") { model.notice = nil }
        }
    }

    /// The settings sheet (the language and the server) opens from the gear, and by itself for a server link someone
    /// sent.
    private var serverShown: Binding<Bool> {
        Binding(get: { serverSheet || model.pendingServer != nil }, set: { shown in
            if !shown {
                serverSheet = false
                model.pendingServer = nil
            }
        })
    }

    @ViewBuilder private func content(width: CGFloat) -> some View {
        if model.core == nil {
            Spinner(size: 22)
        } else if model.cards.isEmpty {
            EmptyHostsView(pair: openPairing)
        } else {
            HostsView(cards: model.cards, width: width, connect: connect, forget: { forgetting = $0 })
        }
    }

    private func openPairing() {
        guard let c = model.core else { return }
        pairing = PairingFlow(core: c)
    }

    private func connect(_ card: HostCard) {
        streaming = StreamTarget(id: card.id, name: card.name)
    }
}

// MARK: - The bar

/// The Mac's toolbar: the product's name, Pair a computer… and the gear. On a narrow phone the pair button keeps
/// only its icon.
@MainActor
private struct TopBar: View {
    let pair: () -> Void
    let settings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // The product's name: not translated.
            Text(verbatim: "Sodium Remote")
                .font(.headline)
                .foregroundColor(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                KitButton("Pair a computer…", kind: .secondary, icon: "plus", height: 40, action: pair)
                IconButton("plus", label: "Pair a computer…", action: pair)
            }
            IconButton("gearshape", label: "Settings", action: settings)
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(minHeight: 56)
    }
}

// MARK: - The computers

@MainActor
private struct HostsView: View {
    let cards: [HostCard]
    let width: CGFloat
    let connect: (HostCard) -> Void
    let forget: (HostCard) -> Void

    var body: some View {
        let rows: Bool = width < 600
        let cols: Int = width >= 1000 ? 3 : 2
        let pad: CGFloat = rows ? 16 : 24
        let gaps: CGFloat = CGFloat(cols - 1) * 16
        let cardW: CGFloat = min(320, (max(width - pad * 2, 300) - gaps) / CGFloat(cols))
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Computers")
                    .padding(.horizontal, 4)
                if rows {
                    VStack(spacing: 10) {
                        ForEach(cards) { card in
                            HostRow(card: card, connect: connect, forget: forget)
                        }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardW), spacing: 16, alignment: .topLeading), count: cols),
                              alignment: .leading, spacing: 16) {
                        ForEach(cards) { card in
                            HostCardView(card: card, width: cardW, connect: connect, forget: forget)
                        }
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// A computer on a phone: the tile, the name and its state, the line, and ⋯. The whole row but ⋯ connects.
@MainActor
private struct HostRow: View {
    let card: HostCard
    let connect: (HostCard) -> Void
    let forget: (HostCard) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            SwiftUI.Button {
                connect(card)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    HostTile(state: card.state, symbolSize: 18)
                        .frame(width: 80, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(verbatim: card.name)
                                .font(.headline)
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            StateChip(state: card.state)
                                .layoutPriority(1)
                        }
                        Text(verbatim: card.line)
                            .font(.subheadline)
                            .foregroundColor(Theme.text2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.leading, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityHint(Text("Connect"))
            MoreMenu(card: card, connect: connect, forget: forget)
                .padding(.trailing, 2)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised2))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hair2, lineWidth: 1))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            HostMenuItems(card: card, connect: connect, forget: forget)
        }
    }
}

/// A computer on a tablet: the Mac's card, its picture's place kept by the tile.
@MainActor
private struct HostCardView: View {
    let card: HostCard
    let width: CGFloat
    let connect: (HostCard) -> Void
    let forget: (HostCard) -> Void

    var body: some View {
        let pictureW: CGFloat = width - 16
        return VStack(alignment: .leading, spacing: 0) {
            SwiftUI.Button {
                connect(card)
            } label: {
                ZStack(alignment: .topLeading) {
                    HostTile(state: card.state, symbolSize: 26)
                    StateChip(state: card.state)
                        .background(Capsule().fill(Theme.toastGlass))
                        .shadow(color: Theme.shadow, radius: 6, x: 0, y: 3)
                        .padding(8)
                }
                .frame(width: pictureW, height: (pictureW * 10 / 16).rounded())
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hair, lineWidth: 1))
            }
            .buttonStyle(PressStyle())
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: card.name)
                        .font(.headline)
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(verbatim: card.line)
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.top, 10)
                Spacer(minLength: 4)
                MoreMenu(card: card, connect: connect, forget: forget)
                    .padding(.top, 2)
            }
            .padding(.leading, 6)
        }
        .padding(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 4))
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised2))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hair2, lineWidth: 1))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            HostMenuItems(card: card, connect: connect, forget: forget)
        }
        .hoverEffect(.lift)
    }
}

/// The Mac's picture with no picture saved: a flat tile with the display glyph, greyed by state.
@MainActor
private struct HostTile: View {
    let state: HostState
    let symbolSize: CGFloat

    var body: some View {
        ZStack {
            Theme.ground
            Image(systemName: "display")
                .font(.system(size: symbolSize))
                .foregroundColor(Theme.icon.opacity(state == .offline ? 0.3 : 0.5))
        }
    }
}

/// The state pill (the Mac's `StateChip`).
@MainActor
private struct StateChip: View {
    let state: HostState

    var body: some View {
        switch state {
        case .online: StatusPill("Online", kind: .ok)
        case .locked: StatusPill("Locked", kind: .neutral, icon: "lock.fill")
        case .busy: StatusPill("In use", kind: .warn)
        case .offline: StatusPill("Offline", kind: .neutral)
        case .asleep: StatusPill("Asleep", kind: .neutral, icon: "moon.fill")
        case .connecting: StatusPill("Connecting…", kind: .accent)
        }
    }
}

/// The ⋯ button, a 44 pt target.
@MainActor
private struct MoreMenu: View {
    let card: HostCard
    let connect: (HostCard) -> Void
    let forget: (HostCard) -> Void

    var body: some View {
        Menu {
            HostMenuItems(card: card, connect: connect, forget: forget)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.text2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More for \(card.name)"))
    }
}

/// The Mac's computer menu, less what a phone can't do (full screen is the only way here; renaming waits for a
/// name store).
@MainActor
private struct HostMenuItems: View {
    let card: HostCard
    let connect: (HostCard) -> Void
    let forget: (HostCard) -> Void

    var body: some View {
        SwiftUI.Button {
            connect(card)
        } label: {
            Label("Connect", systemImage: "display")
        }
        SwiftUI.Button {
            // Copy always copies the full ID.
            UIPasteboard.general.string = card.id
        } label: {
            Label("Copy ID", systemImage: "doc.on.doc")
        }
        Divider()
        SwiftUI.Button(role: .destructive) {
            forget(card)
        } label: {
            Label("Forget this computer…", systemImage: "trash")
        }
    }
}

/// A pressed row or card dims a little (there's no hover under a finger).
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Nothing paired yet

@MainActor
private struct EmptyHostsView: View {
    let pair: () -> Void

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    AppTile(size: 64)
                    Text("No computers yet")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(Theme.text)
                    Text("Pair this device with a SodiumOS computer to stream it here.")
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 24)
                VStack(alignment: .leading, spacing: 14) {
                    PairStep(number: 1, text: Text("On the computer, open **Settings › Remote**."))
                    PairStep(number: 2, text: Text("Choose **Pair a device**. It shows a 6-digit code for 5 minutes."))
                    PairStep(number: 3, text: Text("Type the code here."))
                    KitButton("Enter a code…", kind: .primary, height: 48, action: pair)
                        .kitButtonsWide()
                        .padding(.top, 6)
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised2))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hair2, lineWidth: 1))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

@MainActor
private struct PairStep: View {
    let number: Int
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: String(number))
                .font(.footnote.weight(.bold))
                .foregroundColor(Theme.text)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Theme.raised))
            text
                .font(.body)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - A confirmation

/// The Mac's confirm dialog as a short sheet: the question, what it does, Cancel and the red button.
@MainActor
struct ConfirmSheet: View {
    let title: String
    let message: String
    let confirm: String
    let action: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title)
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.text)
            Text(verbatim: message)
                .font(.subheadline)
                .foregroundColor(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            HStack(spacing: 10) {
                KitButton("Cancel", kind: .secondary, height: 48, action: cancel)
                KitButton(verbatim: confirm, kind: .dangerSolid, height: 48, action: action)
            }
            .kitButtonsWide()
            .padding(.top, 22)
        }
        .padding(EdgeInsets(top: 28, leading: 20, bottom: 16, trailing: 20))
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.dialogBg)
    }
}
