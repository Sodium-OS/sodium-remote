// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import RemoteCore
import UIKit

/// The on-screen keyboard's target: an invisible text view whose text goes to the computer as the protocol's IME
/// events (`imePreedit` while composing, `imeCommit` when committed), so Chinese, Japanese and Korean keyboards work
/// as they do on the phone, and Backspace and Return go as keys. It keeps no text: each commit empties it.
///
/// A hardware keyboard's keys go as HID usages, as pressed (`HardwareKeys`), whether this view has the keyboard or not.
final class KeyField: UITextView, UITextViewDelegate {
    var send: (InputEvent) -> Void = { _ in }
    private var composing = false

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1), textContainer: nil)
        delegate = self
        // What's typed goes to the computer as typed.
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        keyboardType = .default
        returnKeyType = .default
        isScrollEnabled = false
        backgroundColor = .clear
        textColor = .clear
        tintColor = .clear
        // No undo and paste bar over the stream.
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not from a storyboard")
    }

    func textViewDidChange(_ tv: UITextView) {
        if let r = markedTextRange, let t = text(in: r) {
            // The caret within the marked text, in characters (code points), as the protocol counts.
            let caret = selectedTextRange.map { offset(from: r.start, to: $0.start) } ?? t.utf16.count
            let prefix = String(t.utf16.prefix(max(0, min(caret, t.utf16.count)))) ?? t
            composing = !t.isEmpty
            send(.imePreedit(text: t, cursor: Int32(prefix.unicodeScalars.count)))
            return
        }
        let committed = text ?? ""
        if composing && committed.isEmpty {
            // The composition was cancelled.
            send(.imePreedit(text: "", cursor: -1))
        }
        composing = false
        if !committed.isEmpty {
            imeCommitChunks(text: committed).forEach(send)
            text = ""
        }
    }

    func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
        if t == "\n" && markedTextRange == nil {
            tap(HardwareKeys.enter)
            return false
        }
        return true
    }

    override func deleteBackward() {
        if (text ?? "").isEmpty {
            tap(HardwareKeys.backspace)
            return
        }
        super.deleteBackward()
    }

    private func tap(_ usage: UInt16) {
        send(.key(usage: usage, down: true))
        send(.key(usage: usage, down: false))
    }

    // A hardware keyboard while the on-screen keyboard is up: keys, not text.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: true, send: send)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: false, send: send)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = HardwareKeys.handle(presses, down: false, send: send)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }
}

/// A hardware keyboard: UIKit names each key by its USB HID usage already (`UIKey.keyCode`), which is what the
/// protocol sends, so the computer applies its own layout, as with the Mac's keys.
enum HardwareKeys {
    static let enter: UInt16 = 0x28
    static let backspace: UInt16 = 0x2A

    /// Sends the presses that are keys; returns the others (for UIKit).
    static func handle(_ presses: Set<UIPress>, down: Bool, send: (InputEvent) -> Void) -> Set<UIPress> {
        var rest = Set<UIPress>()
        for p in presses {
            guard let k = p.key, k.keyCode.rawValue > 0, k.keyCode.rawValue <= 0xFFFF else {
                rest.insert(p)
                continue
            }
            send(.key(usage: UInt16(k.keyCode.rawValue), down: down))
        }
        return rest
    }
}
