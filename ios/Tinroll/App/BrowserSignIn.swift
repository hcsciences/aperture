import ApertureKit
import AuthenticationServices
import SwiftUI
import UIKit

/// Signing in on the server's own page, in an ephemeral browser session (nothing stays in
/// Safari), then trading the one-time code for this phone's tokens. Used by the welcome screen,
/// and to confirm it's really you before deleting your account.
@MainActor
enum BrowserSignIn {
    /// The new credentials, or nil if the person closed the sheet or declined.
    static func run(server: URL, info: ServerInfo, using session: WebAuthenticationSession) async throws -> Credentials? {
        let pkce = PKCE()
        let authorize = SignIn.authorizeURL(for: info, pkce: pkce, deviceName: UIDevice.current.name)
        do {
            let callback = try await session.authenticate(
                using: authorize, callbackURLScheme: SignIn.callbackScheme,
                preferredBrowserSession: .ephemeral)
            let code = try SignIn.code(from: callback, expecting: pkce)
            return try await SignIn.exchange(code: code, pkce: pkce, server: server, info: info)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return nil
        } catch SignIn.Problem.canceled {
            return nil
        }
    }
}
