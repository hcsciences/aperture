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

    /// Sends a report to the server's admins.
    func report(_ subject: ReportSubject, reason: ReportReason, details: String) async throws
    /// Blocking also ends follows both ways; the person can't find or message you.
    func setBlocked(_ blocked: Bool, username: String) async throws
    func blockedAccounts() async throws -> [UserSummary]
    /// Permanently deletes the signed-in account. `confirm` is its username. Throws an error
    /// whose `needsRecentSignIn` is true when the sign-in is older than a few minutes.
    func deleteAccount(confirm: String) async throws

    /// Turns on notifications for this device: its APNs token (hex) and the key notifications
    /// are encrypted with (see `PushContent`).
    func registerPush(token: String, environment: PushEnvironment, key: Data) async throws
    func unregisterPush() async throws

    // People
    /// Replaces your profile photo; returns your updated profile.
    func setAvatar(_ data: Data, mimeType: String) async throws -> UserProfile
    func followRequests() async throws -> [UserSummary]
    func answerFollowRequest(from username: String, accept: Bool) async throws
    func removeFollower(_ username: String) async throws
    /// Returns whether they're a favorite now.
    func toggleFavorite(_ username: String) async throws -> Bool
    /// `nil` unmutes.
    func setMuted(_ options: MuteOptions?, username: String) async throws
    func setCloseFriend(_ closeFriend: Bool, username: String) async throws
    func closeFriends() async throws -> [UserSummary]
    func suggestions() async throws -> [UserSummary]

    // Posts and comments
    /// Posts from accounts you marked as favorites.
    func favoritesFeed(cursor: String?) async throws -> Page<Post>
    /// A profile's posts, reels or tagged posts.
    func posts(of username: String, tab: ProfileTab, cursor: String?) async throws -> Page<Post>
    func ownPosts(_ filter: OwnPostsFilter, cursor: String?) async throws -> Page<Post>
    func unarchivePost(_ id: Int) async throws
    func setPinned(_ pinned: Bool, postID: Int) async throws
    func likers(postID: Int) async throws -> [UserSummary]
    /// Sends a post to people in direct messages.
    func sharePost(_ postID: Int, with usernames: [String], message: String) async throws
    func location(_ name: String, cursor: String?) async throws -> LocationPage
    func calendar() async throws -> ContentCalendar
    func reply(_ body: String, to comment: Comment) async throws -> Comment
    func deleteComment(_ id: Int) async throws
    func setCommentLiked(_ liked: Bool, commentID: Int) async throws
    /// Pins (or, if it's pinned, unpins) a comment on your post.
    func togglePinnedComment(_ id: Int) async throws

    // Saved
    func saved(collectionID: Int?) async throws -> [Post]
    func collections() async throws -> [PostCollection]
    func createCollection(_ name: String) async throws -> PostCollection
    func renameCollection(_ id: Int, to name: String) async throws -> PostCollection
    func deleteCollection(_ id: Int) async throws
    func save(_ postID: Int, to collectionID: Int) async throws

    // Stories and highlights
    func storyArchive() async throws -> [Story]
    func deleteStory(_ id: Int) async throws
    func storyViewers(_ id: Int) async throws -> [StoryViewing]
    func reactToStory(_ id: Int, emoji: String) async throws
    func createHighlight(title: String, storyIDs: [Int]) async throws -> Highlight
    func updateHighlight(_ id: Int, title: String?, adding: [Int], removing: [Int]) async throws -> Highlight
    func deleteHighlight(_ id: Int) async throws

    // Messages
    /// A new conversation with one or more people (a group with a title when more than one).
    func startConversation(with usernames: [String], title: String?) async throws -> Conversation
    func sendPhoto(_ mediaID: Int, conversationID: Int) async throws -> Message
    func reactToMessage(_ id: Int, emoji: String) async throws
    func unsendMessage(_ id: Int) async throws
}

