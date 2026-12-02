// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import AppKit
import Foundation
import RemoteUI

/// The app's own language: `AppleLanguages` in the app's domain, the same setting as System Settings › General ›
/// Language & Region › Applications. macOS reads it when the app opens, so a new choice shows after `reopen()`.
@MainActor
enum Language {
    private static let key = "AppleLanguages"  // i18n:ok a defaults key

    /// `AppLanguage.system`, or the language set for this app.
    static var choice: String {
        guard let id = Bundle.main.bundleIdentifier,
              let list = UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String],
              let first = list.first
        else { return AppLanguage.system }
        return Bundle.preferredLocalizations(from: AppLanguage.codes, forPreferences: [first]).first ?? AppLanguage.system
    }

    /// Sets the app's language (`AppLanguage.system` removes it, so the Mac's own list applies again).
    static func set(_ code: String) {
        if code == AppLanguage.system {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set([code], forKey: key)
        }
    }

    /// The language the Mac's own list (System Settings › General › Language & Region) gives the app.
    static var system: String {
        let global = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                            kCFPreferencesAnyHost) as? [String] ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: AppLanguage.codes, forPreferences: global).first ?? "en"
    }

    /// The language this run shows.
    static var running: String {
        Bundle.preferredLocalizations(from: AppLanguage.codes, forPreferences: Bundle.main.preferredLocalizations).first ?? "en"
    }

    /// Quits, and opens the app again once this process has gone (a shell waits for its pid, then `open`s the bundle).
    static func reopen() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // i18n:off a shell command
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)]
        // i18n:on
        do {
            try p.run()
        } catch {
            Log.error("can't reopen: \(error)")
            return
        }
        // AppKit won't quit while a sheet is open, and Settings is one: close every sheet first.
        for w in NSApp.windows {
            if let s = w.attachedSheet { w.endSheet(s) }
        }
        NSApp.terminate(nil)
    }
}
