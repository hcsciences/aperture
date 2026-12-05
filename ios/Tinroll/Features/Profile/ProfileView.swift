import ApertureKit
import SwiftUI

/// A person's profile: header, highlights and a grid of posts. `username: nil` is your own.
struct ProfileView: View {
    var username: String?

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var profile: UserProfile?
    @State private var highlights: [Highlight] = []
    @State private var grid = PostListModel()
    @State private var error: String?
    @State private var storyStart: StoryStart?
    @State private var followBusy = false
    @State private var messageBusy = false

    private var resolvedUsername: String? { username ?? app.me?.username }
    private var isMe: Bool { resolvedUsername != nil && resolvedUsername == app.me?.username }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                if let profile {
                    VStack(alignment: .leading, spacing: Space.l) {
                        header(profile) {
                            withAnimation(.snappy) { scroller.scrollTo("grid", anchor: .top) }
                        }
                        if !highlights.isEmpty { highlightsRow }
                        if profile.canViewContent == false {
                            StatusView(
                                systemImage: "lock", title: "This account is private",
                                message: "Follow \(profile.username) to see their photos and videos.")
                                .padding(.top, Space.xl)
                        } else {
                            PostGrid(posts: grid.posts, isLast: { grid.posts.last?.id == $0.id }, onReachEnd: {
                                Task { await grid.loadMore(app: app) }
                            })
                            .id("grid")
                            if grid.loadedOnce, grid.posts.isEmpty {
                                StatusView(
                                    systemImage: "camera", title: isMe ? "Share your first photo" : "No posts yet",
                                    message: isMe ? "Tap Create to post a photo, backdated or scheduled for any day." : nil)
                                    .padding(.top, Space.xl)
                            }
                        }
                    }
                    .padding(.bottom, Space.xl)
                } else if let error {
                    StatusView(systemImage: "person.crop.circle.badge.exclamationmark", title: "Couldn't load this profile", message: error, actionTitle: "Try again") {
                        Task { await load() }
                    }
                    .padding(.top, 80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
        }
        .readableContent(Layout.grid)
        .background(Palette.paper)
        .accessibilityIdentifier("profile")
        .refreshable { await load() }
        .navigationTitle(resolvedUsername ?? "Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isMe, username == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.push(.settings) } label: { Image(systemName: "line.3.horizontal") }
                        .accessibilityLabel("Settings")
                }
            }
        }
        .task(id: "\(resolvedUsername ?? "")-\(app.contentVersion)") { await load() }
        .fullScreenCover(item: $storyStart) { start in
            StoryViewer(start: start)
        }
    }

    /// `showPosts` scrolls down to the grid.
    private func header(_ profile: UserProfile, showPosts: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.xl) {
                // A button only when there's a story to open: a disabled button draws its photo
                // faded.
                if profile.hasActiveStory == true {
                    Button {
                        storyStart = StoryStart(source: .users([profile.username]), index: 0)
                    } label: {
                        Avatar(url: profile.avatarURL, size: 84, ring: .unseen)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View story")
                } else {
                    Avatar(url: profile.avatarURL, size: 84)
                        .accessibilityLabel("Profile photo")
                }

                // Each number opens what it counts. A private account you don't follow
                // doesn't show them.
                let open = profile.canViewContent != false
                HStack {
                    stat(profile.postsCount, "posts", id: "stat-posts", enabled: open, action: showPosts)
                    stat(profile.followersCount, "followers", id: "stat-followers", enabled: open) {
                        router.push(.people(profile.username, .followers))
                    }
                    stat(profile.followingCount, "following", id: "stat-following", enabled: open) {
                        router.push(.people(profile.username, .following))
                    }
                }
                .frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.displayName).font(.subheadline.weight(.semibold))
                    if let pronouns = profile.pronouns, !pronouns.isEmpty {
                        Text(pronouns).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    if profile.isAgent { AILabel() }
                    if profile.isPrivate { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Palette.muted).accessibilityLabel("Private account") }
                }
                if let bio = profile.bio, !bio.isEmpty {
                    Text(RichText.attributed(bio)).font(.subheadline)
                }
                if let website = profile.website, !website.isEmpty, let url = URL(string: website.hasPrefix("http") ? website : "https://\(website)") {
                    Link(website.replacingOccurrences(of: "https://", with: ""), destination: url)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                if profile.relationship?.followsYou == true, !isMe {
                    Text("Follows you").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            actions(profile)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.m)
    }

    private func stat(_ value: Int, _ label: String, id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(value.compact).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink)
                Text(label).font(.caption).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Not `.disabled`, which would fade the numbers.
        .allowsHitTesting(enabled)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func actions(_ profile: UserProfile) -> some View {
        if isMe {
            HStack(spacing: Space.s) {
                Button("Edit profile") { router.push(.editProfile) }
                    .buttonStyle(ProfileButtonStyle())
                if let scheduled = app.me?.scheduledPostsCount, scheduled > 0 {
                    Label("\(scheduled) scheduled", systemImage: "clock")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.stamp)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("\(scheduled) scheduled posts")
                }
            }
        } else {
            let status = profile.relationship?.followStatus ?? "none"
            HStack(spacing: Space.s) {
                Button {
                    Task { await toggleFollow(profile, following: status == "none") }
                } label: {
                    switch status {
                    case "following": Text("Following")
                    case "requested": Text("Requested")
                    default: Text(profile.relationship?.followsYou == true ? "Follow back" : "Follow")
                    }
                }
                // Blue only while there's something to do; once you follow, it's as quiet as
                // Message.
                .buttonStyle(ProfileButtonStyle(prominent: status == "none"))
                .disabled(followBusy)
                .sensoryFeedback(.success, trigger: status)
                .accessibilityIdentifier("follow")

                Button("Message") { Task { await openConversation(profile) } }
                    .buttonStyle(ProfileButtonStyle())
                    .disabled(messageBusy)
                    .accessibilityIdentifier("message")
            }
        }
    }

    private var highlightsRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.l) {
                ForEach(highlights) { highlight in
                    Button {
                        storyStart = StoryStart(source: .stories(highlight.stories, title: highlight.title), index: 0)
                    } label: {
                        VStack(spacing: 6) {
                            Avatar(url: highlight.coverURL ?? highlight.stories.first?.media?.previewURL, size: 62, ring: .seen)
                            Text(highlight.title).font(.caption).lineLimit(1).frame(maxWidth: 72)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Highlight: \(highlight.title)")
                }
            }
            .padding(.horizontal, Space.l)
        }
        .scrollIndicators(.hidden)
    }

    private func load() async {
        guard let service = app.service, let name = resolvedUsername else { return }
        do {
            let fresh = try await service.user(name)
            profile = fresh
            error = nil
            grid.configure { cursor in try await service.posts(of: name, cursor: cursor) }
            if fresh.canViewContent != false {
                async let posts: Void = grid.reload(app: app)
                async let list = service.highlights(of: name)
                highlights = (try? await list) ?? []
                await posts
            }
        } catch {
            self.error = app.handle(error)
        }
    }

    private func openConversation(_ profile: UserProfile) async {
        guard let service = app.service else { return }
        messageBusy = true
        defer { messageBusy = false }
        do {
            router.push(.conversation(try await service.conversation(with: profile.username)))
        } catch {
            app.handle(error)
        }
    }

    private func toggleFollow(_ profile: UserProfile, following: Bool) async {
        guard let service = app.service else { return }
        followBusy = true
        defer { followBusy = false }
        do {
            try await service.setFollowing(following, username: profile.username)
            await load()
            app.contentChanged()
        } catch {
            app.handle(error)
        }
    }
}

