// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import Security

/// What the app remembers besides the core's own files: the server (its address and pinned CA in the preferences,
/// its enrolment token in the Keychain, as on the Mac), how touch drives the pointer, each computer's joystick and game
/// mode, and what ⌘ does on a PC.
final class Prefs {
    struct Server: Equatable {
        var url: String
        var caPem: String
        var token: String
    }

    private let defaults = UserDefaults.standard

    var server: Server? {
        get {
            guard let url = defaults.string(forKey: "RemoteServerURL"), !url.isEmpty else { return nil }
            return Server(url: url, caPem: defaults.string(forKey: "RemoteServerCA") ?? "", token: Prefs.token() ?? "")
        }
        set {
            defaults.set(newValue?.url, forKey: "RemoteServerURL")
            defaults.set(newValue?.caPem, forKey: "RemoteServerCA")
            Prefs.setToken(newValue?.token)
        }
    }

    var touchMode: TouchInput.Mode {
        get { TouchInput.Mode(rawValue: defaults.string(forKey: "RemoteTouchMode") ?? "") ?? .trackpad }
        set { defaults.set(newValue.rawValue, forKey: "RemoteTouchMode") }
    }

    /// The joystick for one computer: none (the default, so office use sees nothing) or the keys it holds.
    func joystick(host: String) -> JoystickView.Keys? {
        defaults.string(forKey: "RemoteJoystick.\(host)").flatMap(JoystickView.Keys.init(rawValue:))
    }

    func setJoystick(_ keys: JoystickView.Keys?, host: String) {
        defaults.set(keys?.rawValue, forKey: "RemoteJoystick.\(host)")
    }

    /// Game mode in Settings (ServerSheet's switch, the same key): for a computer with no choice of its own. Off unless
    /// turned on.
    static let gameModeKey = "RemoteGameMode"

    /// Game mode for one computer (`Msg.gameMode`): its own choice from the stream menu, or Settings' game mode.
    func gameMode(host: String) -> Bool {
        defaults.object(forKey: "RemoteGameMode.\(host)") as? Bool ?? defaults.bool(forKey: Prefs.gameModeKey)
    }

    func setGameMode(_ on: Bool, host: String) {
        defaults.set(on, forKey: "RemoteGameMode.\(host)")
    }

    /// A hardware keyboard on a Windows or Linux computer: true for the Mac's key table (⌘ acts as Ctrl, as on the
    /// Mac app's "Mac keys"), false to pass every key through as pressed ("PC keys").
    var macKeys: Bool {
        get { defaults.object(forKey: "RemoteMacKeys") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "RemoteMacKeys") }
    }

    // MARK: The token in the Keychain

    private static var tokenQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppIdentity.bundleID,
            kSecAttrAccount as String: "server-token",
        ]
    }

    private static func token() -> String? {
        var q = tokenQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// nil or empty: no token (the item is deleted).
    private static func setToken(_ token: String?) {
        guard let token = token, !token.isEmpty, let data = token.data(using: .utf8) else {
            SecItemDelete(tokenQuery as CFDictionary)
            return
        }
        var st = SecItemUpdate(tokenQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if st == errSecItemNotFound {
            var add = tokenQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            st = SecItemAdd(add as CFDictionary, nil)
        }
        if st != errSecSuccess { Log.error("Keychain write of the server token: OSStatus \(st)") }
    }
}
