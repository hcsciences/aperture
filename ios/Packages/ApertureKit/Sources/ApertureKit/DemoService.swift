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
    private var blocked: Set<String> = []
    /// What the demo would have sent to the admins (nothing leaves the phone).
    public private(set) var reports: [(subject: ReportSubject, reason: ReportReason)] = []
    private var uploads: [Int: MediaItem] = [:]
    /// People waiting for Maya to accept their follow request.
    private var requests: [String] = ["kai"]
    private var favorites: Set<String> = ["theo.lens"]
    private var closeFriendSet: Set<String> = ["juniper"]
    private var mutes: [String: MuteOptions] = [:]
    private var collectionList: [PostCollection] = []
    /// Post IDs in each collection.
    private var collected: [Int: [Int]] = [:]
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
            && !blocked.contains(post.author.username)
    }

    public func me() async throws -> UserProfile {
        var profile = me
        profile.postsCount = posts.filter { $0.author.username == meUsername && $0.status == "published" }.count
        profile.unreadNotifications = notifications.filter { !$0.read }.count
        profile.unreadConversations = conversations.filter(\.unread).count
        profile.pendingFollowRequests = requests.count
        profile.scheduledPostsCount = posts.filter { $0.author.username == meUsername && $0.status == "published" && $0.displayAt > .now }.count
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
        (comments[postID] ?? []).filter { !blocked.contains($0.author.username) }
    }

    public func addComment(_ body: String, postID: Int) async throws -> Comment {
        let comment = Comment(id: newID(), postID: postID, body: body, author: me.summary)
        comments[postID, default: []].append(comment)
        if let i = posts.firstIndex(where: { $0.id == postID }) { posts[i].commentsCount += 1 }
        return comment
    }

    public func storyTray() async throws -> [StoryTrayEntry] {
        let now = Date.now
        let active = stories.filter {
            $0.displayAt <= now && ($0.expiresAt ?? .distantFuture) > now && !blocked.contains($0.author.username)
        }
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
            .filter { !blocked.contains($0.author.username) }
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
            profile.relationship = Relationship(
                blocking: blocked.contains(username),
                mutedPosts: mutes[username]?.posts ?? false,
                mutedStories: mutes[username]?.stories ?? false,
                isCloseFriend: closeFriendSet.contains(username),
                followStatus: following.contains(username) ? "following" : "none",
                followsYou: !blocked.contains(username) && !requests.contains(username),
                isFavorite: following.contains(username) && favorites.contains(username))
            profile.canViewContent = !blocked.contains(username)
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
            .filter { username != meUsername || !requests.contains($0.username) }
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
            .filter { !blocked.contains($0.username) }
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
        if !edit.mediaIDs.isEmpty, edit.mediaIDs != posts[i].media.map(\.id) {
            let byID = Dictionary(posts[i].media.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let kept = edit.mediaIDs.compactMap { byID[$0] }
            guard !kept.isEmpty, kept.count == edit.mediaIDs.count else {
                throw APIError.server(status: 422, code: "invalid", message: "media_ids must list this post's own media, each once")
            }
            posts[i].media = kept
            posts[i].kind = kept.count > 1 ? "carousel" : (kept[0].isVideo ? "reel" : "photo")
        }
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

    public func report(_ subject: ReportSubject, reason: ReportReason, details: String) async throws {
        reports.append((subject, reason))
    }

    public func setBlocked(_ block: Bool, username: String) async throws {
        guard username != meUsername else { return }
        if block {
            blocked.insert(username)
            if following.contains(username) { try await setFollowing(false, username: username) }
        } else {
            blocked.remove(username)
        }
    }

    public func blockedAccounts() async throws -> [UserSummary] {
        blocked.sorted().compactMap { users[$0]?.summary }
    }

    /// The demo has no account to delete; App Review sees the confirmation, then the welcome screen.
    public func deleteAccount(confirm: String) async throws {
        guard confirm.trimmingCharacters(in: .whitespaces).lowercased() == meUsername else {
            throw APIError.server(status: 422, code: "unprocessable", message: "Type your username exactly to confirm.")
        }
    }

    /// The demo has no server to push from: notifications stay off.
    public func registerPush(token: String, environment: PushEnvironment, key: Data) async throws {}
    public func unregisterPush() async throws {}

    private func notFound() -> APIError { APIError.server(status: 404, code: "not_found", message: nil) }

    // MARK: People

    public func setAvatar(_ data: Data, mimeType: String) async throws -> UserProfile {
        let file = FileManager.default.temporaryDirectory.appending(path: "aperture-demo-avatar-\(UUID().uuidString).jpg")
        try data.write(to: file)
        var profile = me
        profile.avatarURL = file
        users[meUsername] = profile
        return profile
    }

    public func followRequests() async throws -> [UserSummary] {
        requests.compactMap { users[$0]?.summary }
    }

    public func answerFollowRequest(from username: String, accept: Bool) async throws {
        requests.removeAll { $0 == username }
        if accept, var profile = users[meUsername] {
            profile.followersCount += 1
            users[meUsername] = profile
        }
    }

    public func removeFollower(_ username: String) async throws {
        if var profile = users[meUsername] {
            profile.followersCount = max(0, profile.followersCount - 1)
            users[meUsername] = profile
        }
    }

    public func toggleFavorite(_ username: String) async throws -> Bool {
        guard following.contains(username) else {
            throw APIError.server(status: 422, code: nil, message: "Follow them first to add them to Favorites.")
        }
        if favorites.remove(username) == nil { favorites.insert(username) }
        return favorites.contains(username)
    }

    public func setMuted(_ options: MuteOptions?, username: String) async throws {
        mutes[username] = options
    }

    public func setCloseFriend(_ closeFriend: Bool, username: String) async throws {
        if closeFriend { closeFriendSet.insert(username) } else { closeFriendSet.remove(username) }
    }

    public func closeFriends() async throws -> [UserSummary] {
        closeFriendSet.sorted().compactMap { users[$0]?.summary }
    }

    public func suggestions() async throws -> [UserSummary] {
        users.values
            .filter { $0.username != meUsername && !following.contains($0.username) && !blocked.contains($0.username) }
            .map(\.summary)
            .sorted { $0.username < $1.username }
    }

    // MARK: Posts and comments

    public func favoritesFeed(cursor: String?) async throws -> Page<Post> {
        let feed = try await feed(cursor: nil).data
        return feed.filter { favorites.contains($0.author.username) && following.contains($0.author.username) }.asPage
    }

    public func posts(of username: String, tab: ProfileTab, cursor: String?) async throws -> Page<Post> {
        let all = posts.filter { visible($0) }.sorted { $0.displayAt > $1.displayAt }
        switch tab {
        case .posts: return try await posts(of: username, cursor: cursor)
        case .reels: return all.filter { $0.author.username == username && $0.isReel }.asPage
        case .tagged: return all.filter { ($0.taggedUsers ?? []).contains { $0.username == username } }.asPage
        }
    }

    public func ownPosts(_ filter: OwnPostsFilter, cursor: String?) async throws -> Page<Post> {
        let mine = posts.filter { $0.author.username == meUsername }
        let now = Date.now
        let matches: [Post]
        switch filter {
        case .scheduled: matches = mine.filter { $0.status == "published" && $0.displayAt > now }
        case .draft: matches = mine.filter { $0.status == "draft" }
        case .archived: matches = mine.filter { $0.status == "archived" }
        }
        return matches.sorted { $0.displayAt > $1.displayAt }.asPage
    }

    public func unarchivePost(_ id: Int) async throws {
        guard let i = posts.firstIndex(where: { $0.id == id }) else { throw notFound() }
        posts[i].status = "published"
    }

    public func setPinned(_ pinned: Bool, postID: Int) async throws {
        guard let i = posts.firstIndex(where: { $0.id == postID }) else { throw notFound() }
        posts[i].isPinned = pinned
    }

    public func likers(postID: Int) async throws -> [UserSummary] {
        guard let post = posts.first(where: { $0.id == postID }) else { throw notFound() }
        let others = users.values.filter { $0.username != post.author.username && !blocked.contains($0.username) }
            .map(\.summary).sorted { $0.username < $1.username }
        return Array(others.prefix(max(0, post.likesCount)))
    }

    public func sharePost(_ postID: Int, with usernames: [String], message: String) async throws {
        guard let post = posts.first(where: { $0.id == postID }) else { throw notFound() }
        for name in usernames {
            let conversation = try await conversation(with: name)
            var shared = Message(
                id: newID(), conversationID: conversation.id, sender: me.summary,
                body: message.isEmpty ? nil : message)
            shared.sharedPost = SharedPost(id: post.id, author: post.author, caption: post.caption)
            messages[conversation.id, default: []].append(shared)
            if let i = conversations.firstIndex(where: { $0.id == conversation.id }) {
                conversations[i].lastMessage = shared
                conversations[i].lastMessageAt = shared.createdAt
            }
        }
    }

    public func location(_ name: String, cursor: String?) async throws -> LocationPage {
        let matches = posts.filter { visible($0) && $0.location == name }.sorted { $0.displayAt > $1.displayAt }
        return LocationPage(location: name, data: matches)
    }

    public func calendar() async throws -> ContentCalendar {
        let now = Date.now
        let from = now.addingTimeInterval(-30 * 86_400)
        let to = now.addingTimeInterval(60 * 86_400)
        let mine = posts.filter { $0.author.username == meUsername && $0.displayAt >= from && $0.displayAt <= to }
            .map(ContentCalendar.Entry.post)
        let myStories = stories.filter { $0.author.username == meUsername && $0.displayAt >= from && $0.displayAt <= to }
            .map(ContentCalendar.Entry.story)
        return ContentCalendar(from: from, to: to, now: now, items: (mine + myStories).sorted { $0.displayAt < $1.displayAt })
    }

    public func reply(_ body: String, to comment: Comment) async throws -> Comment {
        let parent = comment.parentID ?? comment.id
        let reply = Comment(id: newID(), postID: comment.postID, parentID: parent, body: body, author: me.summary)
        if let i = comments[comment.postID]?.firstIndex(where: { $0.id == parent }) {
            comments[comment.postID]![i].replies.append(reply)
            comments[comment.postID]![i].repliesCount += 1
        }
        if let i = posts.firstIndex(where: { $0.id == comment.postID }) { posts[i].commentsCount += 1 }
        return reply
    }

    public func deleteComment(_ id: Int) async throws {
        for (postID, list) in comments {
            var list = list.filter { $0.id != id }
            for i in list.indices { list[i].replies.removeAll { $0.id == id } }
            comments[postID] = list
        }
    }

    public func setCommentLiked(_ liked: Bool, commentID: Int) async throws {
        for (postID, list) in comments {
            comments[postID] = list.map { comment in
                var c = comment
                if c.id == commentID, c.viewerHasLiked != liked {
                    c.viewerHasLiked = liked
                    c.likesCount += liked ? 1 : -1
                }
                c.replies = c.replies.map { r in
                    var r = r
                    if r.id == commentID, r.viewerHasLiked != liked {
                        r.viewerHasLiked = liked
                        r.likesCount += liked ? 1 : -1
                    }
                    return r
                }
                return c
            }
        }
    }

    public func togglePinnedComment(_ id: Int) async throws {
        for (postID, list) in comments where list.contains(where: { $0.id == id }) {
            let pinning = !(list.first { $0.id == id }?.isPinned ?? false)
            comments[postID] = list.map { c in
                var c = c
                c.isPinned = pinning && c.id == id
                return c
            }
        }
    }

    // MARK: Saved

    public func saved(collectionID: Int?) async throws -> [Post] {
        if let collectionID {
            let ids = collected[collectionID] ?? []
            return ids.compactMap { id in posts.first { $0.id == id } }
        }
        return posts.filter { $0.viewerHasSaved && visible($0) }
    }

    public func collections() async throws -> [PostCollection] {
        collectionList.map { c in
            var c = c
            c.postsCount = collected[c.id]?.count ?? 0
            return c
        }
    }

    public func createCollection(_ name: String) async throws -> PostCollection {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError.server(status: 422, code: nil, message: "Give the collection a name.") }
        let collection = PostCollection(id: newID(), name: trimmed)
        collectionList.append(collection)
        return collection
    }

    public func renameCollection(_ id: Int, to name: String) async throws -> PostCollection {
        guard let i = collectionList.firstIndex(where: { $0.id == id }) else { throw notFound() }
        collectionList[i].name = name
        return collectionList[i]
    }

    public func deleteCollection(_ id: Int) async throws {
        collectionList.removeAll { $0.id == id }
        collected[id] = nil
    }

    public func save(_ postID: Int, to collectionID: Int) async throws {
        try await setSaved(true, postID: postID)
        if !(collected[collectionID] ?? []).contains(postID) { collected[collectionID, default: []].insert(postID, at: 0) }
    }

    // MARK: Stories and highlights

    public func storyArchive() async throws -> [Story] {
        stories.filter { $0.author.username == meUsername }.sorted { $0.displayAt > $1.displayAt }
    }

    public func deleteStory(_ id: Int) async throws {
        stories.removeAll { $0.id == id }
    }

    public func storyViewers(_ id: Int) async throws -> [StoryViewing] {
        guard let story = stories.first(where: { $0.id == id }) else { throw notFound() }
        return users.values
            .filter { $0.username != meUsername && !blocked.contains($0.username) }
            .sorted { $0.username < $1.username }
            .enumerated()
            .map { i, user in
                StoryViewing(user: user.summary, reaction: i == 0 ? "🔥" : nil, viewedAt: story.displayAt.addingTimeInterval(Double(600 * (i + 1))))
            }
    }

    public func reactToStory(_ id: Int, emoji: String) async throws {}

    public func createHighlight(title: String, storyIDs: [Int]) async throws -> Highlight {
        let picked = stories.filter { storyIDs.contains($0.id) }
        guard !picked.isEmpty else { throw APIError.server(status: 422, code: nil, message: "Choose at least one story.") }
        let highlight = Highlight(
            id: newID(), title: title, position: highlights[meUsername]?.count ?? 0,
            coverURL: picked.first?.media?.thumbnailURL ?? picked.first?.media?.url, stories: picked)
        highlights[meUsername, default: []].append(highlight)
        return highlight
    }

    public func updateHighlight(_ id: Int, title: String?, adding: [Int], removing: [Int]) async throws -> Highlight {
        guard let i = highlights[meUsername]?.firstIndex(where: { $0.id == id }) else { throw notFound() }
        var highlight = highlights[meUsername]![i]
        if let title, !title.isEmpty { highlight.title = title }
        highlight.stories.removeAll { removing.contains($0.id) }
        highlight.stories += stories.filter { adding.contains($0.id) && !highlight.stories.map(\.id).contains($0.id) }
        highlights[meUsername]![i] = highlight
        return highlight
    }

    public func deleteHighlight(_ id: Int) async throws {
        highlights[meUsername]?.removeAll { $0.id == id }
    }

    // MARK: Messages

    public func startConversation(with usernames: [String], title: String?) async throws -> Conversation {
        let names = usernames.filter { $0 != meUsername }
        if names.count == 1 { return try await conversation(with: names[0]) }
        let people = names.compactMap { users[$0]?.summary }
        guard people.count > 1 else { throw APIError.server(status: 422, code: nil, message: "Choose who to message.") }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let conversation = Conversation(
            id: newID(), title: (name?.isEmpty ?? true) ? people.map(\.username).joined(separator: ", ") : name!,
            isGroup: true, participants: [me.summary] + people, lastMessageAt: .now)
        conversations.append(conversation)
        return conversation
    }

    public func sendPhoto(_ mediaID: Int, conversationID: Int) async throws -> Message {
        guard let media = uploads[mediaID] else { throw APIError.server(status: 422, code: nil, message: "Choose a photo.") }
        let message = Message(id: newID(), conversationID: conversationID, sender: me.summary, body: nil, media: media)
        messages[conversationID, default: []].append(message)
        if let i = conversations.firstIndex(where: { $0.id == conversationID }) {
            conversations[i].lastMessage = message
            conversations[i].lastMessageAt = message.createdAt
        }
        return message
    }

    public func reactToMessage(_ id: Int, emoji: String) async throws {
        for (conversationID, list) in messages {
            guard let i = list.firstIndex(where: { $0.id == id }) else { continue }
            var message = list[i]
            if let mine = message.reactions.firstIndex(where: { $0.userID == me.id }) {
                let same = message.reactions[mine].emoji == emoji
                message.reactions.remove(at: mine)
                if !same { message.reactions.append(Reaction(userID: me.id, emoji: emoji)) }
            } else {
                message.reactions.append(Reaction(userID: me.id, emoji: emoji))
            }
            messages[conversationID]![i] = message
        }
    }

    public func unsendMessage(_ id: Int) async throws {
        for (conversationID, list) in messages where list.contains(where: { $0.id == id }) {
            messages[conversationID] = list.filter { $0.id != id }
        }
    }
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
