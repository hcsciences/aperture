import Foundation

/// A named folder of saved posts.
public struct PostCollection: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var postsCount: Int?

    public init(id: Int, name: String, postsCount: Int? = 0) {
        self.id = id
        self.name = name
        self.postsCount = postsCount
    }
}

/// One person seeing one of your stories, and the emoji they sent, if any.
public struct StoryViewing: Codable, Hashable, Sendable, Identifiable {
    public var user: UserSummary
    public var reaction: String?
    public var viewedAt: Date
    public var id: Int { user.id }

    public init(user: UserSummary, reaction: String? = nil, viewedAt: Date) {
        self.user = user
        self.reaction = reaction
        self.viewedAt = viewedAt
    }
}

/// Posts tagged with a place (`GET /locations/:name`).
public struct LocationPage: Codable, Sendable {
    public var location: String
    public var data: [Post]
    public var nextCursor: String?

    public init(location: String, data: [Post], nextCursor: String? = nil) {
        self.location = location
        self.data = data
        self.nextCursor = nextCursor
    }
}

/// Your posts and stories around today, past and scheduled (`GET /calendar`).
public struct ContentCalendar: Codable, Sendable {
    public var from: Date
    public var to: Date
    public var now: Date
    public var items: [Entry]

    public init(from: Date, to: Date, now: Date, items: [Entry]) {
        self.from = from
        self.to = to
        self.now = now
        self.items = items
    }

    public enum Entry: Codable, Hashable, Sendable, Identifiable {
        case post(Post)
        case story(Story)

        public var id: String {
            switch self {
            case .post(let p): "post-\(p.id)"
            case .story(let s): "story-\(s.id)"
            }
        }

        public var displayAt: Date {
            switch self {
            case .post(let p): p.displayAt
            case .story(let s): s.displayAt
            }
        }

        private enum CodingKeys: String, CodingKey { case type, item }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch try c.decode(String.self, forKey: .type) {
            case "story": self = .story(try c.decode(Story.self, forKey: .item))
            default: self = .post(try c.decode(Post.self, forKey: .item))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .post(let p):
                try c.encode("post", forKey: .type)
                try c.encode(p, forKey: .item)
            case .story(let s):
                try c.encode("story", forKey: .type)
                try c.encode(s, forKey: .item)
            }
        }
    }
}

/// Which of your own posts to list (`GET /posts?status=`).
public enum OwnPostsFilter: String, Sendable, CaseIterable {
    case scheduled, draft, archived
}

/// A profile's grids.
public enum ProfileTab: String, Sendable, CaseIterable {
    case posts, reels, tagged
}

/// What muting someone hides.
public struct MuteOptions: Sendable, Equatable {
    public var posts: Bool
    public var stories: Bool
    public init(posts: Bool, stories: Bool) {
        self.posts = posts
        self.stories = stories
    }
}
