import Foundation
import Security

enum SavedLink {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "sidepanel-viewer",
        kSecAttrAccount as String: "last-session"
    ]

    static func load() -> ConnectionLink? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
        return try? ConnectionLink(text)
    }

    static func store(_ link: ConnectionLink) {
        let values: [String: Any] = [
            kSecValueData as String: Data(link.urlString.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        if SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }
}
