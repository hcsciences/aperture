import Foundation

/// Everything the screens ask of a server. `LiveService` talks to a real one; `DemoService`
/// answers from sample data on the device, for trying the app without a server.
public protocol ApertureService: Sendable {
    var isDemo: Bool { get }

    func me() async throws -> UserProfile
    func updateProfile(_ changes: ProfileChanges) async throws -> UserProfile

    func feed(cursor: String?) async throws -> Page<Post>
    func explore(cursor: String?) async throws -> Page<Post>
    func reels(cursor: String?) async throws -> Page<Post>
    func post(_ id: Int) async throws -> Post
    func setLiked(_ liked: Bool, postID: Int) async throws
    func setSaved(_ saved: Bool, postID: Int) async throws
    func comments(postID: Int) async throws -> [Comment]
    func addComment(_ body: String, postID: Int) async throws -> Comment

    func storyTray() async throws -> [StoryTrayEntry]
    func stories(of username: String) async throws -> [Story]
    func markStorySeen(_ id: Int) async throws
    func replyToStory(_ id: Int, text: String) async throws

    func user(_ username: String) async throws -> UserProfile
    func posts(of username: String, cursor: String?) async throws -> Page<Post>
    func highlights(of username: String) async throws -> [Highlight]
    func setFollowing(_ following: Bool, username: String) async throws
    /// People who follow `username`, from `offset` (the server pages these lists by offset).
    func followers(of username: String, offset: Int) async throws -> [UserSummary]
    /// People `username` follows, from `offset`.
    func following(of username: String, offset: Int) async throws -> [UserSummary]

    func search(_ query: String) async throws -> SearchResults
    func hashtag(_ name: String, cursor: String?) async throws -> HashtagPage

    func notifications() async throws -> [AppNotification]
    func markNotificationsRead() async throws

    func conversations() async throws -> [Conversation]
    /// Your one-to-one conversation with `username`, made if there isn't one yet.
    func conversation(with username: String) async throws -> Conversation
    func messages(conversationID: Int) async throws -> MessagesPage
    func sendMessage(_ body: String, conversationID: Int) async throws -> Message

    func upload(_ data: Data, filename: String, mimeType: String) async throws -> MediaItem
    func createPost(_ draft: PostDraft) async throws -> Post
    func createStory(_ draft: StoryDraft) async throws -> Story
    /// Changes one of your posts; only what differs from `post` is sent.
    func updatePost(_ post: Post, _ edit: PostEdit) async throws -> Post
    /// Takes one of your posts off your profile and out of feeds, without deleting it.
    func archivePost(_ id: Int) async throws
    /// Deletes one of your posts for good.
    func deletePost(_ id: Int) async throws

    /// A URL the video player can open directly (a short-lived signed link).
    func playableURL(for media: MediaItem) async throws -> URL
    /// A request for an image on this server, carrying whatever proves who's asking.
    func imageRequest(for url: URL) async throws -> URLRequest

    func signOut() async
}

/// How many people a followers or following page asks for; a shorter page is the last.
public let peoplePageSize = 50

public struct ProfileChanges: Sendable, Equatable {
    public var name: String?
    public var bio: String?
    public var website: String?
    public var isPrivate: Bool?

    public init(name: String? = nil, bio: String? = nil, website: String? = nil, isPrivate: Bool? = nil) {
        self.name = name
        self.bio = bio
        self.website = website
        self.isPrivate = isPrivate
    }
}

/// A new post. `displayAt` nil means now; a past date backdates the post, a future date
/// schedules it.
public struct PostDraft: Sendable, Equatable {
    public var mediaIDs: [Int]
    public var caption: String
    public var location: String
    public var displayAt: Date?
    public var isDraft: Bool

    public init(mediaIDs: [Int], caption: String = "", location: String = "", displayAt: Date? = nil, isDraft: Bool = false) {
        self.mediaIDs = mediaIDs
        self.caption = caption
        self.location = location
        self.displayAt = displayAt
        self.isDraft = isDraft
    }
}

/// What can be changed on a post after sharing it. The photos and videos can't.
public struct PostEdit: Sendable, Equatable {
    public var caption: String
    public var location: String
    public var displayAt: Date
    public var commentsDisabled: Bool
    public var hideLikeCount: Bool

    public init(_ post: Post) {
        caption = post.caption ?? ""
        location = post.location ?? ""
        displayAt = post.displayAt
        commentsDisabled = post.commentsDisabled
        hideLikeCount = post.hideLikeCount
    }

