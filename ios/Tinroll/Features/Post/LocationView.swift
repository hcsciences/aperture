import ApertureKit
import SwiftUI

/// Every post you can see that was tagged with a place.
struct LocationView: View {
    var name: String

    @Environment(AppModel.self) private var app
    @State private var grid = PostListModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.title2)
                        .foregroundStyle(Palette.action)
                        .frame(width: 56, height: 56)
                        .background(Palette.sunken, in: .circle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.headline)
                        if grid.loadedOnce {
                            Text(grid.posts.count == 1 ? "1 post" : "\(grid.posts.count)\(grid.canLoadMore ? "+" : "") posts")
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.m)

                PostGrid(posts: grid.posts, isLast: { grid.posts.last?.id == $0.id }, onReachEnd: {
                    Task { await grid.loadMore(app: app) }
                })
                if grid.loadedOnce, grid.posts.isEmpty {
                    StatusView(systemImage: "mappin.slash", title: "No posts from here yet", message: grid.error)
                        .padding(.top, Space.xl)
                }
            }
        }
        .readableContent(Layout.grid)
        .background(Palette.paper)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("location")
        .refreshable { await grid.reload(app: app) }
        .task {
            guard let service = app.service else { return }
            let name = name
            grid.configure { cursor in
                let page = try await service.location(name, cursor: cursor)
                return Page(data: page.data, nextCursor: page.nextCursor)
            }
            await grid.reload(app: app)
        }
    }
}
