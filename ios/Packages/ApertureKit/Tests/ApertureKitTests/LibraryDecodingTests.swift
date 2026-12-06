import Foundation
import Testing

@testable import ApertureKit

/// Real responses from a dev server, for the endpoints behind saved posts, the calendar,
/// places, story viewers and the relationship menu.
struct LibraryDecodingTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func relationshipSaysWhetherTheyreAFavorite() throws {
        let profile = try JSONCoding.decoder.decode(UserProfile.self, from: fixture("user"))
        #expect(profile.relationship?.isFavorite == false)
        #expect(profile.relationship?.followStatus == "following")
    }

    @Test func collectionsCountTheirPosts() throws {
        let list = try JSONCoding.decoder.decode(DataList<PostCollection>.self, from: fixture("collections"))
        #expect(list.data.first?.name == "Lisbon")
        #expect(list.data.first?.postsCount == 0)
    }

    @Test func storyViewers() throws {
        let list = try JSONCoding.decoder.decode(DataList<StoryViewing>.self, from: fixture("story-viewers"))
        #expect(list.data.first?.user.username == "theo.lens")
        #expect(list.data.first?.reaction == nil)
    }

    @Test func calendarMixesPostsAndStories() throws {
        let calendar = try JSONCoding.decoder.decode(ContentCalendar.self, from: fixture("calendar"))
        #expect(calendar.items.contains { if case .post = $0 { true } else { false } })
        #expect(calendar.items.contains { if case .story = $0 { true } else { false } })
        #expect(calendar.from < calendar.to)
    }

    @Test func locationPage() throws {
        let page = try JSONCoding.decoder.decode(LocationPage.self, from: fixture("location"))
        #expect(page.location == "Lisbon, Portugal")
        #expect(page.data.allSatisfy { $0.location == "Lisbon, Portugal" })
    }

    @Test func commentsCarryTheirReplies() throws {
        let list = try JSONCoding.decoder.decode(DataList<ApertureKit.Comment>.self, from: fixture("comments"))
        let first = try #require(list.data.first)
        #expect(first.replies.first?.parentID == first.id)
    }

    @Test func demoFollowRequestsAndFavorites() async throws {
        let demo = DemoService()
        #expect(try await demo.followRequests().map(\.username) == ["kai"])
        try await demo.answerFollowRequest(from: "kai", accept: true)
        #expect(try await demo.followRequests().isEmpty)
        #expect(try await demo.toggleFavorite("theo.lens") == false)
        await #expect(throws: (any Error).self) { try await demo.toggleFavorite("kai") }
    }

    @Test func demoCollections() async throws {
        let demo = DemoService()
        let collection = try await demo.createCollection("Lisbon")
        let post = try #require(try await demo.feed(cursor: nil).data.first)
        try await demo.save(post.id, to: collection.id)
        #expect(try await demo.saved(collectionID: collection.id).map(\.id) == [post.id])
        #expect(try await demo.collections().first?.postsCount == 1)
    }
}
