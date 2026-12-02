// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation

/// The app's own language. The choice is `AppleLanguages` in the app's domain, the same setting as iOS Settings ›
/// Sodium Remote › Language, so the app opens in it from then on. A choice made while the app runs shows at once:
/// SwiftUI's text follows `locale` (RemoteApp, the stream's cards), and the strings the code looks up with
/// `String(localized:)` come from the chosen language's .lproj, through `Bundle.main` (whose class becomes
/// `LanguageBundle` at the first change).
enum Language {
    /// Follow the language iOS gives the app.
    static let system = "system"  // i18n:ok a choice's id
    /// The app's languages, by the names of its localizations (Info.plist's CFBundleLocalizations), in the order the
    /// lists show them.
    static let codes = ["en", "en-GB", "en-AU", "zh-Hans", "zh-Hant", "ja", "ko", "es", "fr", "de"]  // i18n:ok language codes

    private static let key = "AppleLanguages"  // i18n:ok a defaults key
    private static let askedKey = "RemoteLanguageAsked"  // i18n:ok a defaults key

    /// A language's name in itself, the same in every language, so a person finds their own.
    static func endonym(_ code: String) -> String {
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

    /// The list set for this app alone, here or in iOS Settings: nil when the app follows the system.
    private static var appList: [String]? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String]
    }

    /// `system`, or the language set for this app (one of `codes`).
    static var choice: String {
        guard let first = appList?.first else { return system }
        return Bundle.preferredLocalizations(from: codes, forPreferences: [first]).first ?? system
    }

    /// Whether a language is set for this app already (iOS Settings › Sodium Remote › Language sets the same).
    static var isSet: Bool {
        !(appList ?? []).isEmpty
    }

    /// The language iOS gives apps that follow it (Settings › General › Language & Region), as one of `codes`.
    static var systemLanguage: String {
        let global = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                            kCFPreferencesAnyHost) as? [String] ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: codes, forPreferences: global).first ?? "en"
    }

    /// The language a choice shows: the system's for `system`.
    static func effective(_ choice: String) -> String {
        choice == system ? systemLanguage : choice
    }

    /// Whether the first launch's question has been answered (or a language was set before it was asked).
    static var asked: Bool {
        get { UserDefaults.standard.bool(forKey: askedKey) }
        set { UserDefaults.standard.set(newValue, forKey: askedKey) }
    }

    /// What SwiftUI's text uses: the system's until the language changes in this run, then the new language.
    private(set) static var locale = Locale.autoupdatingCurrent

    /// Sets the app's language (`system` removes it, so the system's list applies again) and shows it at once.
    static func set(_ code: String) {
        if code == system {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set([code], forKey: key)
        }
        let shown = effective(code)
        locale = Locale(identifier: shown)
        if !(Bundle.main is LanguageBundle) {
            _ = object_setClass(Bundle.main, LanguageBundle.self)
        }
        LanguageBundle.chosen = Bundle.main.path(forResource: shown, ofType: "lproj").flatMap { Bundle(path: $0) }
    }
}

/// `Bundle.main` once the language changes in a run: strings come from the chosen language's .lproj (a bundle of its
/// own, so the lookup finds its Localizable.strings), and everything else from the app as before.
private final class LanguageBundle: Bundle {
    private static let lock = NSLock()
    private static var current: Bundle?

    static var chosen: Bundle? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
        set {
            lock.lock()
            current = newValue
            lock.unlock()
        }
    }

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let b = LanguageBundle.chosen {
            return b.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}
