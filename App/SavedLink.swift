import Foundation
import Security

enum SavedLink {
    static func load() -> ConnectionLink? {
        guard let data = ViewerKeychain.load("last-session"), let text = String(data: data, encoding: .utf8) else { return nil }
        return try? ConnectionLink(text)
    }

    static func store(_ link: ConnectionLink) {
        ViewerKeychain.store(Data(link.urlString.utf8), account: "last-session")
    }

    static func remove() { ViewerKeychain.remove("last-session") }
}

enum SavedHost {
    static func load() -> PairedHost? {
        guard let data = ViewerKeychain.load("paired-host") else { return nil }
        return try? JSONDecoder().decode(PairedHost.self, from: data)
    }

    @discardableResult
    static func store(_ host: PairedHost) -> Bool {
        guard let data = try? JSONEncoder().encode(host) else { return false }
        return ViewerKeychain.store(data, account: "paired-host")
    }

    static func remove() { ViewerKeychain.remove("paired-host") }
}

private enum ViewerKeychain {
    static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "sidepanel-viewer", kSecAttrAccount as String: account]
    }

    static func load(_ account: String) -> Data? {
        var lookup = query(account)
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func store(_ data: Data, account: String) -> Bool {
        let key = query(account)
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func remove(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}
