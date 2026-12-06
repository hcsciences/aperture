import Foundation

/// The steps of signing in to a server (OAuth 2.0 authorization code with PKCE).
///
/// 1. `serverInfo(at:)` checks the address is an Aperture server and finds its sign-in pages.
/// 2. The app opens `authorizeURL(...)` in a browser sheet. The person signs in there, with
///    their password, two-step sign-in or passkey, and approves the app.
/// 3. The sheet returns `aperture://oauth?code=…&state=…`; `code(from:expecting:)` checks it.
/// 4. `exchange(...)` trades the code and the PKCE verifier for tokens.
public enum SignIn {
    public static let callbackScheme = "aperture"
    public static let redirectURI = "aperture://oauth"

    public enum Problem: Error, Equatable, Sendable, LocalizedError {
        case notAperture
        case unsupportedVersion
        case canceled
        case stateMismatch
        case missingCode

        public var errorDescription: String? {
            switch self {
            case .notAperture: "That address answered, but it isn't a Tinroll server."
            case .unsupportedVersion: "This server is newer than the app. Update Tinroll from the App Store and try again."
            case .canceled: "Sign-in was canceled."
            case .stateMismatch, .missingCode: "Sign-in didn't finish. Try again."
            }
        }
    }

    public static func serverInfo(at server: URL, session: URLSession = .shared) async throws -> ServerInfo {
        var request = URLRequest(url: server.appending(path: "api/v1/server"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await APIClient.load(request, session: session)
        guard response.statusCode == 200,
            let info = try? JSONCoding.decoder.decode(ServerInfo.self, from: data),
            info.software == "aperture"
        else { throw Problem.notAperture }
        guard info.apiVersion == 1 else { throw Problem.unsupportedVersion }
        return info
    }

    public static func authorizeURL(for info: ServerInfo, pkce: PKCE, deviceName: String) -> URL {
        var parts = URLComponents(url: info.oauth.authorizeURL, resolvingAgainstBaseURL: false)!
        parts.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: info.oauth.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "device_name", value: deviceName),
        ]
        return parts.url!
    }

    /// The code from the browser's answer, after checking it answers this request.
    public static func code(from callback: URL, expecting pkce: PKCE) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard value("state") == pkce.state else { throw Problem.stateMismatch }
        if value("error") == "access_denied" { throw Problem.canceled }
        guard let code = value("code"), !code.isEmpty else { throw Problem.missingCode }
        return code
    }

    public static func exchange(
        code: String, pkce: PKCE, server: URL, info: ServerInfo, session: URLSession = .shared,
        now: Date = .now
    ) async throws -> Credentials {
        let response = try await postToken(
            [
                "grant_type": "authorization_code",
                "client_id": info.oauth.clientID,
                "redirect_uri": redirectURI,
                "code": code,
                "code_verifier": pkce.verifier,
            ], url: info.oauth.tokenURL, session: session)
        return Credentials(
            server: server, accessToken: response.accessToken, refreshToken: response.refreshToken,
            accessExpiresAt: now.addingTimeInterval(TimeInterval(response.expiresIn)),
            userID: response.user.id, username: response.user.username)
    }

    static func refresh(_ credentials: Credentials, session: URLSession, now: Date = .now) async throws -> Credentials {
        do {
            let response = try await postToken(
                ["grant_type": "refresh_token", "refresh_token": credentials.refreshToken],
                url: credentials.server.appending(path: "oauth/token"), session: session)
            var updated = credentials
            updated.accessToken = response.accessToken
            updated.refreshToken = response.refreshToken
            updated.accessExpiresAt = now.addingTimeInterval(TimeInterval(response.expiresIn))
            return updated
        } catch APIError.server(let status, _, _) where status == 400 || status == 401 {
            throw APIError.signedOut
        }
    }

    static func revoke(_ credentials: Credentials, session: URLSession) async {
        var request = URLRequest(url: credentials.server.appending(path: "oauth/revoke"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["token": credentials.refreshToken])
        _ = try? await APIClient.load(request, session: session)
    }

    private static func postToken(_ fields: [String: String], url: URL, session: URLSession) async throws -> TokenResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        let (data, response) = try await APIClient.load(request, session: session)
        guard response.statusCode == 200 else { throw APIClient.error(from: data, status: response.statusCode) }
        guard let token = try? JSONCoding.decoder.decode(TokenResponse.self, from: data) else {
            throw APIError.invalidResponse
        }
        return token
    }
}
