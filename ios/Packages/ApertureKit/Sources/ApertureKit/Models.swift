import Foundation

// The server's JSON, as Swift values. Keys arrive in snake_case and are converted by
// `JSONCoding.decoder` ("avatar_url" → avatarURL, "post_id" → postID).

public struct UserSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String?
    public var username: String
    public var accountType: String
    public var isPrivate: Bool
    public var isVerified: Bool
    public var avatarURL: URL?

    public init(
        id: Int, name: String?, username: String, accountType: String = "personal",
        isPrivate: Bool = false, isVerified: Bool = false, avatarURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.accountType = accountType
        self.isPrivate = isPrivate
        self.isVerified = isVerified
        self.avatarURL = avatarURL
    }

    /// Accounts run by an AI agent show an AI label.
    public var isAgent: Bool { accountType == "agent" }
    public var displayName: String { (name?.isEmpty == false ? name : nil) ?? username }
}

public struct Relationship: Codable, Hashable, Sendable {
    public var blocking: Bool
    public var mutedPosts: Bool
    public var mutedStories: Bool
    public var isCloseFriend: Bool
    /// "following", "requested", "none" or "self".
    public var followStatus: String
    public var followsYou: Bool
    /// You follow them and see their posts in Favorites. Older servers leave it out.
    public var isFavorite: Bool?

    public init(
        blocking: Bool = false, mutedPosts: Bool = false, mutedStories: Bool = false,
        isCloseFriend: Bool = false, followStatus: String = "none", followsYou: Bool = false,
        isFavorite: Bool? = false
    ) {
        self.isFavorite = isFavorite
        self.blocking = blocking
        self.mutedPosts = mutedPosts
        self.mutedStories = mutedStories
        self.isCloseFriend = isCloseFriend
        self.followStatus = followStatus
        self.followsYou = followsYou
    }
}

/// A full profile (`GET /users/:username`) or the signed-in account (`GET /me`, which adds the
/// counts and email).
public struct UserProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String?
    public var username: String
    public var accountType: String
    public var bio: String?
    public var website: String?
    public var pronouns: String?
    public var email: String?
    public var isPrivate: Bool
    public var isVerified: Bool
    public var followersCount: Int
    public var followingCount: Int
    public var postsCount: Int
    public var avatarURL: URL?
    public var profileURL: URL?
    public var relationship: Relationship?
    public var canViewContent: Bool?
    public var hasActiveStory: Bool?
    public var highlightsCount: Int?
    public var unreadNotifications: Int?
    public var unreadConversations: Int?
    public var pendingFollowRequests: Int?
    public var scheduledPostsCount: Int?

    public init(
        id: Int, name: String?, username: String, accountType: String = "personal",
        bio: String? = nil, website: String? = nil, pronouns: String? = nil, email: String? = nil,
        isPrivate: Bool = false, isVerified: Bool = false, followersCount: Int = 0,
        followingCount: Int = 0, postsCount: Int = 0, avatarURL: URL? = nil,
        profileURL: URL? = nil, relationship: Relationship? = nil, canViewContent: Bool? = true,
        hasActiveStory: Bool? = false, highlightsCount: Int? = 0, unreadNotifications: Int? = nil,
        unreadConversations: Int? = nil, pendingFollowRequests: Int? = nil,
        scheduledPostsCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.accountType = accountType
        self.bio = bio
        self.website = website
        self.pronouns = pronouns
        self.email = email
        self.isPrivate = isPrivate
        self.isVerified = isVerified
        self.followersCount = followersCount
        self.followingCount = followingCount
        self.postsCount = postsCount
        self.avatarURL = avatarURL
        self.profileURL = profileURL
        self.relationship = relationship
        self.canViewContent = canViewContent
        self.hasActiveStory = hasActiveStory
        self.highlightsCount = highlightsCount
        self.unreadNotifications = unreadNotifications
        self.unreadConversations = unreadConversations
        self.pendingFollowRequests = pendingFollowRequests
        self.scheduledPostsCount = scheduledPostsCount
    }

    public var summary: UserSummary {
        UserSummary(
            id: id, name: name, username: username, accountType: accountType,
            isPrivate: isPrivate, isVerified: isVerified, avatarURL: avatarURL)
    }

    public var isAgent: Bool { accountType == "agent" }
    public var displayName: String { (name?.isEmpty == false ? name : nil) ?? username }
}

