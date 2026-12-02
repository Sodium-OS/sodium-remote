// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteCore
import RemoteKit
import SwiftUI

// The Mac's pairing sheet (client-mac RemoteUI/PairingSheet.swift) for a finger: the same six boxes, messages and
// buttons, the boxes a size up, the number pad, and the code that iOS offers from a message.

/// Pair a computer: six digits, checked by themselves at the sixth.
@MainActor
struct PairingSheet: View {
    @ObservedObject var flow: PairingFlow
    /// Done, or Connect now with the new computer.
    let finish: (Device?, Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Pair a computer")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Theme.text)
                if case .paired(let d) = flow.phase {
                    PairedContent(device: d)
                        .padding(.top, 18)
                } else {
                    Text("Type the 6-digit code that the computer shows.")
                        .font(.subheadline)
                        .foregroundColor(Theme.text2)
                        .padding(.top, 4)
                    CodeEntry(flow: flow)
                        .padding(.top, 22)
                }
                SheetButtons(flow: flow, finish: finish)
                    .padding(.top, 22)
            }
            .padding(EdgeInsets(top: 28, leading: 20, bottom: 20, trailing: 20))
            .frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationBackground(Theme.dialogBg)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(flow.phase == .checking)
    }
}

/// The six boxes over a nearly invisible field that takes the keys, so typing, Delete, paste and the code iOS
/// offers from a message behave like any field.
@MainActor
private struct CodeEntry: View {
    @ObservedObject var flow: PairingFlow
    @State private var entry = ""
    @State private var submitted = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                TextField("", text: $entry)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 1))
                    .foregroundColor(Color.clear)
                    .tint(Color.clear)
                    .opacity(0.011)
                    .focused($focused)
                    // Never disabled, even while the code is checked: disabling the focused field at the sixth digit
                    // took the keyboard down mid-animation, and on an iPad UIKit then crashed rebuilding the
                    // keyboard's shortcut bar. `take` ignores keys while the phase blocks input.
                    .accessibilityLabel(Text("Pairing code"))
                DigitBoxes(digits: flow.digits, phase: flow.phase, focused: focused)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                focused = true
            }
            CodeMessage(digits: flow.digits, phase: flow.phase)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .top)
        }
        .onAppear {
            entry = flow.digits
            focused = true
        }
        .onChange(of: entry) { _, new in
            take(new)
        }
        .onChange(of: flow.digits) { _, new in
            if entry != new { entry = new }
            if new.count < 6 { submitted = false }
            if new.isEmpty && !flow.phase.blocksInput { focused = true }
        }
        .onChange(of: flow.phase) { _, new in
            if !new.blocksInput { focused = true }
        }
    }

    /// Digits only, at most six; a wrong code clears on the next key; the sixth digit submits once.
    private func take(_ raw: String) {
        if flow.phase.blocksInput {
            if raw != flow.digits { entry = flow.digits }
            return
        }
        var typed = raw
        if flow.phase.clearsOnNextKey {
            let old = flow.digits
            if raw.count > old.count && raw.hasPrefix(old) {
                typed = String(raw.dropFirst(old.count))
            } else if raw.count <= old.count {
                typed = ""
            }
            flow.phase = .entering
        }
        var digits = String(typed.filter { $0.isASCII && $0.isNumber })
        if digits.count > 6 { digits = String(digits.prefix(6)) }
        if flow.digits != digits { flow.digits = digits }
        if entry != digits { entry = digits }
        if digits.count == 6 {
            if !submitted {
                submitted = true
                flow.submit(digits)
            }
        } else {
            submitted = false
        }
    }
}

/// One box per digit, a gap after the third; the boxes shrink to fit the narrowest phone.
@MainActor
private struct DigitBoxes: View {
    let digits: String
    let phase: PairPhase
    let focused: Bool

