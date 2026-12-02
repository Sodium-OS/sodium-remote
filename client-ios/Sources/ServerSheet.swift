// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteCore
import RemoteKit
import SwiftUI
import UIKit

// RemoteCore has its own Button: SwiftUI's is named in full in this file.
//
// The settings, in one sheet: the app's language, game mode for computers with no choice of their own, then the Mac's
// Settings › Server and its Add a server sheet
// (client-mac RemoteUI/SettingsAbout.swift, ServerSheets.swift): what is set, the link, then what a server someone
// else runs can see before it is kept.

@MainActor
struct ServerSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.overview
    @State private var link = ""
    @State private var notALink = false
    /// Game mode for computers with no choice of their own (Prefs reads the same key at each connection).
    @AppStorage(Prefs.gameModeKey) private var gameMode = false

    enum Stage: Equatable {
        case overview
        case link
        case confirm(ServerLinkInfo)
        case remove
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch stage {
                case .overview: overview
                case .link: linkStage
                case .confirm(let info): confirmStage(info)
                case .remove: removeStage
                }
            }
            .padding(EdgeInsets(top: 28, leading: 20, bottom: 20, trailing: 20))
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationBackground(Theme.dialogBg)
        .presentationDragIndicator(.visible)
        .tint(Theme.accentInk)
        // A language chosen here shows in the sheet at once.
        .environment(\.locale, model.locale)
        .onAppear {
            if let p = model.pendingServer { stage = .confirm(p) }
        }
    }

    private var serverName: String {
        guard let s = model.prefs.server else { return "" }
        return URL(string: s.url)?.host ?? s.url
    }

    // MARK: What is set

    @ViewBuilder private var overview: some View {
        Text("Settings")
            .font(.title3.weight(.semibold))
            .foregroundColor(Theme.text)
            .padding(.bottom, 16)
        KitGroup("Language", foot: "The language Sodium Remote uses on this device") {
            KitRow("App language") {
                LanguageMenu()
            }
        }
        .padding(.bottom, 20)
        KitGroup {
            KitRow("Game mode", sub: "The computer sends only new frames, without sharpening a still picture. Changing it while streaming sets it for that computer.") {
                KitSwitch("Game mode", isOn: $gameMode)
            }
        }
        .padding(.bottom, 20)
        if let s = model.prefs.server {
            KitGroup("Server") {
                HStack(spacing: 12) {
                    CardIcon("server.rack", bg: Theme.accentSoft, fg: Theme.accentInk)
                    Text(verbatim: serverName)
                        .font(.headline)
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(14)
                RowDivider()
                KitRow("Address") {
                    Text(verbatim: s.url)
                        .font(.footnote.monospaced())
                        .foregroundColor(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                RowDivider()
                KitRow("Certificate") {
                    (s.caPem.isEmpty ? Text("Public") : Text("Pinned"))
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                }
            }
            HStack(spacing: 10) {
                KitButton("Change…", kind: .secondary, height: 48) { startLink() }
                KitButton("Remove", kind: .danger, height: 48) { stage = .remove }
            }
            .kitButtonsWide()
            .padding(.top, 16)
        } else {
            KitGroup("Server", footText: Text("Sodium Remote doesn’t contact any server until you add one. A server helps computers on different networks find each other, and relays the picture when they can’t connect directly.")) {
                KitRow("No server", sub: "Computers on this network and by address still work.") {
                    EmptyView()
                }
            }
            KitButton("Add a server…", kind: .primary, icon: "plus", height: 48) { startLink() }
                .kitButtonsWide()
                .padding(.top, 16)
        }
        KitButton("Done", kind: .secondary, height: 48) { dismiss() }
            .kitButtonsWide()
            .padding(.top, 10)
    }

    // MARK: The link

    @ViewBuilder private var linkStage: some View {
        Text("Add a server")
            .font(.title3.weight(.semibold))
            .foregroundColor(Theme.text)
        Text("Paste the link from the person who runs the server.")
            .font(.subheadline)
            .foregroundColor(Theme.text2)
            .padding(.top, 4)
        Text("Server link")
            .font(.footnote.weight(.semibold))
            .foregroundColor(Theme.text2)
            .padding(.top, 18)
            .padding(.bottom, 6)
        HStack(spacing: 8) {
            TextField("sodium-remote://server?…", text: $link)
                .font(.subheadline.monospaced())
                .foregroundColor(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.continue)
                .onSubmit(submit)
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(notALink ? Theme.danger : Theme.hair, lineWidth: 1))
                .onChange(of: link) { _, _ in notALink = false }
            KitButton("Paste", kind: .secondary, icon: "doc.on.clipboard", height: 48) {
                if let s = UIPasteboard.general.string { link = s }
            }
        }
        if notALink {
            Text("That isn’t a Sodium Remote server link.")
                .font(.subheadline)
                .foregroundColor(Theme.danger)
                .padding(.top, 8)
        }
        HStack(spacing: 10) {
            KitButton("Cancel", kind: .secondary, height: 48) { stage = .overview }
            KitButton("Continue", kind: .primary, height: 48, action: submit)
                .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .kitButtonsWide()
        .padding(.top, 22)
    }

    private func startLink() {
        link = ""
        notALink = false
        stage = .link
    }

    private func submit() {
        guard let info = try? parseServerLink(link: link.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            notALink = true
            return
        }
        if info.official {
            model.keepServer(info)
            dismiss()
        } else {
            stage = .confirm(info)
        }
    }

    // MARK: Someone else's server

    @ViewBuilder private func confirmStage(_ c: ServerLinkInfo) -> some View {
        Text("Add \(c.label)?")
            .font(.title3.weight(.semibold))
            .foregroundColor(Theme.text)
            .padding(.bottom, 16)
        KitGroup("Server in the link") {
            KitRow("Address") {
                Text(verbatim: c.url)
                    .font(.footnote.monospaced())
                    .foregroundColor(Theme.text)
                    .lineLimit(3)
                    .multilineTextAlignment(.trailing)
            }
            RowDivider()
            KitRow("Certificate") {
                (c.caPem.isEmpty ? Text("Public") : Text("Pinned by the link"))
                    .font(.subheadline)
                    .foregroundColor(c.caPem.isEmpty ? Theme.text2 : Theme.warning)
            }
            if !c.token.isEmpty {
                RowDivider()
                KitRow("Enrollment token") {
                    Text("Included in the link")
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                }
            }
        }
        if !c.caPem.isEmpty {
            Note(symbol: "exclamationmark.triangle", warn: true,
                 text: Text("This link carries its own certificate. Sodium Remote will trust it for this server only, so continue only if you trust whoever sent the link."))
                .padding(.top, 12)
        }
        Note(symbol: "info.circle", warn: false, text: Text("Only add a server you trust. It can see which computers connect, and when."))
            .padding(.top, 12)
        HStack(spacing: 10) {
            KitButton("Cancel", kind: .secondary, height: 48) {
                model.pendingServer = nil
                stage = .overview
            }
            KitButton("Add", kind: .primary, height: 48) {
                model.keepServer(c)
                dismiss()
            }
        }
        .kitButtonsWide()
        .padding(.top, 22)
    }

    // MARK: Removing it

    @ViewBuilder private var removeStage: some View {
        Text("Remove \(serverName)?")
            .font(.title3.weight(.semibold))
            .foregroundColor(Theme.text)
        Text("This device stops using the server. Paired computers stay paired, and computers on this network and by address still work.")
            .font(.subheadline)
            .foregroundColor(Theme.text2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
        HStack(spacing: 10) {
            KitButton("Cancel", kind: .secondary, height: 48) { stage = .overview }
            KitButton("Remove", kind: .dangerSolid, height: 48) {
                model.removeServer()
                dismiss()
            }
        }
        .kitButtonsWide()
        .padding(.top, 22)
    }
}

/// The Mac sheet's note: an icon and a sentence, amber when it warns.
@MainActor
private struct Note: View {
    let symbol: String
    let warn: Bool
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundColor(warn ? Theme.warning : Theme.text2)
    }
}

/// Settings › Language: the system's language (named in itself) or one of the app's, each in its own words. A choice
/// shows at once.
@MainActor
private struct LanguageMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Menu {
            Picker("App language", selection: Binding(get: { model.language }, set: { model.chooseLanguage($0) })) {
                Text("System language (\(Language.endonym(Language.systemLanguage)))").tag(Language.system)
                Divider()
                ForEach(Language.codes, id: \.self) { code in
                    Text(verbatim: Language.endonym(code)).tag(code)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                if model.language == Language.system {
                    Text("System language (\(Language.endonym(Language.systemLanguage)))")
                } else {
                    Text(verbatim: Language.endonym(model.language))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
            }
            .font(.subheadline)
            .foregroundColor(Theme.accentInk)
            .lineLimit(2)
            .multilineTextAlignment(.trailing)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}