public struct MediaItem: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// "image" or "video".
    public var type: String
    public var url: URL
    public var width: Int?
    public var height: Int?
    public var thumbnailURL: URL?
    public var posterURL: URL?
    public var durationMs: Int?
    public var altText: String?

    public init(
        id: Int, type: String = "image", url: URL, width: Int? = nil, height: Int? = nil,
        thumbnailURL: URL? = nil, posterURL: URL? = nil, durationMs: Int? = nil,
        altText: String? = nil
    ) {
        self.id = id
        self.type = type
        self.url = url
        self.width = width
        self.height = height
        self.thumbnailURL = thumbnailURL
        self.posterURL = posterURL
        self.durationMs = durationMs
        self.altText = altText
    }

    public var isVideo: Bool { type == "video" }

    /// Width over height, clamped the way the feed shows it (1.91:1 landscape to 4:5 portrait).
    public var feedAspectRatio: Double {
        guard let width, let height, width > 0, height > 0 else { return 1 }
        return min(max(Double(width) / Double(height), 0.8), 1.91)
    }

    /// The best small image: the thumbnail, a video's poster, or the file itself.
    public var previewURL: URL { thumbnailURL ?? posterURL ?? url }
}

public struct TaggedUser: Codable, Hashable, Sendable {
    public var username: String?
    public var x: Double?
    public var y: Double?
}

public struct Post: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// "published", "draft" or "archived".
    public var status: String
    /// "photo", "carousel" or "reel".
    public var kind: String
    public var author: UserSummary
    public var media: [MediaItem]
    public var caption: String?
    public var location: String?
    public var audioName: String?
    /// The date the post shows as: in the past for a backdated post, in the future for a
    /// scheduled one.
    public var displayAt: Date
    public var createdAt: Date
    public var likesCount: Int
    public var commentsCount: Int
    public var viewsCount: Int?
    public var hideLikeCount: Bool
    public var commentsDisabled: Bool
    public var viewerHasLiked: Bool
    public var viewerHasSaved: Bool
    public var isBackdated: Bool
    public var isScheduled: Bool
    public var isPinned: Bool
    public var url: URL?
    public var taggedUsers: [TaggedUser]?
    /// When its author last changed it, if ever.
    public var editedAt: Date?

    public init(
        id: Int, status: String = "published", kind: String = "photo", author: UserSummary,
        media: [MediaItem], caption: String? = nil, location: String? = nil,
        audioName: String? = nil, displayAt: Date, createdAt: Date = .now, likesCount: Int = 0,
        commentsCount: Int = 0, viewsCount: Int? = nil, hideLikeCount: Bool = false,
        commentsDisabled: Bool = false, viewerHasLiked: Bool = false,
        viewerHasSaved: Bool = false, isBackdated: Bool = false, isScheduled: Bool = false,
        isPinned: Bool = false, url: URL? = nil, taggedUsers: [TaggedUser]? = [], editedAt: Date? = nil
    ) {
        self.id = id
        self.status = status
        self.kind = kind
        self.author = author
        self.media = media
        self.caption = caption
        self.location = location
        self.audioName = audioName
        self.displayAt = displayAt
        self.createdAt = createdAt
        self.likesCount = likesCount
        self.commentsCount = commentsCount
        self.viewsCount = viewsCount
        self.hideLikeCount = hideLikeCount
        self.commentsDisabled = commentsDisabled
        self.viewerHasLiked = viewerHasLiked
        self.viewerHasSaved = viewerHasSaved
        self.isBackdated = isBackdated
        self.isScheduled = isScheduled
        self.isPinned = isPinned
        self.url = url
        self.taggedUsers = taggedUsers
        self.editedAt = editedAt
    }

    public var isReel: Bool { kind == "reel" }
    public var cover: MediaItem? { media.first }
}

