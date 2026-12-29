import Foundation
import Security

struct Trust: Codable, Equatable {
    let address: String
    let key: Data

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier! + ".pairing",
            kSecAttrAccount as String: "peer"
        ]
    }

    static func load() throws -> Trust? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.keychain }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.key.count == 32, LAN.isPrivate(value.address) else { throw Failure.keychain }
        return value
    }

    func save() throws {
        var q = Self.query
        q[kSecValueData as String] = try JSONEncoder().encode(self)
        #if os(iOS)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw Failure.keychain }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain }
    }

    private enum Failure: Error { case keychain }
}

struct PairingStore {
    let load: () throws -> Trust?
    let save: (Trust) throws -> Void
    let remove: () throws -> Void

    static let keychain = PairingStore(load: Trust.load, save: { try $0.save() }, remove: Trust.remove)
}
