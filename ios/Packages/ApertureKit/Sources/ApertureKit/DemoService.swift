import Foundation

/// A small sample network that lives on the device, for trying the app without a server (and
/// for App Review). Nothing leaves the phone. Changes (likes, comments, new posts) last until
/// the app quits.
///
/// Images are `demo://` URLs that the app draws itself: `demo://gradient/<seed>?label=Kyoto`.
/// Photos picked for a new demo post are written to a temporary file and shown from there.
public actor DemoService: ApertureService {
    public nonisolated var isDemo: Bool { true }

    private var users: [String: UserProfile]
    private var posts: [Post]
    private var comments: [Int: [Comment]]
    private var stories: [Story]
    private var highlights: [String: [Highlight]]
    private var conversations: [Conversation]
    private var messages: [Int: [Message]]
    private var notifications: [AppNotification]
    private var following: Set<String>
    private var uploads: [Int: MediaItem] = [:]
    private var nextID = 10_000
    private let meUsername = "maya"

    public init(now: Date = .now) {
        let sample = DemoData(now: now)
        users = Dictionary(uniqueKeysWithValues: sample.users.map { ($0.username, $0) })
        posts = sample.posts
        comments = sample.comments
        stories = sample.stories
        highlights = sample.highlights
        conversations = sample.conversations
        messages = sample.messages
        notifications = sample.notifications
        following = ["theo.lens", "nova_agent", "juniper", "river.cafe"]
    }

    private var me: UserProfile { users[meUsername]! }

    private func newID() -> Int {
        nextID += 1
        return nextID
    }

    private func visible(_ post: Post, now: Date = .now) -> Bool {
        post.status == "published" && (post.displayAt <= now || post.author.username == meUsername)
    }

    public func me() async throws -> UserProfile {
        var profile = me
        profile.postsCount = posts.filter { $0.author.username == meUsername && $0.status == "published" }.count
        profile.unreadNotifications = notifications.filter { !$0.read }.count
        profile.unreadConversations = conversations.filter(\.unread).count
        return profile
    }

    public func updateProfile(_ changes: ProfileChanges) async throws -> UserProfile {
        var profile = me
        if let name = changes.name { profile.name = name }
        if let bio = changes.bio { profile.bio = bio }
        if let website = changes.website { profile.website = website }
        if let isPrivate = changes.isPrivate { profile.isPrivate = isPrivate }
        users[meUsername] = profile
        return profile
    }

    public func feed(cursor: String?) async throws -> Page<Post> {
        let now = Date.now
        let items = posts
            .filter { visible($0, now: now) && $0.displayAt <= now }
            .filter { following.contains($0.author.username) || $0.author.username == meUsername }
            .sorted { $0.displayAt > $1.displayAt }
        return Page(data: items)
    }

    public func explore(cursor: String?) async throws -> Page<Post> {
        let now = Date.now
        return Page(data: posts.filter { visible($0, now: now) && $0.displayAt <= now }.sorted { $0.likesCount > $1.likesCount })
    }

    public func reels(cursor: String?) async throws -> Page<Post> {
        try await explore(cursor: nil).data.filter(\.isReel).asPage
    }

    public func post(_ id: Int) async throws -> Post {
        guard let post = posts.first(where: { $0.id == id }) else { throw APIError.server(status: 404, code: "not_found", message: nil) }
        return post
    }

    public func setLiked(_ liked: Bool, postID: Int) async throws {
        guard let i = posts.firstIndex(where: { $0.id == postID }), posts[i].viewerHasLiked != liked else { return }
        posts[i].viewerHasLiked = liked
        posts[i].likesCount += liked ? 1 : -1
    }

    public func setSaved(_ saved: Bool, postID: Int) async throws {
        guard let i = posts.firstIndex(where: { $0.id == postID }) else { return }
        posts[i].viewerHasSaved = saved
    }

    public func comments(postID: Int) async throws -> [Comment] {
        comments[postID] ?? []
    }

    public func addComment(_ body: String, postID: Int) async throws -> Comment {
        let comment = Comment(id: newID(), postID: postID, body: body, author: me.summary)
        comments[postID, default: []].append(comment)
        if let i = posts.firstIndex(where: { $0.id == postID }) { posts[i].commentsCount += 1 }
        return comment
    }

    public func storyTray() async throws -> [StoryTrayEntry] {
        let now = Date.now
        let active = stories.filter { $0.displayAt <= now && ($0.expiresAt ?? .distantFuture) > now }
        let grouped = Dictionary(grouping: active, by: \.author.username)
        return grouped.values.compactMap { group -> StoryTrayEntry? in
            guard let first = group.first else { return nil }
            return StoryTrayEntry(
                user: first.author, storiesCount: group.count,
                unseenCount: group.filter { !$0.viewerHasSeen }.count,
                latestAt: group.map(\.displayAt).max(),
                hasCloseFriendsStory: group.contains(where: \.isCloseFriends))
        }
        .sorted { a, b in
            if a.user.username == meUsername { return true }
            if b.user.username == meUsername { return false }
            return (a.unseenCount > 0 ? 1 : 0, a.latestAt ?? .distantPast) > (b.unseenCount > 0 ? 1 : 0, b.latestAt ?? .distantPast)
        }
    }

    public func stories(of username: String) async throws -> [Story] {
        let now = Date.now
        return stories
            .filter { $0.author.username == username && $0.displayAt <= now && ($0.expiresAt ?? .distantFuture) > now }
            .sorted { $0.displayAt < $1.displayAt }
    }

    public func markStorySeen(_ id: Int) async throws {
        if let i = stories.firstIndex(where: { $0.id == id }) { stories[i].viewerHasSeen = true }
    }

    public func replyToStory(_ id: Int, text: String) async throws {}

    public func user(_ username: String) async throws -> UserProfile {
        guard var profile = users[username] else { throw APIError.server(status: 404, code: "not_found", message: nil) }
        profile.postsCount = posts.filter { $0.author.username == username && visible($0) }.count
        if username != meUsername {
            profile.relationship = Relationship(followStatus: following.contains(username) ? "following" : "none", followsYou: true)
        }
        profile.hasActiveStory = try await !stories(of: username).isEmpty
        return profile
    }

    public func posts(of username: String, cursor: String?) async throws -> Page<Post> {
        Page(data: posts.filter { $0.author.username == username && visible($0) }.sorted { $0.displayAt > $1.displayAt })
    }

    public func highlights(of username: String) async throws -> [Highlight] {
        highlights[username] ?? []
    }

    /// Everyone in the demo follows Maya and each other; Maya follows `following`.
    public func followers(of username: String, offset: Int) async throws -> [UserSummary] {
        guard offset == 0 else { return [] }
        return users.values
            .filter { $0.username != username && ($0.username != meUsername || following.contains(username)) }
            .map(\.summary)
            .sorted { $0.username < $1.username }
    }

    public func following(of username: String, offset: Int) async throws -> [UserSummary] {
        guard offset == 0 else { return [] }
        return users.values
            .filter { $0.username != username && (username != meUsername || following.contains($0.username)) }
            .map(\.summary)
            .sorted { $0.username < $1.username }
    }

    public func setFollowing(_ follow: Bool, username: String) async throws {
        if follow { following.insert(username) } else { following.remove(username) }
        if var profile = users[username] {
            profile.followersCount += follow ? 1 : -1
            users[username] = profile
        }
    }

    public func search(_ query: String) async throws -> SearchResults {
        let q = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#@ "))
        guard !q.isEmpty else { return SearchResults() }
        let people = users.values
            .filter { $0.username.contains(q) || ($0.name ?? "").lowercased().contains(q) }
            .sorted { $0.username < $1.username }
            .map(\.summary)
        var tags: [String: Int] = [:]
        for post in posts where visible(post) {
            for tag in Hashtags.extract(from: post.caption ?? "") where tag.contains(q) { tags[tag, default: 0] += 1 }
        }
        return SearchResults(
            users: people,
            hashtags: tags.map { HashtagResult(name: $0.key, postsCount: $0.value) }.sorted { $0.postsCount > $1.postsCount })
    }

    public func hashtag(_ name: String, cursor: String?) async throws -> HashtagPage {
        let tag = name.lowercased()
        let matches = posts.filter { visible($0) && Hashtags.extract(from: $0.caption ?? "").contains(tag) }
        return HashtagPage(data: matches, nextCursor: nil, hashtag: tag, postsCount: matches.count)
    }

    public func notifications() async throws -> [AppNotification] {
        notifications
    }

    public func markNotificationsRead() async throws {
        for i in notifications.indices { notifications[i].read = true }
    }

    public func conversations() async throws -> [Conversation] {
        conversations.sorted { ($0.lastMessageAt ?? .distantPast) > ($1.lastMessageAt ?? .distantPast) }
    }

    public func conversation(with username: String) async throws -> Conversation {
        if let existing = conversations.first(where: { !$0.isGroup && $0.participants.contains { $0.username == username } }) {
            return existing
        }
        guard let other = users[username] else { throw APIError.server(status: 404, code: "not_found", message: nil) }
        let conversation = Conversation(id: newID(), title: username, participants: [me.summary, other.summary])
        conversations.append(conversation)
        return conversation
    }

    public func messages(conversationID: Int) async throws -> MessagesPage {
        if let i = conversations.firstIndex(where: { $0.id == conversationID }) { conversations[i].unread = false }
        return MessagesPage(data: messages[conversationID] ?? [], conversation: conversations.first { $0.id == conversationID })
    }

    public func sendMessage(_ body: String, conversationID: Int) async throws -> Message {
        let message = Message(id: newID(), conversationID: conversationID, sender: me.summary, body: body)
        messages[conversationID, default: []].append(message)
        if let i = conversations.firstIndex(where: { $0.id == conversationID }) {
            conversations[i].lastMessage = message
            conversations[i].lastMessageAt = message.createdAt
        }
        return message
    }

    public func upload(_ data: Data, filename: String, mimeType: String) async throws -> MediaItem {
        let ext = (filename as NSString).pathExtension.isEmpty ? "jpg" : (filename as NSString).pathExtension
        let file = FileManager.default.temporaryDirectory.appending(path: "aperture-demo-\(UUID().uuidString).\(ext)")
        try data.write(to: file)
        let isVideo = mimeType.hasPrefix("video/")
        let item = MediaItem(
            id: newID(), type: isVideo ? "video" : "image", url: file, width: 1080, height: 1350,
            thumbnailURL: isVideo ? nil : file)
        uploads[item.id] = item
        return item
    }

    public func updatePost(_ post: Post, _ edit: PostEdit) async throws -> Post {
        guard let i = posts.firstIndex(where: { $0.id == post.id }) else {
            throw APIError.server(status: 404, code: "not_found", message: nil)
        }
        guard !edit.changes(from: posts[i]).isEmpty else { return posts[i] }
        let now = Date.now
        posts[i].caption = edit.caption.isEmpty ? nil : edit.caption
        posts[i].location = edit.location.isEmpty ? nil : edit.location
        posts[i].displayAt = edit.displayAt
        posts[i].isBackdated = edit.displayAt < now.addingTimeInterval(-3600)
        posts[i].isScheduled = edit.displayAt > now
        posts[i].commentsDisabled = edit.commentsDisabled
        posts[i].hideLikeCount = edit.hideLikeCount
        posts[i].editedAt = now
        return posts[i]
    }

    public func archivePost(_ id: Int) async throws {
        guard let i = posts.firstIndex(where: { $0.id == id }) else { return }
        posts[i].status = "archived"
    }

    public func deletePost(_ id: Int) async throws {
        posts.removeAll { $0.id == id }
    }

    public func createPost(_ draft: PostDraft) async throws -> Post {
        let media = draft.mediaIDs.compactMap { uploads[$0] }
        guard !media.isEmpty else { throw APIError.server(status: 422, code: nil, message: "Add a photo or video.") }
        let now = Date.now
        let when = draft.displayAt ?? now
        let post = Post(
            id: newID(), status: draft.isDraft ? "draft" : "published",
            kind: media.first?.isVideo == true ? "reel" : (media.count > 1 ? "carousel" : "photo"),
            author: me.summary, media: media, caption: draft.caption,
            location: draft.location.isEmpty ? nil : draft.location,
            displayAt: when, isBackdated: when < now.addingTimeInterval(-3600), isScheduled: when > now)
        posts.append(post)
        return post
    }

    public func createStory(_ draft: StoryDraft) async throws -> Story {
        guard let media = uploads[draft.mediaID] else { throw APIError.server(status: 422, code: nil, message: "Add a photo or video.") }
        let when = draft.displayAt ?? .now
        let story = Story(
            id: newID(), author: me.summary, media: media, caption: draft.caption,
            audience: draft.closeFriendsOnly ? "close_friends" : "everyone", displayAt: when,
            expiresAt: when.addingTimeInterval(86_400), viewerHasSeen: true)
        stories.append(story)
        return story
    }

    public func playableURL(for media: MediaItem) async throws -> URL {
        media.url
    }

    public nonisolated func imageRequest(for url: URL) async throws -> URLRequest {
        URLRequest(url: url)
    }

    public func signOut() async {}
}

extension Array where Element: Codable & Sendable {
    var asPage: Page<Element> { Page(data: self) }
}

/// #hashtags in a caption, lowercased, the way the server reads them.
public enum Hashtags {
    public static func extract(from text: String) -> [String] {
        let pattern = /#([\p{L}\p{N}_]{1,100})/
        return text.matches(of: pattern).map { String($0.output.1).lowercased() }
    }
}
