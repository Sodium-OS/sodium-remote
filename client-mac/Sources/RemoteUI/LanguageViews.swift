// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteKit
import SwiftUI

/// The app's languages, by the names of its localizations (Info.plist's CFBundleLocalizations).
public enum AppLanguage {
    /// Follow the language the Mac gives the app.
    public static let system = "system"
    public static let codes = ["en", "en-GB", "en-AU", "zh-Hans", "zh-Hant", "ja", "ko", "es", "fr", "de"]  // i18n:ok language codes

    /// A language's name in itself, the same in every language, so a person finds their own.
    public static func endonym(_ code: String) -> String {
        switch code {
        case "en": return "English"
        case "en-GB": return "English (UK)"
        case "en-AU": return "English (Australia)"
        case "zh-Hans": return "简体中文"
        case "zh-Hant": return "繁體中文"
        case "ja": return "日本語"
        case "ko": return "한국어"
        case "es": return "Español"
        case "fr": return "Français"
        case "de": return "Deutsch"
        default: return code
        }
    }

    /// The language a choice shows: the system's for `system`.
    public static func effective(_ choice: String, system: String) -> String {
        choice == AppLanguage.system ? system : choice
    }
}

/// Settings › Language: the app's language, then Reopen when the choice differs from what this run shows.
@MainActor
struct LanguageSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let pending = AppLanguage.effective(model.language, system: model.systemLanguage) != model.runningLanguage
        return VStack(alignment: .leading, spacing: 16) {
            KitGroup("Language") {
                KitRow("App language", sub: "The language Sodium Remote uses on this Mac") {
                    Picker("App language", selection: Binding(get: { model.language }, set: { model.actions?.chooseLanguage($0) })) {
                        Text("System language (\(AppLanguage.endonym(model.systemLanguage)))").tag(AppLanguage.system)
                        Divider()
                        ForEach(AppLanguage.codes, id: \.self) { code in
                            Text(verbatim: AppLanguage.endonym(code)).tag(code)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 210)
                }
                if pending {
                    RowDivider()
                    KitRow("Sodium Remote uses the new language when it reopens.", sub: "Reopening ends any connection that is open.") {
                        KitButton("Reopen", kind: .primary, height: 30) {
                            model.settingsActions?.reopenApp()
                        }
                    }
                }
            }
        }
    }
}

/// The first launch, before the welcome: which language to use, with the Mac's own chosen. Two columns of tiles,
/// each language in its own words.
@MainActor
struct LanguageStepView: View {
    @ObservedObject var model: AppModel
    @State private var chosen: String?

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical) {
                column
                    .frame(width: 440)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
    }

    private var current: String {
        chosen ?? AppLanguage.effective(model.language, system: model.systemLanguage)
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                AppTile(size: 56)
                Text("Choose a language")
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundColor(Theme.text)
                Text("You can change it later in Settings › Language.")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
            .padding(.bottom, 18)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AppLanguage.codes, id: \.self) { code in
                    LanguageTile(name: AppLanguage.endonym(code), on: code == current) {
                        chosen = code
                    }
                }
            }
            HStack {
                Spacer()
                KitButton("Continue", kind: .primary, height: 34) {
                    let code = current == model.systemLanguage ? AppLanguage.system : current
                    model.actions?.finishLanguageStep(code)
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 16)
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20))
    }
}

/// One language: a radio dot and its name, on a raised tile.
@MainActor
private struct LanguageTile: View {
    let name: String
    let on: Bool
    let select: () -> Void

    var body: some View {
        SwiftUI.Button(action: select) {
            HStack(spacing: 10) {
                SettingsRadioDot(on: on)
                Text(verbatim: name)
                    .font(.system(size: 13, weight: on ? .medium : .regular))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(on ? Theme.accentSel : Theme.raised2))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hair2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
