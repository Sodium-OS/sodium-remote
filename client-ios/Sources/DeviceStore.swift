// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
import Foundation
import RemoteCore
import Security

/// The core's storage (session-api §2) on iOS: `device.key` (this device's Ed25519 key) in the Keychain, for this
/// device only and readable after the first unlock; everything else (`paired.json`) as files in
/// Application Support/<bundle ID>, kept out of backups: a backup restored on another phone has no key, so the
/// pairings would be useless there.
///
/// As on the Mac (KeychainStore), a key that can't be read is never replaced: `save` refuses until a read works, so
/// a locked or damaged Keychain can't silently become a new identity that every computer has to pair again.
final class DeviceStore: KeyStore, @unchecked Sendable {
    let directory: URL
    private let lock = NSLock()
    private var unreadable: Set<String> = []

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        var dir = base.appendingPathComponent(AppIdentity.dataFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        directory = dir
    }

    private func inKeychain(_ name: String) -> Bool {
        name.hasSuffix(".key")
    }

    private func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppIdentity.bundleID,
            kSecAttrAccount as String: name,
        ]
    }

    private func setUnreadable(_ name: String, _ on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if on { unreadable.insert(name) } else { unreadable.remove(name) }
    }

    private func isUnreadable(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unreadable.contains(name)
    }

    func load(name: String) -> Data? {
        guard inKeychain(name) else {
            return FileManager.default.contents(atPath: directory.appendingPathComponent(name).path)
        }
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecSuccess, let d = out as? Data {
            setUnreadable(name, false)
            return d
        }
        if st == errSecItemNotFound {
            setUnreadable(name, false)
            return nil
        }
        Log.error("Keychain read of \(name): OSStatus \(st)")
        setUnreadable(name, true)
        return nil
    }

    func save(name: String, data: Data) -> Bool {
        if inKeychain(name) {
            if isUnreadable(name) {
                Log.error("Keychain write of \(name) refused: the existing item could not be read")
                return false
            }
            let q = query(name)
            var st = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if st == errSecItemNotFound {
                var add = q
                add[kSecValueData as String] = data
                add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                st = SecItemAdd(add as CFDictionary, nil)
            }
            if st != errSecSuccess { Log.error("Keychain write of \(name): OSStatus \(st)") }
            return st == errSecSuccess
        }
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            Log.error("writing \(url.path): \(error)")
            return false
        }
    }

    func remove(name: String) {
        if inKeychain(name) {
            SecItemDelete(query(name) as CFDictionary)
        } else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
