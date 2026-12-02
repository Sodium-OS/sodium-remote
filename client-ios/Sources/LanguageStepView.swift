// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import SwiftUI

// The first launch's language step, as on the Mac, on a phone and a tablet: the app's tile, the question, then each
// language in its own words on a tile, two to a line. The system's language is chosen to start with, and the screen's
// words change as soon as a tile is tapped, so a person sees their language at work before they continue.

@MainActor
struct LanguageStepView: View {
    @EnvironmentObject var model: AppModel
    @State private var chosen: String?

    /// The tile that is on: the one tapped, or the language the app shows now.
    private var current: String {
        chosen ?? Language.effective(model.language)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    AppTile(size: 64)
                    Text("Choose a language")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(Theme.text)
                    Text("You can change it later in Settings › Language.")
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 24)
                VStack(spacing: 0) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                              spacing: 10) {
                        ForEach(Language.codes, id: \.self) { code in
                            LanguageTile(name: Language.endonym(code), on: code == current) {
                                chosen = code
                            }
                        }
                    }
                    KitButton("Continue", kind: .primary, height: 48) {
                        // The system's own language stays "follow the system", so a later change there carries over.
                        let shown = current
                        model.finishLanguageStep(shown == Language.systemLanguage ? Language.system : shown)
                    }
                    .kitButtonsWide()
                    .padding(.top, 22)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.ground.ignoresSafeArea())
        .tint(Theme.accentInk)
        // The tapped language, for this screen's own words, before it is kept.
        .environment(\.locale, Locale(identifier: current))
    }
}

/// One language: a radio dot and its name, on a raised tile (the Mac's, sized for a finger).
@MainActor
private struct LanguageTile: View {
    let name: String
    let on: Bool
    let select: () -> Void

    var body: some View {
        SwiftUI.Button(action: select) {
            HStack(spacing: 10) {
                RadioDot(on: on)
                Text(verbatim: name)
                    .font(.body.weight(on ? .medium : .regular))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Theme.accentSel : Theme.raised2))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Theme.accent : Theme.hair2, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The Mac's radio dot (its Settings' `SettingsRadioDot`), a little larger.
@MainActor
private struct RadioDot: View {
    let on: Bool

    var body: some View {
        ZStack {
            if on {
                Circle().fill(Theme.accent)
                Circle().fill(Theme.onAccent).frame(width: 7, height: 7)
            } else {
                Circle().fill(Theme.input)
                Circle().strokeBorder(Theme.hairStrong, lineWidth: 1.5)
            }
        }
        .frame(width: 18, height: 18)
    }
}