public struct Page<Item: Codable & Sendable>: Codable, Sendable {
    public var data: [Item]
    public var nextCursor: String?

    public init(data: [Item], nextCursor: String? = nil) {
        self.data = data
        self.nextCursor = nextCursor
    }
}

public struct Comment: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var postID: Int
    public var parentID: Int?
    public var body: String
    public var author: UserSummary
    public var likesCount: Int
    public var repliesCount: Int
    public var isPinned: Bool
    public var viewerHasLiked: Bool
    public var createdAt: Date
    public var replies: [Comment]

    public init(
        id: Int, postID: Int, parentID: Int? = nil, body: String, author: UserSummary,
        likesCount: Int = 0, repliesCount: Int = 0, isPinned: Bool = false,
        viewerHasLiked: Bool = false, createdAt: Date = .now, replies: [Comment] = []
    ) {
        self.id = id
        self.postID = postID
        self.parentID = parentID
        self.body = body
        self.author = author
        self.likesCount = likesCount
        self.repliesCount = repliesCount
        self.isPinned = isPinned
        self.viewerHasLiked = viewerHasLiked
        self.createdAt = createdAt
        self.replies = replies
    }
}

public struct Story: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var author: UserSummary
    public var media: MediaItem?
    public var caption: String?
    public var linkURL: String?
    /// "everyone" or "close_friends".
    public var audience: String
    public var displayAt: Date
    public var expiresAt: Date?
    public var isActive: Bool
    public var isScheduled: Bool
    public var viewsCount: Int?
    public var viewerHasSeen: Bool

    public init(
        id: Int, author: UserSummary, media: MediaItem?, caption: String? = nil,
        linkURL: String? = nil, audience: String = "everyone", displayAt: Date,
        expiresAt: Date? = nil, isActive: Bool = true, isScheduled: Bool = false,
        viewsCount: Int? = nil, viewerHasSeen: Bool = false
    ) {
        self.id = id
        self.author = author
        self.media = media
        self.caption = caption
        self.linkURL = linkURL
        self.audience = audience
        self.displayAt = displayAt
        self.expiresAt = expiresAt
        self.isActive = isActive
        self.isScheduled = isScheduled
        self.viewsCount = viewsCount
        self.viewerHasSeen = viewerHasSeen
    }

    public var isCloseFriends: Bool { audience == "close_friends" }
}

public struct StoryTrayEntry: Codable, Hashable, Sendable, Identifiable {
    public var user: UserSummary
    public var storiesCount: Int
    public var unseenCount: Int
    public var latestAt: Date?
    public var hasCloseFriendsStory: Bool

    public init(
        user: UserSummary, storiesCount: Int, unseenCount: Int, latestAt: Date? = nil,
        hasCloseFriendsStory: Bool = false
    ) {
        self.user = user
        self.storiesCount = storiesCount
        self.unseenCount = unseenCount
        self.latestAt = latestAt
        self.hasCloseFriendsStory = hasCloseFriendsStory
    }

    public var id: Int { user.id }
}

public struct Highlight: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var position: Int
    public var coverURL: URL?
    public var stories: [Story]

    public init(id: Int, title: String, position: Int = 0, coverURL: URL?, stories: [Story]) {
        self.id = id
        self.title = title
        self.position = position
        self.coverURL = coverURL
        self.stories = stories
    }
}

public struct SharedPost: Codable, Hashable, Sendable {
    public var id: Int
    public var author: UserSummary?
    public var caption: String?
}

public struct Reaction: Codable, Hashable, Sendable {
    public var userID: Int
    public var emoji: String
}