/// A grid of square thumbnails with the date stamp on each: three columns on a phone, five on a
/// wide screen.
struct PostGrid: View {
    var posts: [Post]
    var isLast: (Post) -> Bool = { _ in false }
    var onReachEnd: () -> Void = {}

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: sizeClass == .regular ? 5 : 3)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(posts) { post in
                Button { router.push(.post(post)) } label: {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { RemoteImage(url: post.cover?.previewURL, maxSize: 260) }
                        .clipped()
                        .overlay(alignment: .topTrailing) {
                            Group {
                                if post.media.count > 1 {
                                    Image(systemName: "square.on.square.fill")
                                } else if post.isReel {
                                    Image(systemName: "play.rectangle.fill")
                                } else if post.isScheduled {
                                    Image(systemName: "clock.fill")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.white)
                            .shadow(radius: 3)
                            .padding(6)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            DateStampView(date: post.displayAt, height: 8, style: post.isScheduled ? .outlined : .lit)
                                .padding(5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(post.cover?.isVideo == true ? "Video" : "Post") from \(post.displayAt.formatted(date: .long, time: .omitted))")
                .accessibilityIdentifier("grid-post-\(post.id)")
                .onAppear { if isLast(post) { onReachEnd() } }
            }
        }
    }
}

/// The buttons under a profile: equal width, rounded, gray, or blue when `prominent`. A busy
/// (disabled) one dims its label, not the whole button.
struct ProfileButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 36)
            .foregroundStyle(prominent ? Palette.actionInk : Palette.ink)
            .opacity(isEnabled ? 1 : 0.5)
            .background(prominent ? Palette.action : Palette.sunken, in: .rect(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(.rect)
    }
}
