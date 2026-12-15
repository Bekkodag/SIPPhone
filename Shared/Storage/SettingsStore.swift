// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP keeps settings in microsip.ini (settings.cpp). Here: UserDefaults (JSON)
// for non-secret values, Keychain for the SIP password.

import Foundation
import Security

enum SettingsStore {
    private static let accountKey = "sipphone.account"
    private static let settingsKey = "sipphone.settings"
    private static let keychainService = "SIPPhone.SIPAccount"

    private static let accountsKey = "sipphone.accounts"
    private static let defaultAccountKey = "sipphone.defaultAccount"

    /// All accounts. The first version stored a single account under "sipphone.account"
    /// with the password in Keychain entry "password": that is migrated here.
    static func loadAccounts() -> [SIPAccount] {
        var list: [SIPAccount] = []
        if let d = UserDefaults.standard.data(forKey: accountsKey),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] {
            for item in arr {
                guard let one = try? JSONSerialization.data(withJSONObject: item),
                      let a = decodeLenient(SIPAccount.self, from: one, defaults: SIPAccount()) else { continue }
                list.append(a)
            }
        } else if let d = UserDefaults.standard.data(forKey: accountKey),
                  var a = decodeLenient(SIPAccount.self, from: d, defaults: SIPAccount()) {
            a.id = UUID().uuidString
            a.password = Keychain.read(service: keychainService, account: "password") ?? ""
            list = [a]
            saveAccounts(list)
            UserDefaults.standard.set(a.id, forKey: defaultAccountKey)
            Keychain.write(service: keychainService, account: "password", value: "")
            UserDefaults.standard.removeObject(forKey: accountKey)
        }
        for i in list.indices {
            list[i].password = Keychain.read(service: keychainService, account: list[i].id) ?? ""
            list[i].amiSecret = Keychain.read(service: keychainService, account: list[i].id + ".ami") ?? ""
        }
        return list
    }

    static func saveAccounts(_ list: [SIPAccount]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: accountsKey) }
        for a in list {
            Keychain.write(service: keychainService, account: a.id, value: a.password)
            Keychain.write(service: keychainService, account: a.id + ".ami", value: a.amiSecret)
        }
    }

    static func deletePassword(accountId: String) {
        Keychain.write(service: keychainService, account: accountId, value: "")
        Keychain.write(service: keychainService, account: accountId + ".ami", value: "")
    }

    static var defaultAccountId: String? {
        get { UserDefaults.standard.string(forKey: defaultAccountKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultAccountKey) }
    }

    static func loadSettings() -> AppSettings {
        guard let d = UserDefaults.standard.data(forKey: settingsKey) else { return AppSettings() }
        var s = decodeLenient(AppSettings.self, from: d, defaults: AppSettings()) ?? AppSettings()
        if s.videoBitrate == 768 { s.videoBitrate = 1536 } // old default (1.1.0) was too low
        return s
    }

    static func saveSettings(_ s: AppSettings) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: settingsKey) }
    }
}

enum Keychain {
    static func read(service: String, account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(service: String, account: String, value: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // Readable after first unlock so a VoIP push can re-register while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
