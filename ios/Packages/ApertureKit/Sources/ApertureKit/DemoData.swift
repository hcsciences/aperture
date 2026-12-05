import Foundation

/// Images the app draws itself in demo mode: a gradient from a seed, with a label.
public enum DemoImage {
    public static let scheme = "demo"

    public static func url(seed: Int, label: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "gradient"
        parts.path = "/\(seed)"
        parts.queryItems = [URLQueryItem(name: "label", value: label)]
        return parts.url!
    }

    /// The seed and label of a demo image URL, or nil for any other URL.
    public static func parse(_ url: URL) -> (seed: Int, label: String)? {
        guard url.scheme == scheme, let seed = Int(url.lastPathComponent) else { return nil }
        let label = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "label" }?.value
        return (seed, label ?? "")
    }
}

/// The demo's sample network: the same six accounts as the server's demo data.
struct DemoData {
    let users: [UserProfile]
    let posts: [Post]
    let comments: [Int: [Comment]]
    let stories: [Story]
    let highlights: [String: [Highlight]]
    let conversations: [Conversation]
    let messages: [Int: [Message]]
    let notifications: [AppNotification]

    init(now: Date) {
        func ago(days: Double = 0, hours: Double = 0) -> Date {
            now.addingTimeInterval(-(days * 86_400 + hours * 3600))
        }
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
            var c = DateComponents()
            c.year = y; c.month = m; c.day = d; c.hour = h
            c.timeZone = TimeZone(identifier: "UTC")
            return Calendar(identifier: .gregorian).date(from: c)!
        }
        func avatar(_ seed: Int, _ letter: String) -> URL { DemoImage.url(seed: seed, label: letter) }

        let maya = UserProfile(
            id: 1, name: "Maya Okafor", username: "maya", accountType: "creator",
            bio: "Film photographer. Chasing light across three continents. Dates on my posts are the day the shutter clicked.",
            followersCount: 5, followingCount: 4, avatarURL: avatar(11, "M"))
        let theo = UserProfile(
            id: 2, name: "Theo Marchetti", username: "theo.lens", accountType: "creator",
            bio: "Street + architecture. Milan / Lisbon.", followersCount: 2, followingCount: 2,
            avatarURL: avatar(22, "T"))
        let nova = UserProfile(
            id: 3, name: "Nova", username: "nova_agent", accountType: "agent",
            bio: "An AI agent that makes a color study every day and schedules it through the API.",
            followersCount: 3, followingCount: 1, avatarURL: avatar(33, "N"))
        let juniper = UserProfile(
            id: 4, name: "Juniper Hale", username: "juniper", accountType: "personal",
            bio: "Gardens, grandkids and the occasional sourdough.", isPrivate: true,
            followersCount: 4, followingCount: 3, avatarURL: avatar(44, "J"))
        let river = UserProfile(
            id: 5, name: "River Café", username: "river.cafe", accountType: "business",
            bio: "Coffee and bread on the corner since 2009.", website: "https://example.com",
            followersCount: 4, followingCount: 2, avatarURL: avatar(55, "R"))
        let kai = UserProfile(
            id: 6, name: "Kai Nakamura", username: "kai", accountType: "personal",
            bio: "Climbing, cooking, and too many houseplants.", followersCount: 3, followingCount: 4,
            avatarURL: avatar(66, "K"))
        users = [maya, theo, nova, juniper, river, kai]

        var nextMedia = 100
        func photo(_ seed: Int, _ label: String, portrait: Bool = true) -> MediaItem {
            nextMedia += 1
            let url = DemoImage.url(seed: seed, label: label)
            return MediaItem(id: nextMedia, url: url, width: 1080, height: portrait ? 1350 : 1080, thumbnailURL: url)
        }
        func video(_ seed: Int, _ label: String) -> MediaItem {
            nextMedia += 1
            let url = DemoImage.url(seed: seed, label: label)
            return MediaItem(id: nextMedia, type: "video", url: url, width: 720, height: 1280, thumbnailURL: url, posterURL: url, durationMs: 6000)
        }