public struct Message: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var conversationID: Int
    public var sender: UserSummary?
    public var body: String?
    public var sharedPost: SharedPost?
    public var storyID: Int?
    public var media: MediaItem?
    public var reactions: [Reaction]
    public var createdAt: Date

    public init(
        id: Int, conversationID: Int, sender: UserSummary?, body: String?,
        sharedPost: SharedPost? = nil, storyID: Int? = nil, media: MediaItem? = nil,
        reactions: [Reaction] = [], createdAt: Date = .now
    ) {
        self.id = id
        self.conversationID = conversationID
        self.sender = sender
        self.body = body
        self.sharedPost = sharedPost
        self.storyID = storyID
        self.media = media
        self.reactions = reactions
        self.createdAt = createdAt
    }
}

public struct Conversation: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var isGroup: Bool
    public var participants: [UserSummary]
    public var lastMessageAt: Date?
    public var unread: Bool
    public var lastMessage: Message?

    public init(
        id: Int, title: String, isGroup: Bool = false, participants: [UserSummary],
        lastMessageAt: Date? = nil, unread: Bool = false, lastMessage: Message? = nil
    ) {
        self.id = id
        self.title = title
        self.isGroup = isGroup
        self.participants = participants
        self.lastMessageAt = lastMessageAt
        self.unread = unread
        self.lastMessage = lastMessage
    }

    /// The other person in a one-to-one conversation.
    public func otherParticipant(me: Int?) -> UserSummary? {
        participants.first { $0.id != me } ?? participants.first
    }
}

/// `GET /conversations/:id/messages`: the messages, oldest first, and the conversation.
public struct MessagesPage: Codable, Sendable {
    public var data: [Message]
    public var conversation: Conversation?
}

public struct AppNotification: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    /// "like", "comment", "follow", "follow_request", "mention", "tag", "story_reply" and so on.
    public var type: String
    public var read: Bool
    public var text: String
    public var postID: Int?
    public var commentID: Int?
    public var storyID: Int?
    public var actor: UserSummary?
    public var createdAt: Date

    public init(
        id: Int, type: String, read: Bool = false, text: String, postID: Int? = nil,
        commentID: Int? = nil, storyID: Int? = nil, actor: UserSummary?, createdAt: Date = .now
    ) {
        self.id = id
        self.type = type
        self.read = read
        self.text = text
        self.postID = postID
        self.commentID = commentID
        self.storyID = storyID
        self.actor = actor
        self.createdAt = createdAt
    }
}

public struct HashtagResult: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var postsCount: Int
    public var id: String { name }

    public init(name: String, postsCount: Int) {
        self.name = name
        self.postsCount = postsCount
    }
}

public struct LocationResult: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var postsCount: Int
    public var id: String { name }
}

public struct SearchResults: Codable, Sendable {
    public var users: [UserSummary]
    public var hashtags: [HashtagResult]
    public var locations: [LocationResult]

    public init(
        users: [UserSummary] = [], hashtags: [HashtagResult] = [], locations: [LocationResult] = []
    ) {
        self.users = users
        self.hashtags = hashtags
        self.locations = locations
    }

    public var isEmpty: Bool { users.isEmpty && hashtags.isEmpty && locations.isEmpty }
}

/// `GET /tags/:name`.
public struct HashtagPage: Codable, Sendable {
    public var data: [Post]
    public var nextCursor: String?
    public var hashtag: String
    public var postsCount: Int
}

/// A link to one file that works without a token for a few minutes (for the video player).
public struct MediaLink: Codable, Sendable {
    public var url: URL
    public var expiresIn: Int
}

/// `GET /api/v1/server`: public facts about a server, read before signing in.
public struct ServerInfo: Codable, Hashable, Sendable {
    public struct OAuth: Codable, Hashable, Sendable {
        public var clientID: String
        public var authorizeURL: URL
        public var tokenURL: URL
        public var revokeURL: URL
        public var redirectURIs: [String]
    }

    public var software: String
    public var name: String
    public var version: String
    public var apiVersion: Int
    /// "invite", "open" or "closed".
    public var signupMode: String
    public var needsSetup: Bool
    public var videoUploads: Bool
    public var oauth: OAuth
    public var apiURL: URL
    public var signupURL: URL
}

/// The answer from `POST /oauth/token`.
public struct TokenResponse: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var tokenType: String
    public var expiresIn: Int
    public var user: UserSummary
}
