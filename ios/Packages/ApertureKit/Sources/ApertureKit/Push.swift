import CryptoKit
import Foundation
import Security

/// What a push notification says, once decrypted.
///
/// The server encrypts each notification with a key this device made and registered with it
/// (AES-256-GCM), and sends it through HC Sciences' relay to Apple. Apple shows a generic
/// "New activity" unless the notification extension decrypts it first, so neither the relay nor
/// Apple can read who did what.
public struct PushContent: Decodable, Equatable, Sendable {
    public var title: String?
    public var body: String
    /// "like", "comment", "follow", "mention", "message"...: the server's notification type.
    public var kind: String
    public var postID: Int?
    public var conversationID: Int?
    public var username: String?
    /// The app icon's badge: unread activity plus unread conversations.
    public var badge: Int?
    /// Groups notifications in Notification Center: "activity" or "conversation-<id>".
    public var thread: String?

    /// Additional authenticated data the server binds into every notification.
    static let associatedData = Data("tinroll-push-v1".utf8)

    /// Decrypts `sealed` (base64 of nonce, ciphertext and tag) with this device's `key`.
    public static func open(_ sealed: String, key: Data) throws -> PushContent {
        guard let combined = Data(base64Encoded: sealed), key.count == 32 else {
            throw PushError.malformed
        }
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: associatedData)
        return try JSONCoding.decoder.decode(PushContent.self, from: plaintext)
    }

    /// Where tapping the notification should go, as a list of string keys the app stores in the
    /// notification's `userInfo` (which must be property-list values).
    public var userInfo: [String: Any] {
        var info: [String: Any] = ["kind": kind]
        if let postID { info["post_id"] = postID }
        if let conversationID { info["conversation_id"] = conversationID }
        if let username { info["username"] = username }
        return info
    }
}

public enum PushError: Error, Sendable {
    case malformed
}

/// Which of Apple's push services a build talks to: debug builds get development tokens.
public enum PushEnvironment: String, Sendable {
    case production, sandbox
}

/// The key this device made for push notifications. It lives in a Keychain group shared with
/// the notification extension (which decrypts with it), readable after the first unlock, on
/// this device only.
public struct PushKeyStore: Sendable {
    /// The shared Keychain group, `<team>.com.hcsciences.tinroll.shared`. nil uses the app's own
    /// (tests on the Mac).
    private let accessGroup: String?
    private let service = "com.hcsciences.tinroll.push"
    private let account = "key"

    public static let sharedGroup = "HRZ5TR595Y.com.hcsciences.tinroll.shared"

    public init(accessGroup: String? = PushKeyStore.sharedGroup) {
        self.accessGroup = accessGroup
    }

    private var query: [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
        return q
    }

    public func load() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// The stored key, or a new random one saved for next time.
    public func loadOrCreate() throws -> Data {
        if let key = load() { return key }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var add = query
        add[kSecValueData as String] = key
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainCredentialStore.KeychainError(status: status) }
        return key
    }

    /// Forgets the key, so the next sign-in makes a new one.
    public func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