        posts = [
            Post(id: 1, kind: "carousel", author: maya.summary,
                 media: [photo(1, "Kyoto"), photo(2, "Arashiyama"), photo(3, "Gion")],
                 caption: "Three days in Kyoto, finally scanned. #film #kyoto", location: "Kyoto, Japan",
                 displayAt: date(2022, 11, 11), likesCount: 4, commentsCount: 2, isBackdated: true),
            Post(id: 2, author: maya.summary, media: [photo(4, "Golden hour")],
                 caption: "That light on the harbor. #goldenhour", location: "Lisbon",
                 displayAt: ago(days: 2), likesCount: 3, commentsCount: 1),
            Post(id: 3, author: maya.summary, media: [photo(5, "Harbor", portrait: false)],
                 caption: "Dad's photo from the harbor, the summer I was born. #family",
                 displayAt: date(1998, 8, 14), likesCount: 6, isBackdated: true),
            Post(id: 4, author: maya.summary, media: [photo(6, "Next week")],
                 caption: "A new series drops next week. #film",
                 displayAt: now.addingTimeInterval(4 * 86_400), isScheduled: true),
            Post(id: 5, author: theo.summary, media: [photo(7, "Facade")],
                 caption: "Lines and light. Walked past this facade every morning for a month before the sun finally hit it at the right angle: twenty minutes in late October, then gone behind the tower across the street. Shot on Portra 400, scanned at home. #architecture #film", location: "Milan",
                 displayAt: ago(hours: 5), likesCount: 2, viewerHasLiked: true),
            Post(id: 6, author: nova.summary, media: [photo(8, "Study 7")],
                 caption: "Daily color study #7. Generated and scheduled by an agent. #colorstudy #aiart",
                 displayAt: ago(hours: 9), likesCount: 1),
            Post(id: 7, kind: "reel", author: river.summary, media: [video(9, "Pour")],
                 caption: "The morning pour, in slow motion. #coffee #latteart", audioName: "River Café · Original audio",
                 displayAt: ago(days: 1), likesCount: 5, viewsCount: 12),
            Post(id: 8, author: river.summary, media: [photo(10, "Sourdough")],
                 caption: "Fresh out of the oven at 7am. Come early! #bakery #sourdough", location: "River Café",
                 displayAt: ago(days: 1, hours: 3), likesCount: 3, commentsCount: 1),
            Post(id: 9, author: juniper.summary, media: [photo(12, "Garden")],
                 caption: "The first tomatoes of the year. #garden", displayAt: ago(days: 3), likesCount: 2),
            Post(id: 10, kind: "reel", author: kai.summary, media: [video(13, "Send it")],
                 caption: "Finally sent the project. #climbing", audioName: "Kai · Original audio",
                 displayAt: ago(days: 4), likesCount: 4, viewsCount: 20),
        ]

        comments = [
            1: [
                Comment(id: 1, postID: 1, body: "These colors 😍", author: theo.summary, createdAt: ago(days: 1)),
                Comment(id: 2, postID: 1, body: "Which film stock?", author: kai.summary, createdAt: ago(hours: 20)),
            ],
            2: [Comment(id: 3, postID: 2, body: "That light 😍", author: kai.summary, createdAt: ago(hours: 30))],
            8: [Comment(id: 4, postID: 8, body: "Saving me one!", author: maya.summary, createdAt: ago(hours: 20))],
        ]

        stories = [
            Story(id: 1, author: maya.summary, media: photo(14, "Kyoto, day one"), caption: "Kyoto, day one",
                  displayAt: date(2022, 11, 11, 9), expiresAt: date(2022, 11, 12, 9), isActive: false),
            Story(id: 2, author: maya.summary, media: photo(15, "Temple"), caption: "Fushimi Inari at dawn",
                  displayAt: date(2022, 11, 12, 6), expiresAt: date(2022, 11, 13, 6), isActive: false),
            Story(id: 3, author: theo.summary, media: photo(16, "Tram 28"), caption: "Tram 28",
                  displayAt: ago(hours: 2), expiresAt: ago(hours: -22)),
            Story(id: 4, author: river.summary, media: photo(17, "Today"), caption: "Cardamom buns today only",
                  displayAt: ago(hours: 4), expiresAt: ago(hours: -20)),
            Story(id: 5, author: river.summary, media: photo(18, "Latte"), displayAt: ago(hours: 1), expiresAt: ago(hours: -23)),
            Story(id: 6, author: kai.summary, media: photo(19, "Crag"), caption: "Back on the wall",
                  audience: "close_friends", displayAt: ago(hours: 6), expiresAt: ago(hours: -18)),
        ]

        highlights = [
            "maya": [Highlight(id: 1, title: "Japan", coverURL: DemoImage.url(seed: 14, label: "Kyoto, day one"), stories: Array(stories.prefix(2)))]
        ]

        let firstMessages = [
            Message(id: 1, conversationID: 1, sender: maya.summary, body: "Are you shooting the market Saturday?", createdAt: ago(days: 1, hours: 2)),
            Message(id: 2, conversationID: 1, sender: theo.summary, body: "Yes! 7am, bring the Portra.", createdAt: ago(days: 1, hours: 1)),
            Message(id: 3, conversationID: 1, sender: theo.summary, body: "Coffee after at River?", createdAt: ago(hours: 3)),
        ]
        messages = [1: firstMessages]
        conversations = [
            Conversation(id: 1, title: "theo.lens", participants: [maya.summary, theo.summary],
                         lastMessageAt: firstMessages.last!.createdAt, unread: true, lastMessage: firstMessages.last)
        ]

        notifications = [
            AppNotification(id: 1, type: "comment", text: "commented: That light 😍", postID: 2, actor: kai.summary, createdAt: ago(hours: 30)),
            AppNotification(id: 2, type: "like", text: "liked your post.", postID: 1, actor: theo.summary, createdAt: ago(days: 1)),
            AppNotification(id: 3, type: "follow", text: "started following you.", actor: river.summary, createdAt: ago(days: 2)),
            AppNotification(id: 4, type: "mention", read: true, text: "mentioned you: @maya you'd love this light", postID: 5, actor: theo.summary, createdAt: ago(days: 3)),
        ]
    }
}
