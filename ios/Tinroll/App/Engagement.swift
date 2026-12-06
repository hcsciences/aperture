import ApertureKit
import Foundation

/// Your like and save on a post, and its like count: the newest state seen for it.
struct Engagement: Equatable {
    var liked: Bool
    var likes: Int
    var saved: Bool

    init(_ post: Post) {
        liked = post.viewerHasLiked
        likes = post.likesCount
        saved = post.viewerHasSaved
    }
}

/// One record of likes and saves for every screen. Each screen keeps its own copy of a post
/// (the feed, reels, a post's page), so without this a like on one screen left the others
/// showing the post unliked, ready to be liked again.
extension AppModel {
    /// The post as it should be drawn: its own data with the newest like and save state.
    func current(_ post: Post) -> Post {
        guard let state = engagement[post.id] else { return post }
        var post = post
        post.viewerHasLiked = state.liked
        post.likesCount = state.likes
        post.viewerHasSaved = state.saved
        return post
    }

    /// Takes the server's state for posts just loaded; it's newer than anything held.
    func remember(_ posts: [Post]) {
        for post in posts { engagement[post.id] = Engagement(post) }
    }

    /// Likes or unlikes at once, then tells the server; undone if the server refuses.
    func setLiked(_ liked: Bool, on post: Post) {
        var state = engagement[post.id] ?? Engagement(post)
        guard state.liked != liked else { return }
        let before = state
        state.liked = liked
        state.likes = max(0, state.likes + (liked ? 1 : -1))
        engagement[post.id] = state
        Task {
            do {
                try await service?.setLiked(liked, postID: post.id)
            } catch {
                engagement[post.id] = before
                handle(error)
            }
        }
    }

    /// Saves or unsaves at once, then tells the server; undone if the server refuses. `sync:
    /// false` only updates the screens, after something else already told the server (saving
    /// into a collection).
    func setSaved(_ saved: Bool, on post: Post, sync: Bool = true) {
        var state = engagement[post.id] ?? Engagement(post)
        guard state.saved != saved else { return }
        let before = state
        state.saved = saved
        engagement[post.id] = state
        guard sync else { return }
        Task {
            do {
                try await service?.setSaved(saved, postID: post.id)
            } catch {
                engagement[post.id] = before
                handle(error)
            }
        }
    }
}
