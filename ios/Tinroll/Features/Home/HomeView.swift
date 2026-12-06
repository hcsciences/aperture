import ApertureKit
import SwiftUI

/// The feed: stories across the top, then posts from people you follow, newest date first.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var feed = PostListModel()
    @State private var tray: [StoryTrayEntry] = []
    @State private var storyStart: StoryStart?
    @State private var addingStory = false
    /// Following (everyone) or Favorites (the accounts you starred).
    @State private var favoritesOnly = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                StoriesTray(entries: tray, me: app.me, addStory: { addingStory = true }) { index in
                    storyStart = StoryStart(source: .users(tray.map(\.user.username)), index: index)
                }
                Divider().overlay(Palette.line)

                Picker("Feed", selection: $favoritesOnly) {
                    Text("Following").tag(false)
                    Text("Favorites").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .accessibilityIdentifier("feed-picker")

                if feed.loadedOnce, feed.posts.isEmpty {
                    if let error = feed.error {
                        StatusView(systemImage: "wifi.exclamationmark", title: "Couldn't load your feed", message: error, actionTitle: "Try again") {
                            Task { await feed.reload(app: app) }
                        }
                        .padding(.top, 60)
                    } else if favoritesOnly {
                        StatusView(
                            systemImage: "star", title: "No favorites yet",
                            message: "Add people you follow to Favorites from the … menu on their profile to see their posts here.")
                            .padding(.top, 60)
                    } else {
                        StatusView(
                            systemImage: "photo.on.rectangle.angled", title: "Nothing here yet",
                            message: "Follow people from Search to see their posts here, or share your first one.")
                            .padding(.top, 60)
                    }
                }

                ForEach($feed.posts) { $post in
                    PostCard(post: $post)
                        .onAppear {
                            if post.id == feed.posts.last?.id { Task { await feed.loadMore(app: app) } }
                        }
                }

                if feed.isLoading {
                    ProgressView().padding(Space.xl)
                }
            }
        }
        .readableContent(Layout.column)
        .background(Palette.paper)
        .accessibilityIdentifier("home")
        .refreshable { await load() }
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        // The wordmark on the leading side is the title; the centered one would repeat it.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 6) {
                    Image(systemName: "film").font(.headline)
                    Text("tinroll").font(.title3.weight(.bold))
                    if app.isDemo {
                        Text("Demo")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Palette.stamp.opacity(0.18), in: .capsule)
                            .foregroundStyle(Palette.stamp)
                    }
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { router.push(.notifications) } label: {
                    Image(systemName: "heart")
                }
                .badge(app.unreadNotifications)
                .accessibilityLabel(app.unreadNotifications > 0 ? "Notifications, \(app.unreadNotifications) new" : "Notifications")
                Button { router.push(.inbox) } label: {
                    Image(systemName: "paperplane")
                }
                .badge(app.unreadConversations)
                .accessibilityLabel(app.unreadConversations > 0 ? "Messages, \(app.unreadConversations) unread" : "Messages")
            }
        }
        .task(id: "\(app.contentVersion)-\(favoritesOnly)") {
            if let service = app.service {
                let favorites = favoritesOnly
                feed.configure { cursor in
                    favorites ? try await service.favoritesFeed(cursor: cursor) : try await service.feed(cursor: cursor)
                }
            }
            await load()
        }
        .sheet(isPresented: $addingStory, onDismiss: { Task { await loadTray() } }) {
            CreateView(startAs: .story)
        }
        .fullScreenCover(item: $storyStart, onDismiss: { Task { await loadTray() } }) { start in
            StoryViewer(start: start)
        }
    }

    private func load() async {
        async let posts: Void = feed.reload(app: app)
        async let stories: Void = loadTray()
        _ = await (posts, stories)
    }

    private func loadTray() async {
        guard let service = app.service else { return }
        do {
            tray = try await service.storyTray()
        } catch {
            app.handle(error)
        }
    }
}

/// The row of story avatars at the top of the feed.
struct StoriesTray: View {
    var entries: [StoryTrayEntry]
    var me: UserProfile?
    var addStory: () -> Void
    var open: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.l) {
                if let me, !entries.contains(where: { $0.user.id == me.id }) {
                    // The plus means "add one": it opens the composer set to a story.
                    Button(action: addStory) {
                        VStack(spacing: 6) {
                            Avatar(url: me.avatarURL, size: 64)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.title3)
                                        .symbolRenderingMode(.multicolor)
                                        .foregroundStyle(.white, Palette.action)
                                        .background(Circle().fill(Palette.paper).padding(-2))
                                }
                            Text("Your story").font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add to your story")
                    .accessibilityIdentifier("add-story")
                }
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    Button { open(index) } label: {
                        VStack(spacing: 6) {
                            Avatar(
                                url: entry.user.avatarURL, size: 64,
                                ring: entry.unseenCount == 0 ? .seen : (entry.hasCloseFriendsStory ? .closeFriends : .unseen))
                            Text(entry.user.id == me?.id ? "Your story" : entry.user.username)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(maxWidth: 72)
                                .foregroundStyle(entry.unseenCount == 0 ? Palette.muted : Palette.ink)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("story-\(entry.user.username)")
                    .accessibilityLabel("\(entry.user.username)'s story\(entry.unseenCount > 0 ? ", new" : "")")
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.m)
        }
        .scrollIndicators(.hidden)
    }
}