    /// The fields that differ from `post`, as the API names them. A date within the same
    /// second counts as unchanged, so saving a caption doesn't nudge the date.
    public func changes(from post: Post) -> [String: Any] {
        var fields: [String: Any] = [:]
        if caption != (post.caption ?? "") { fields["caption"] = caption }
        if location != (post.location ?? "") { fields["location"] = location }
        if abs(displayAt.timeIntervalSince(post.displayAt)) >= 1 {
            fields["display_at"] = JSONCoding.formatDate(displayAt)
        }
        if commentsDisabled != post.commentsDisabled { fields["comments_disabled"] = commentsDisabled }
        if hideLikeCount != post.hideLikeCount { fields["hide_like_count"] = hideLikeCount }
        return fields
    }
}

public struct StoryDraft: Sendable, Equatable {
    public var mediaID: Int
    public var caption: String
    public var closeFriendsOnly: Bool
    public var displayAt: Date?

    public init(mediaID: Int, caption: String = "", closeFriendsOnly: Bool = false, displayAt: Date? = nil) {
        self.mediaID = mediaID
        self.caption = caption
        self.closeFriendsOnly = closeFriendsOnly
        self.displayAt = displayAt
    }
}

/// The real server, through `APIClient`.
public struct LiveService: ApertureService {
    public let client: APIClient
    public var isDemo: Bool { false }

    public init(client: APIClient) {
        self.client = client
    }

    private func path(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }

    private func cursorQuery(_ cursor: String?) -> [URLQueryItem] {
        cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
    }

    private struct DataList<T: Codable & Sendable>: Codable, Sendable { var data: [T] }

    public func me() async throws -> UserProfile {
        try await client.send(APIRequest(.get, "/me"))
    }

    public func updateProfile(_ changes: ProfileChanges) async throws -> UserProfile {
        try await client.send(
            .json(.patch, "/me", [
                "name": changes.name, "bio": changes.bio, "website": changes.website,
                "is_private": changes.isPrivate,
            ]))
    }

    public func feed(cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/feed", query: cursorQuery(cursor)))
    }

    public func explore(cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/explore", query: cursorQuery(cursor)))
    }

    public func reels(cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/reels", query: cursorQuery(cursor)))
    }

    public func post(_ id: Int) async throws -> Post {
        try await client.send(APIRequest(.get, "/posts/\(id)"))
    }