/// The server's `{"data": [...]}` lists.
struct DataList<T: Codable & Sendable>: Codable, Sendable { var data: [T] }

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
    /// The post's photos and videos to keep, in order: some of its own, at least one.
    public var mediaIDs: [Int]

    public init(_ post: Post) {
        caption = post.caption ?? ""
        location = post.location ?? ""
        displayAt = post.displayAt
        commentsDisabled = post.commentsDisabled
        hideLikeCount = post.hideLikeCount
        mediaIDs = post.media.map(\.id)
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
        if !mediaIDs.isEmpty, mediaIDs != post.media.map(\.id) { fields["media_ids"] = mediaIDs }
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

    public func report(_ subject: ReportSubject, reason: ReportReason, details: String) async throws {
        let note = details.trimmingCharacters(in: .whitespacesAndNewlines)
        try await client.sendIgnoringResult(
            .json(.post, "/reports", [
                "subject_type": subject.type,
                "subject_id": subject.id,
                "reason": reason.rawValue,
                "details": note.isEmpty ? nil : note,
            ]))
    }

    public func setBlocked(_ blocked: Bool, username: String) async throws {
        try await client.sendIgnoringResult(APIRequest(blocked ? .post : .delete, "/users/\(path(username))/block"))
    }

    public func blockedAccounts() async throws -> [UserSummary] {
        let list: DataList<UserSummary> = try await client.send(APIRequest(.get, "/me/blocked"))
        return list.data
    }

    public func deleteAccount(confirm: String) async throws {
        try await client.sendIgnoringResult(.json(.delete, "/me", ["confirm": confirm]))
    }

    public func registerPush(token: String, environment: PushEnvironment, key: Data) async throws {
        try await client.sendIgnoringResult(
            .json(.put, "/me/push", [
                "token": token,
                "environment": environment.rawValue,
                "key": key.base64EncodedString(),
            ]))
    }

    public func unregisterPush() async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/me/push"))
    }

    // MARK: People

    public func setAvatar(_ data: Data, mimeType: String) async throws -> UserProfile {
        let ext = mimeType == "image/png" ? "png" : "jpg"
        let form = MultipartForm(file: data, filename: "avatar.\(ext)", mimeType: mimeType)
        return try await client.send(APIRequest(.put, "/me/avatar", body: .multipart(form.body, boundary: form.boundary)))
    }

    public func followRequests() async throws -> [UserSummary] {
        try await client.send(APIRequest(.get, "/follow-requests"), as: DataList<UserSummary>.self).data
    }

    public func answerFollowRequest(from username: String, accept: Bool) async throws {
        try await client.sendIgnoringResult(APIRequest(.post, "/follow-requests/\(path(username))/\(accept ? "accept" : "decline")"))
    }

    public func removeFollower(_ username: String) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/users/\(path(username))/follower"))
    }

    public func toggleFavorite(_ username: String) async throws -> Bool {
        struct Result: Decodable { var favorite: Bool }
        let result: Result = try await client.send(APIRequest(.post, "/users/\(path(username))/favorite"))
        return result.favorite
    }

    public func setMuted(_ options: MuteOptions?, username: String) async throws {
        if let options {
            try await client.sendIgnoringResult(
                .json(.post, "/users/\(path(username))/mute", ["posts": options.posts, "stories": options.stories]))
        } else {
            try await client.sendIgnoringResult(APIRequest(.delete, "/users/\(path(username))/mute"))
        }
    }

    public func setCloseFriend(_ closeFriend: Bool, username: String) async throws {
        try await client.sendIgnoringResult(APIRequest(closeFriend ? .post : .delete, "/users/\(path(username))/close-friend"))
    }

    public func closeFriends() async throws -> [UserSummary] {
        try await client.send(APIRequest(.get, "/me/close-friends"), as: DataList<UserSummary>.self).data
    }

    public func suggestions() async throws -> [UserSummary] {
        try await client.send(APIRequest(.get, "/suggestions", query: [URLQueryItem(name: "limit", value: "12")]), as: DataList<UserSummary>.self).data
    }

    // MARK: Posts and comments

    public func favoritesFeed(cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/feed", query: cursorQuery(cursor) + [URLQueryItem(name: "favorites_only", value: "true")]))
    }

    public func posts(of username: String, tab: ProfileTab, cursor: String?) async throws -> Page<Post> {
        try await client.send(
            APIRequest(.get, "/users/\(path(username))/posts", query: cursorQuery(cursor) + [URLQueryItem(name: "tab", value: tab.rawValue)]))
    }

    public func ownPosts(_ filter: OwnPostsFilter, cursor: String?) async throws -> Page<Post> {
        try await client.send(APIRequest(.get, "/posts", query: cursorQuery(cursor) + [URLQueryItem(name: "status", value: filter.rawValue)]))
    }

    public func unarchivePost(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.post, "/posts/\(id)/unarchive"))
    }

    public func setPinned(_ pinned: Bool, postID: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(pinned ? .post : .delete, "/posts/\(postID)/pin"))
    }

    public func likers(postID: Int) async throws -> [UserSummary] {
        try await client.send(APIRequest(.get, "/posts/\(postID)/likes", query: [URLQueryItem(name: "limit", value: "100")]), as: DataList<UserSummary>.self).data
    }

    public func sharePost(_ postID: Int, with usernames: [String], message: String) async throws {
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
        try await client.sendIgnoringResult(
            .json(.post, "/posts/\(postID)/share", ["usernames": usernames, "message": note.isEmpty ? nil : note]))
    }

    public func location(_ name: String, cursor: String?) async throws -> LocationPage {
        try await client.send(APIRequest(.get, "/locations/\(path(name))", query: cursorQuery(cursor)))
    }

    public func calendar() async throws -> ContentCalendar {
        try await client.send(APIRequest(.get, "/calendar"))
    }

    public func reply(_ body: String, to comment: Comment) async throws -> Comment {
        // Replies to a reply join the thread it's in: the server keeps one level.
        try await client.send(
            .json(.post, "/posts/\(comment.postID)/comments", ["body": body, "parent_id": comment.parentID ?? comment.id]))
    }

    public func deleteComment(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/comments/\(id)"))
    }

    public func setCommentLiked(_ liked: Bool, commentID: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(liked ? .post : .delete, "/comments/\(commentID)/like"))
    }

    public func togglePinnedComment(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.post, "/comments/\(id)/pin"))
    }

    // MARK: Saved

    public func saved(collectionID: Int?) async throws -> [Post] {
        let query = collectionID.map { [URLQueryItem(name: "collection_id", value: String($0))] } ?? []
        return try await client.send(APIRequest(.get, "/saved", query: query), as: DataList<Post>.self).data
    }

    public func collections() async throws -> [PostCollection] {
        try await client.send(APIRequest(.get, "/collections"), as: DataList<PostCollection>.self).data
    }

    public func createCollection(_ name: String) async throws -> PostCollection {
        try await client.send(.json(.post, "/collections", ["name": name]))
    }

    public func renameCollection(_ id: Int, to name: String) async throws -> PostCollection {
        try await client.send(.json(.patch, "/collections/\(id)", ["name": name]))
    }

    public func deleteCollection(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/collections/\(id)"))
    }

    public func save(_ postID: Int, to collectionID: Int) async throws {
        try await client.sendIgnoringResult(.json(.post, "/posts/\(postID)/save", ["collection_id": collectionID]))
    }

    // MARK: Stories and highlights

    public func storyArchive() async throws -> [Story] {
        try await client.send(APIRequest(.get, "/stories/archive", query: [URLQueryItem(name: "limit", value: "200")]), as: DataList<Story>.self).data
    }

    public func deleteStory(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/stories/\(id)"))
    }

    public func storyViewers(_ id: Int) async throws -> [StoryViewing] {
        try await client.send(APIRequest(.get, "/stories/\(id)/viewers"), as: DataList<StoryViewing>.self).data
    }

    public func reactToStory(_ id: Int, emoji: String) async throws {
        try await client.sendIgnoringResult(.json(.post, "/stories/\(id)/react", ["emoji": emoji]))
    }

    public func createHighlight(title: String, storyIDs: [Int]) async throws -> Highlight {
        try await client.send(.json(.post, "/highlights", ["title": title, "story_ids": storyIDs]))
    }

    public func updateHighlight(_ id: Int, title: String?, adding: [Int], removing: [Int]) async throws -> Highlight {
        try await client.send(
            .json(.patch, "/highlights/\(id)", [
                "title": title,
                "add_story_ids": adding.isEmpty ? nil : adding,
                "remove_story_ids": removing.isEmpty ? nil : removing,
            ]))
    }

    public func deleteHighlight(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/highlights/\(id)"))
    }

    // MARK: Messages

    public func startConversation(with usernames: [String], title: String?) async throws -> Conversation {
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await client.send(
            .json(.post, "/conversations", ["usernames": usernames, "title": (name?.isEmpty ?? true) ? nil : name]))
    }

    public func sendPhoto(_ mediaID: Int, conversationID: Int) async throws -> Message {
        try await client.send(.json(.post, "/conversations/\(conversationID)/messages", ["media_id": mediaID]))
    }

    public func reactToMessage(_ id: Int, emoji: String) async throws {
        try await client.sendIgnoringResult(.json(.post, "/messages/\(id)/react", ["emoji": emoji]))
    }

    public func unsendMessage(_ id: Int) async throws {
        try await client.sendIgnoringResult(APIRequest(.delete, "/messages/\(id)"))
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
