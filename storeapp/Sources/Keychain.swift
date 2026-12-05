//
//  Keychain.swift
//  AltContainer integrated store
//
//  Minimal generic-password keychain wrapper used for the Apple ID
//  credentials, the developer session, the signing certificate and the
//  anisette identity (mirroring what AltStore keeps in its keychain).
//

import Foundation
import Security

enum Keychain {
    private static let service = "com.altcontainer.store"

    /// Stores data, returning the SecItemAdd status. Until 9.1.0 the
    /// result was discarded, so a failed save (e.g. of the signing
    /// certificate) looked exactly like success and only surfaced
    /// later as "no certificate" on the host side.
    @discardableResult
    static func set(_ data: Data, forKey key: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    static func data(forKey key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }

    static func setString(_ string: String, forKey key: String) {
        set(Data(string.utf8), forKey: key)
    }

    static func string(forKey key: String) -> String? {
        data(forKey: key).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func remove(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
