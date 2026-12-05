import Foundation
import Security

/// What the app keeps after signing in: the server, the tokens and who is signed in.
public struct Credentials: Codable, Equatable, Sendable {
    public var server: URL
    public var accessToken: String
    public var refreshToken: String
    public var accessExpiresAt: Date
    public var userID: Int
    public var username: String

    public init(
        server: URL, accessToken: String, refreshToken: String, accessExpiresAt: Date,
        userID: Int, username: String
    ) {
        self.server = server
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.accessExpiresAt = accessExpiresAt
        self.userID = userID
        self.username = username
    }

    /// Refresh a minute early, so a request never leaves with a token about to lapse.
    public func accessTokenIsFresh(now: Date = .now) -> Bool {
        accessExpiresAt.timeIntervalSince(now) > 60
    }
}

public protocol CredentialStore: Sendable {
    func load() -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear()
}

/// The Keychain, readable only on this device after its first unlock: never synced to iCloud
/// and never restored onto another phone.
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    private let account = "credentials"

    public init(service: String = "com.hcsciences.aperture") {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func load() -> Credentials? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data
        else { return nil }
        return try? JSONCoding.decoder.decode(Credentials.self, from: data)
    }

    public func save(_ credentials: Credentials) throws {
        let data = try JSONCoding.encoder.encode(credentials)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add.merge(update) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func clear() {
        SecItemDelete(query as CFDictionary)
    }

    public struct KeychainError: Error, Sendable {
        public let status: OSStatus
    }
}

/// For tests and previews.
public final class MemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Credentials?

    public init(_ credentials: Credentials? = nil) {
        stored = credentials
    }

    public func load() -> Credentials? {
        lock.withLock { stored }
    }

    public func save(_ credentials: Credentials) throws {
        lock.withLock { stored = credentials }
    }

    public func clear() {
        lock.withLock { stored = nil }
    }
}