    public func setLiked(_ liked: Bool, postID: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(liked ? .post : .delete, "/posts/\(postID)/like"))
    }

    public func setSaved(_ saved: Bool, postID: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(saved ? .post : .delete, "/posts/\(postID)/save"))
    }

    public func comments(postID: Int) async throws -> [Comment] {
        try await client.send(APIRequest(.get, "/posts/\(postID)/comments"), as: DataList<Comment>.self).data
    }

    public func addComment(_ body: String, postID: Int) async throws -> Comment {
        try await client.send(.json(.post, "/posts/\(postID)/comments", ["body": body]))
    }

    public func storyTray() async throws -> [StoryTrayEntry] {
        try await client.send(APIRequest(.get, "/stories"), as: DataList<StoryTrayEntry>.self).data
    }

    public func stories(of username: String) async throws -> [Story] {
        try await client.send(APIRequest(.get, "/users/\(path(username))/stories"), as: DataList<Story>.self).data
    }

    public func markStorySeen(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.post, "/stories/\(id)/view"))
    }

    public func replyToStory(_ id: Int, text: String) async throws {
        try await client.sendIgnoringResult(.json(.post, "/stories/\(id)/reply", ["text": text]))
    }

    public func user(_ username: String) async throws -> UserProfile {
        try await client.send(APIRequest(.get, "/users/\(path(username))"))
    }

    public func posts(of username: String, cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/users/\(path(username))/posts", query: cursorQuery(cursor)))
    }

    public func highlights(of username: String) async throws -> [Highlight] {
        try await client.send(APIRequest(.get, "/users/\(path(username))/highlights"), as: DataList<Highlight>.self).data
    }

    public func setFollowing(_ following: Bool, username: String) async throws {
        try await client.sendIgnoringResult(APIRequest(following ? .post : .delete, "/users/\(path(username))/follow"))
    }

    public func followers(of username: String, offset: Int) async throws -> [UserSummary] {
        try await people("followers", of: username, offset: offset)
    }

    public func following(of username: String, offset: Int) async throws -> [UserSummary] {
        try await people("following", of: username, offset: offset)
    }

    private func people(_ list: String, of username: String, offset: Int) async throws -> [UserSummary] {
        let query = [URLQueryItem(name: "limit", value: String(peoplePageSize)), URLQueryItem(name: "offset", value: String(offset))]
        return try await client.send(APIRequest(.get, "/users/\(path(username))/\(list)", query: query), as: DataList<UserSummary>.self).data
    }

    public func search(_ query: String) async throws -> SearchResults {
        try await client.send(APIRequest(.get, "/search", query: [URLQueryItem(name: "q", value: query)]))
    }

    public func hashtag(_ name: String, cursor: String?) async throws -> HashtagPage {
        try await client.send(APIRequest(.get, "/tags/\(path(name))", query: cursorQuery(cursor)))
    }

    public func notifications() async throws -> [AppNotification] {
        try await client.send(APIRequest(.get, "/notifications"), as: DataList<AppNotification>.self).data
    }

    public func markNotificationsRead() async throws {
        try await client.sendIgnoringResult(APIRequest(.post, "/notifications/read"))
    }

    public func conversations() async throws -> [Conversation] {
        try await client.send(APIRequest(.get, "/conversations"), as: DataList<Conversation>.self).data
    }

    public func conversation(with username: String) async throws -> Conversation {
        try await client.send(.json(.post, "/conversations", ["usernames": [username]]))
    }

    public func messages(conversationID: Int) async throws -> MessagesPage {
        let page: MessagesPage = try await client.send(APIRequest(.get, "/conversations/\(conversationID)/messages"))
        try? await client.sendIgnoringResult(APIRequest(.post, "/conversations/\(conversationID)/read"))
        return page
    }

    public func sendMessage(_ body: String, conversationID: Int) async throws -> Message {
        try await client.send(.json(.post, "/conversations/\(conversationID)/messages", ["body": body]))
    }

    public func upload(_ data: Data, filename: String, mimeType: String) async throws -> MediaItem {
        let form = MultipartForm(file: data, filename: filename, mimeType: mimeType)
        return try await client.send(APIRequest(.post, "/media", body: .multipart(form.body, boundary: form.boundary)))
    }

    public func createPost(_ draft: PostDraft) async throws -> Post {
        try await client.send(
            .json(.post, "/posts", [
                "media_ids": draft.mediaIDs,
                "caption": draft.caption.isEmpty ? nil : draft.caption,
                "location": draft.location.isEmpty ? nil : draft.location,
                "display_at": draft.displayAt.map(JSONCoding.formatDate),
                "status": draft.isDraft ? "draft" : "published",
            ]))
    }

    public func updatePost(_ post: Post, _ edit: PostEdit) async throws -> Post {
        let fields = edit.changes(from: post)
        if fields.isEmpty { return post }
        return try await client.send(.json(.patch, "/posts/\(post.id)", fields))
    }

    public func archivePost(_ id: Int) async throws {
        try await client.sendIgnoringResult(.json(.patch, "/posts/\(id)", ["status": "archived"]))
    }

    public func deletePost(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/posts/\(id)"))
    }

    public func createStory(_ draft: StoryDraft) async throws -> Story {
        try await client.send(
            .json(.post, "/stories", [
                "media_id": draft.mediaID,
                "caption": draft.caption.isEmpty ? nil : draft.caption,
                "audience": draft.closeFriendsOnly ? "close_friends" : "everyone",
                "display_at": draft.displayAt.map(JSONCoding.formatDate),
            ]))
    }

    public func playableURL(for media: MediaItem) async throws -> URL {
        let link: MediaLink = try await client.send(
            .json(.post, "/media/\(media.id)/link", ["variant": media.isVideo ? "original" : "display"]))
        return link.url
    }

    public func imageRequest(for url: URL) async throws -> URLRequest {
        try await client.authorizedRequest(for: url)
    }

    public func signOut() async {
        await client.signOut()
    }
}

/// A multipart/form-data body with one file field.
struct MultipartForm {
    let boundary = "aperture-\(UUID().uuidString)"
    let body: Data

    init(file: Data, filename: String, mimeType: String) {
        let safeName = filename.replacingOccurrences(of: "\"", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        self.body = body
    }
}
