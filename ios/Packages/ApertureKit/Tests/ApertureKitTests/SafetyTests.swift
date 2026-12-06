import Foundation
import Testing
@testable import ApertureKit

@Suite struct SafetyTests {
    @Test func reportSubjectsUseTheServersNames() {
        #expect(ReportSubject.post(3).type == "post")
        #expect(ReportSubject.user(9).noun == "account")
        #expect(ReportSubject.message(4).id == 4)
        #expect(ReportReason.selfHarm.rawValue == "self_harm")
        #expect(ReportReason.allCases.count == 10)
    }

    @Test func recentSignInErrorIsRecognized() {
        #expect(APIError.server(status: 403, code: "recent_sign_in_required", message: nil).needsRecentSignIn)
        #expect(!APIError.server(status: 403, code: "forbidden", message: nil).needsRecentSignIn)
    }

    @Test func blockingInTheDemoHidesThePersonEverywhere() async throws {
        let demo = DemoService()
        #expect(try await demo.feed(cursor: nil).data.contains { $0.author.username == "theo.lens" })
        try await demo.setBlocked(true, username: "theo.lens")

        #expect(try await !demo.feed(cursor: nil).data.contains { $0.author.username == "theo.lens" })
        #expect(try await !demo.storyTray().contains { $0.user.username == "theo.lens" })
        #expect(try await demo.search("theo").users.isEmpty)
        #expect(try await demo.user("theo.lens").relationship?.blocking == true)
        #expect(try await demo.blockedAccounts().map(\.username) == ["theo.lens"])

        try await demo.setBlocked(false, username: "theo.lens")
        #expect(try await demo.blockedAccounts().isEmpty)
    }

    @Test func demoDeletionNeedsTheUsername() async throws {
        let demo = DemoService()
        await #expect(throws: APIError.self) { try await demo.deleteAccount(confirm: "nope") }
        try await demo.deleteAccount(confirm: "Maya ")
    }
}
