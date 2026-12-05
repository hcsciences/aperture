import CryptoKit
import Foundation

/// Proof Key for Code Exchange (RFC 7636): the app makes a secret, sends only its hash with the
/// sign-in request, and proves it holds the secret when it collects the tokens. A code caught on
/// the way back to the app is useless without it.
public struct PKCE: Sendable {
    public let verifier: String
    public let challenge: String
    /// Ties the browser's answer to this request.
    public let state: String

    public init() {
        self.init(verifier: Self.randomString(bytes: 48), state: Self.randomString(bytes: 16))
    }

    init(verifier: String, state: String) {
        self.verifier = verifier
        self.challenge = Self.challenge(for: verifier)
        self.state = state
    }

    public static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    static func randomString(bytes count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64URLEncodedString()
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
