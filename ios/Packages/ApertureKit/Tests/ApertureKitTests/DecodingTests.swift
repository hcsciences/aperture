import Foundation
import Testing

@testable import ApertureKit

/// The fixtures are real responses from a development server, so a renamed field on either side
/// shows up here.
@Suite struct DecodingTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func snakeCaseKeysBecomeSwiftNames() {
        #expect(JSONCoding.camelCase("avatar_url") == "avatarURL")
        #expect(JSONCoding.camelCase("post_id") == "postID")
        #expect(JSONCoding.camelCase("redirect_uris") == "redirectURIs")
        #expect(JSONCoding.camelCase("viewer_has_liked") == "viewerHasLiked")
        #expect(JSONCoding.camelCase("url") == "url")
        #expect(JSONCoding.camelCase("id") == "id")
    }

    @Test func datesWithMicrosecondsAndWithout() throws {
        let micro = try #require(JSONCoding.parseDate("2026-12-05T03:36:04.914422Z"))
        let plain = try #require(JSONCoding.parseDate("2026-12-05T03:36:04Z"))
        #expect(abs(micro.timeIntervalSince(plain) - 0.914422) < 0.000_01)
        #expect(JSONCoding.parseDate("2026-12-05T03:36:04+02:00") != nil)
        #expect(JSONCoding.parseDate("not a date") == nil)
    }

    @Test func feed() throws {
        let page = try JSONCoding.decoder.decode(Page<Post>.self, from: fixture("feed"))
        #expect(!page.data.isEmpty)
        #expect(page.nextCursor != nil)
        let post = try #require(page.data.first)
        #expect(post.author.username.isEmpty == false)
        #expect(post.media.first?.thumbnailURL != nil)
        // The seed data has backdated posts.
        let backdated = page.data.contains { $0.isBackdated }
        #expect(backdated)
    }

    @Test func me() throws {
        let me = try JSONCoding.decoder.decode(UserProfile.self, from: fixture("me"))
        #expect(me.username == "maya")
        #expect(me.unreadNotifications != nil)
        #expect(me.avatarURL != nil)
    }

    @Test func highlightsConversationsNotifications() throws {
        struct List<T: Decodable>: Decodable { var data: [T] }
        let highlights = try JSONCoding.decoder.decode(List<Highlight>.self, from: fixture("highlights")).data
        #expect(highlights.first?.stories.isEmpty == false)
        let conversations = try JSONCoding.decoder.decode(List<Conversation>.self, from: fixture("conversations")).data
        #expect(conversations.first?.lastMessage != nil)
        let notifications = try JSONCoding.decoder.decode(List<AppNotification>.self, from: fixture("notifications")).data
        #expect(notifications.first?.actor != nil)
    }

    @Test func serverInfo() throws {
        let info = try JSONCoding.decoder.decode(ServerInfo.self, from: fixture("server"))
        #expect(info.software == "aperture")
        #expect(info.oauth.clientID == "aperture-ios")
        #expect(info.oauth.redirectURIs == ["aperture://oauth"])
    }
}