    var body: some View {
        let chars: [Character] = Array(digits)
        return HStack(spacing: 8) {
            ForEach(0..<6, id: \.self) { i in
                DigitBox(text: i < chars.count ? String(chars[i]) : "",
                         current: focused && phase == .entering && i == chars.count,
                         error: phase == .wrong,
                         dim: phase.dimsBoxes)
                if i == 2 {
                    Color.clear.frame(width: 6, height: 1)
                }
            }
        }
        .frame(maxWidth: 360)
    }
}

@MainActor
private struct DigitBox: View {
    let text: String
    let current: Bool
    let error: Bool
    let dim: Bool

    var body: some View {
        let ring: Color = error ? Theme.danger : (current ? Theme.accentInk : Color.clear)
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.input)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ring, lineWidth: 1.5)
            if text.isEmpty {
                if current {
                    Rectangle()
                        .fill(Theme.accentInk)
                        .frame(width: 2, height: 24)
                }
            } else {
                Text(verbatim: text)
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .foregroundColor(Theme.text)
            }
        }
        .frame(minWidth: 34, maxWidth: 48)
        .frame(height: 56)
        .opacity(dim ? 0.55 : 1)
    }
}

/// The line under the boxes (the Mac's texts).
@MainActor
private struct CodeMessage: View {
    let digits: String
    let phase: PairPhase

    var body: some View {
        switch phase {
        case .entering:
            Plain(text: digits.isEmpty ? Text("The code is on the computer, under Settings › Remote › Pair a device.")
                                       : Text("Paste works too. It checks by itself at the sixth digit."))
        case .checking:
            HStack(spacing: 8) {
                Spinner(size: 16)
                Text("Checking with the computer…")
                    .font(.subheadline)
                    .foregroundColor(Theme.text2)
            }
        case .wrong:
            Marked(symbol: "xmark.octagon", text: Text("That code didn’t match. Check the computer and try again."), color: Theme.danger)
        case .tooMany:
            Marked(symbol: "xmark.octagon", text: Text("Too many wrong codes, so the computer withdrew it. Make a new code there."),
                   color: Theme.danger)
        case .expired:
            Marked(symbol: "exclamationmark.triangle", text: Text("This code expired. On the computer, choose New code."), color: Theme.warning)
        case .noComputer:
            Marked(symbol: "exclamationmark.triangle",
                   text: Text("No computer has a pairing window open. On the computer, choose Pair a device."), color: Theme.warning)
        case .failed(let message):
            Marked(symbol: "xmark.octagon", text: Text(verbatim: message), color: Theme.danger)
        case .paired:
            EmptyView()
        }
    }
}

@MainActor
private struct Plain: View {
    let text: Text

    var body: some View {
        text
            .font(.subheadline)
            .foregroundColor(Theme.text2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct Marked: View {
    let symbol: String
    let text: Text
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
            text
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundColor(color)
    }
}

@MainActor
private struct PairedContent: View {
    let device: Device

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            CardIcon("checkmark", bg: Theme.successBg, fg: Theme.success)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(device.name) is paired")
                    .font(.headline)
                    .foregroundColor(Theme.text)
                Text("Its key is saved on this device: \(deviceCode(id: device.id))")
                    .font(.subheadline)
                    .foregroundColor(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The Mac's buttons, full width on a phone (Cancel; Close and Try a new code; Done and Connect now).
@MainActor
private struct SheetButtons: View {
    @ObservedObject var flow: PairingFlow
    let finish: (Device?, Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if case .paired(let d) = flow.phase {
                KitButton("Done", kind: .secondary, height: 48) { finish(d, false) }
                KitButton("Connect now", kind: .primary, height: 48) { finish(d, true) }
            } else if flow.phase.offersNewCode {
                KitButton("Close", kind: .secondary, height: 48) { finish(nil, false) }
                KitButton("Try a new code", kind: .primary, height: 48) { flow.tryNew() }
            } else {
                KitButton("Cancel", kind: .secondary, height: 48) { finish(nil, false) }
            }
        }
        .kitButtonsWide()
    }
}
