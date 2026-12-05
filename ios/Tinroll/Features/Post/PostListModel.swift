import ApertureKit
import Foundation
import Observation

/// A paged list of posts (feed, explore, a profile, a hashtag), loaded by cursor.
@Observable @MainActor
final class PostListModel {
    typealias Loader = @Sendable (String?) async throws -> Page<Post>

    var posts: [Post] = []
    private(set) var isLoading = false
    private(set) var loadedOnce = false
    private(set) var error: String?
    private var nextCursor: String?
    private var loader: Loader?

    var canLoadMore: Bool { nextCursor != nil && !isLoading }

    func configure(_ loader: @escaping Loader) {
        self.loader = loader
    }

    func reload(app: AppModel) async {
        guard let loader else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await loader(nil)
            posts = page.data
            app.remember(page.data)
            nextCursor = page.nextCursor
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loadedOnce = true
    }

    func loadMore(app: AppModel) async {
        guard let loader, let cursor = nextCursor, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await loader(cursor)
            let known = Set(posts.map(\.id))
            posts += page.data.filter { !known.contains($0.id) }
            app.remember(page.data)
            nextCursor = page.nextCursor
        } catch {
            app.handle(error)
            nextCursor = nil
        }
    }
}
