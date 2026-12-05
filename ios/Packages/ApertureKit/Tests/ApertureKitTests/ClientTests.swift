import Foundation
import Testing

@testable import ApertureKit

/// Answers requests from a closure instead of the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var request = request
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            request.httpBody = data
        }
        Self.seen.append(request)
        let (status, body) = Self.handler?(request) ?? (500, "")
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }
}

@Suite(.serialized) struct ClientTests {
    let server = URL(string: "https://photos.example.org")!

    func credentials(fresh: Bool) -> Credentials {
        Credentials(
            server: server, accessToken: "apa_old", refreshToken: "apr_old",
            accessExpiresAt: fresh ? .now.addingTimeInterval(3000) : .now.addingTimeInterval(-10),
            userID: 1, username: "maya")
    }

    let tokenJSON = #"{"access_token":"apa_new","refresh_token":"apr_new","token_type":"Bearer","expires_in":3600,"user":{"id":1,"name":"Maya","username":"maya","account_type":"creator","is_private":false,"is_verified":false,"avatar_url":null}}"#
    let meJSON = #"{"id":1,"name":"Maya","username":"maya","account_type":"creator","is_private":false,"is_verified":false,"followers_count":1,"following_count":2,"posts_count":3}"#

    @Test func refreshesWhenTheServerSaysTheTokenLapsed() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { request in
            switch (request.url!.path, request.value(forHTTPHeaderField: "Authorization")) {
            case ("/oauth/token", _): (200, tokenJSON)
            case ("/api/v1/me", "Bearer apa_new"): (200, meJSON)
            default: (401, #"{"error":{"code":"unauthorized"}}"#)
            }
        }
        let store = MemoryCredentialStore(credentials(fresh: true))
        let client = APIClient(credentials: credentials(fresh: true), store: store, session: StubProtocol.session)
        let me: UserProfile = try await client.send(APIRequest(.get, "/me"))
        #expect(me.username == "maya")
        #expect(store.load()?.refreshToken == "apr_new")
        let tokenRequest = try #require(StubProtocol.seen.first { $0.url!.path == "/oauth/token" })
        let body = try JSONSerialization.jsonObject(with: tokenRequest.httpBody ?? Data()) as? [String: String]
        #expect(body?["refresh_token"] == "apr_old")
    }

    @Test func staleTokenIsRefreshedOnceForManyRequests() async throws {
        StubProtocol.seen = []
        StubProtocol.handler = { request in
            request.url!.path == "/oauth/token" ? (200, tokenJSON) : (200, meJSON)
        }
        let client = APIClient(credentials: credentials(fresh: false), store: MemoryCredentialStore(), session: StubProtocol.session)
        try await withThrowingTaskGroup(of: UserProfile.self) { group in
            for _ in 0..<5 { group.addTask { try await client.send(APIRequest(.get, "/me")) } }
            for try await _ in group {}
        }
        #expect(StubProtocol.seen.filter { $0.url!.path == "/oauth/token" }.count == 1)
    }

    @Test func refusedRefreshSignsOutAndForgetsTokens() async throws {
        StubProtocol.handler = { request in
            request.url!.path == "/oauth/token" ? (400, #"{"error":"invalid_grant"}"#) : (401, "{}")
        }
        let store = MemoryCredentialStore(credentials(fresh: false))
        let client = APIClient(credentials: credentials(fresh: false), store: store, session: StubProtocol.session)
        await #expect(throws: APIError.signedOut) {
            let _: UserProfile = try await client.send(APIRequest(.get, "/me"))
        }
        #expect(store.load() == nil)
    }

    @Test func imagesOnOtherHostsGetNoToken() async throws {
        let client = APIClient(credentials: credentials(fresh: true), store: MemoryCredentialStore(), session: StubProtocol.session)
        let own = try await client.authorizedRequest(for: server.appending(path: "media/u/1/a.jpg"))
        #expect(own.value(forHTTPHeaderField: "Authorization") == "Bearer apa_old")
        let other = try await client.authorizedRequest(for: URL(string: "https://cdn.example.com/a.jpg")!)
        #expect(other.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func demoPostsFromUploads() async throws {
        let demo = DemoService()
        let media = try await demo.upload(Data([0xFF, 0xD8]), filename: "a.jpg", mimeType: "image/jpeg")
        let past = Date.now.addingTimeInterval(-400 * 86_400)
        let post = try await demo.createPost(PostDraft(mediaIDs: [media.id], caption: "Old one #family", displayAt: past))
        #expect(post.isBackdated)
        let mine = try await demo.posts(of: "maya", cursor: nil).data
        #expect(mine.contains { $0.id == post.id })
        let tagged = try await demo.hashtag("family", cursor: nil)
        #expect(tagged.data.contains { $0.id == post.id })
    }
}
