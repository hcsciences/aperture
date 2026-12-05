import Foundation

public enum APIError: Error, Equatable, Sendable, LocalizedError {
    /// The server refused the request; `message` is its explanation.
    case server(status: Int, code: String?, message: String?)
    /// The sign-in was revoked or expired; the app returns to the welcome screen.
    case signedOut
    case invalidResponse
    case offline(String)

    public var errorDescription: String? {
        switch self {
        case .server(let status, _, let message):
            if let message, !message.isEmpty { return message }
            switch status {
            case 404: return "That isn't here anymore, or you can't see it."
            case 413: return "That file is too big."
            case 429: return "Too many tries. Wait a moment and try again."
            case 500...: return "The server had a problem. Try again in a moment."
            default: return "The server couldn't do that (error \(status))."
            }
        case .signedOut:
            return "You were signed out. Sign in again to continue."
        case .invalidResponse:
            return "The server sent something the app didn't understand."
        case .offline(let detail):
            return "Couldn't reach your server. \(detail)"
        }
    }

    public var status: Int? {
        if case .server(let status, _, _) = self { status } else { nil }
    }
}

/// One request to the REST API at `<server>/api/v1`.
public struct APIRequest: Sendable {
    public enum Method: String, Sendable { case get = "GET", post = "POST", patch = "PATCH", put = "PUT", delete = "DELETE" }

    public enum Body: Sendable {
        case none
        case json(Data)
        case multipart(Data, boundary: String)
    }

    public var method: Method
    public var path: String
    public var query: [URLQueryItem]
    public var body: Body

    public init(_ method: Method = .get, _ path: String, query: [URLQueryItem] = [], body: Body = .none) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }

    /// A JSON body from a dictionary of plain values (strings, numbers, booleans, arrays, nil).
    public static func json(_ method: Method, _ path: String, _ fields: [String: Any?]) -> APIRequest {
        let clean = fields.compactMapValues { $0 }
        let data = (try? JSONSerialization.data(withJSONObject: clean)) ?? Data("{}".utf8)
        return APIRequest(method, path, body: .json(data))
    }
}

/// Talks to one server as one signed-in device.
///
/// The access token lasts an hour; the client refreshes it before it lapses and again if the
/// server says it's no longer valid. Refreshes are shared: ten requests that find the token stale
/// cause one refresh. When the refresh token is refused the stored credentials are cleared and
/// every call fails with `.signedOut`.
public actor APIClient {
    public private(set) var credentials: Credentials?
    private let store: CredentialStore
    private let session: URLSession
    private var refreshing: Task<Credentials, Error>?

    public init(credentials: Credentials, store: CredentialStore, session: URLSession = .shared) {
        self.credentials = credentials
        self.store = store
        self.session = session
    }

    public var server: URL? { credentials?.server }

    // MARK: Requests

    public func send<T: Decodable & Sendable>(_ request: APIRequest, as type: T.Type = T.self) async throws -> T {
        let data = try await perform(request)
        do {
            return try JSONCoding.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    public func sendIgnoringResult(_ request: APIRequest) async throws {
        _ = try await perform(request)
    }

    private func perform(_ request: APIRequest) async throws -> Data {
        var token = try await validAccessToken()
        var (data, response) = try await transmit(request, token: token)
        if response.statusCode == 401 {
            token = try await refresh(force: true).accessToken
            (data, response) = try await transmit(request, token: token)
        }
        if response.statusCode == 401 { throw signOutLocally() }
        guard (200..<300).contains(response.statusCode) else {
            throw Self.error(from: data, status: response.statusCode)
        }
        return data
    }

    private func transmit(_ request: APIRequest, token: String) async throws -> (Data, HTTPURLResponse) {
        guard let server = credentials?.server else { throw APIError.signedOut }
        var parts = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        parts.path = "/api/v1" + request.path
        if !request.query.isEmpty { parts.queryItems = request.query }
        var urlRequest = URLRequest(url: parts.url!)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        switch request.body {
        case .none: break
        case .json(let data):
            urlRequest.httpBody = data
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        case .multipart(let data, let boundary):
            urlRequest.httpBody = data
            urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            urlRequest.timeoutInterval = 300
        }
        return try await Self.load(urlRequest, session: session)
    }

    /// A request for a file on this server (a photo or avatar), carrying the token. URLs on any
    /// other host get no token: it must never leave the server it belongs to.
    public func authorizedRequest(for url: URL) async throws -> URLRequest {
        var request = URLRequest(url: url)
        guard let server = credentials?.server, Self.sameOrigin(url, server) else { return request }
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased()
            && (a.port ?? defaultPort(a)) == (b.port ?? defaultPort(b))
    }

    private static func defaultPort(_ url: URL) -> Int { url.scheme == "http" ? 80 : 443 }

    // MARK: Tokens

    private func validAccessToken() async throws -> String {
        guard let credentials else { throw APIError.signedOut }
        if credentials.accessTokenIsFresh() { return credentials.accessToken }
        return try await refresh(force: false).accessToken
    }

    private func refresh(force: Bool) async throws -> Credentials {
        if let refreshing { return try await refreshing.value }
        guard let current = credentials else { throw APIError.signedOut }
        if !force, current.accessTokenIsFresh() { return current }

        let task = Task { [session] in
            try await SignIn.refresh(current, session: session)
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            let updated = try await task.value
            credentials = updated
            try? store.save(updated)
            return updated
        } catch APIError.signedOut {
            throw signOutLocally()
        }
    }

    private func signOutLocally() -> APIError {
        credentials = nil
        store.clear()
        return .signedOut
    }

    /// Signs this device out on the server, then forgets the tokens.
    public func signOut() async {
        if let credentials {
            await SignIn.revoke(credentials, session: session)
        }
        _ = signOutLocally()
    }

    // MARK: Shared helpers

    static func load(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            return (data, http)
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw APIError.offline(error.localizedDescription)
        }
    }

    static func error(from data: Data, status: Int) -> APIError {
        struct Body: Decodable {
            struct Detail: Decodable { var code: String?; var message: String? }
            var error: Detail?
        }
        struct OAuthBody: Decodable { var error: String }
        if let body = try? JSONDecoder().decode(Body.self, from: data), let detail = body.error {
            return .server(status: status, code: detail.code, message: detail.message)
        }
        if let body = try? JSONDecoder().decode(OAuthBody.self, from: data) {
            return .server(status: status, code: body.error, message: nil)
        }
        return .server(status: status, code: nil, message: nil)
    }
}
