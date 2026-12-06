import ApertureKit
import SwiftUI

/// Explore's grid, and search for people, hashtags and places as you type.
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var explore = PostListModel()
    @State private var suggested: [UserSummary] = []

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ScrollView {
                    if !suggested.isEmpty { suggestions }
                    PostGrid(posts: explore.posts, isLast: { explore.posts.last?.id == $0.id }, onReachEnd: {
                        Task { await explore.loadMore(app: app) }
                    })
                    if explore.loadedOnce, explore.posts.isEmpty {
                        StatusView(systemImage: "sparkles", title: "Nothing to explore yet", message: "Public posts from people you don't follow show up here.")
                            .padding(.top, 80)
                    }
                }
                .readableContent(Layout.grid)
                .refreshable { await explore.reload(app: app) }
            } else {
                resultsList
            }
        }
        .background(Palette.paper)
        .accessibilityIdentifier("search")
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "People, #tags and places")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let service = app.service else {
                results = nil
                return
            }
            // Wait for a pause in typing before asking the server.
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
            do {
                results = try await service.search(trimmed)
            } catch {
                app.handle(error)
            }
        }
        .task(id: app.contentVersion) {
            if let service = app.service {
                explore.configure { cursor in try await service.explore(cursor: cursor) }
            }
            async let grid: Void = explore.reload(app: app)
            suggested = (try? await app.service?.suggestions()) ?? []
            await grid
        }
    }

    /// People you might follow, above Explore's grid.
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Suggested for you").font(.subheadline.weight(.semibold)).padding(.horizontal, Space.l)
            ScrollView(.horizontal) {
                HStack(spacing: Space.m) {
                    ForEach(suggested) { person in
                        SuggestionCard(person: person) {
                            withAnimation { suggested.removeAll { $0.id == person.id } }
                        }
                    }
                }
                .padding(.horizontal, Space.l)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, Space.m)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("suggestions")
    }

    private var resultsList: some View {
        List {
            if let results {
                if results.isEmpty {
                    Text("No results for “\(query)”").foregroundStyle(Palette.muted)
                }
                if !results.users.isEmpty {
                    Section(heading: "People") {
                        ForEach(results.users) { user in
                            Button { router.push(.profile(user.username)) } label: {
                                HStack(spacing: Space.m) {
                                    Avatar(url: user.avatarURL, size: 44)
                                    VStack(alignment: .leading, spacing: 1) {
                                        UsernameLabel(user: user)
                                        if let name = user.name, !name.isEmpty {
                                            Text(name).font(.subheadline).foregroundStyle(Palette.muted)
                                        }
                                    }
                                }
                            }
                            .foregroundStyle(Palette.ink)
                        }
                    }
                }
                if !results.hashtags.isEmpty {
                    Section(heading: "Hashtags") {
                        ForEach(results.hashtags) { tag in
                            Button { router.push(.hashtag(tag.name)) } label: {
                                LabeledContent {
                                    Text(tag.postsCount == 1 ? "1 post" : "\(tag.postsCount.compact) posts")
                                } label: {
                                    Label("#\(tag.name)", systemImage: "number")
                                }
                            }
                            .foregroundStyle(Palette.ink)
                        }
                    }
                }
                if !results.locations.isEmpty {
                    Section(heading: "Places") {
                        ForEach(results.locations) { place in
                            Button { router.push(.location(place.name)) } label: {
                                LabeledContent {
                                    Text(place.postsCount == 1 ? "1 post" : "\(place.postsCount.compact) posts")
                                } label: {
                                    Label(place.name, systemImage: "mappin.and.ellipse")
                                }
                            }
                            .foregroundStyle(Palette.ink)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .scrollDismissesKeyboard(.immediately)
    }
}

/// Every post with a hashtag, as a grid.
struct HashtagView: View {
    var name: String

    @Environment(AppModel.self) private var app
    @State private var posts: [Post] = []
    @State private var count: Int?
    @State private var nextCursor: String?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(spacing: Space.l) {
                    Image(systemName: "number")
                        .font(.system(size: 34, weight: .semibold))
                        .frame(width: 76, height: 76)
                        .background(Palette.sunken, in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("#\(name)").font(.title3.weight(.bold))
                        if let count {
                            Text(count == 1 ? "1 post" : "\(count.compact) posts").font(.subheadline).foregroundStyle(Palette.muted)
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.m)

                PostGrid(posts: posts, isLast: { posts.last?.id == $0.id }, onReachEnd: {
                    Task { await load(more: true) }
                })
                if let error {
                    StatusView(systemImage: "exclamationmark.triangle", title: "Couldn't load posts", message: error)
                } else if count == 0 {
                    StatusView(systemImage: "number", title: "No posts with #\(name) yet")
                }
            }
        }
        .readableContent(Layout.grid)
        .background(Palette.paper)
        .navigationTitle("#\(name)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(more: false) }
    }

    private func load(more: Bool) async {
        guard let service = app.service, !loading else { return }
        if more, nextCursor == nil { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await service.hashtag(name, cursor: more ? nextCursor : nil)
            posts = more ? posts + page.data.filter { new in !posts.contains { $0.id == new.id } } : page.data
            nextCursor = page.nextCursor
            count = page.postsCount
        } catch {
            self.error = app.handle(error)
        }
    }
}

/// A person to follow: photo, name and a Follow button. `followed` runs after following.
private struct SuggestionCard: View {
    var person: UserSummary
    var followed: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var busy = false

    var body: some View {
        VStack(spacing: Space.s) {
            Button { router.push(.profile(person.username)) } label: {
                VStack(spacing: Space.s) {
                    Avatar(url: person.avatarURL, size: 64)
                    UsernameLabel(user: person).lineLimit(1)
                    Text(person.name ?? " ").font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            Button("Follow") { Task { await follow() } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(busy)
                .accessibilityIdentifier("suggest-follow-\(person.username)")
        }
        .frame(width: 128)
        .padding(.vertical, Space.m)
        .background(Palette.surface, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))
    }

    private func follow() async {
        guard let service = app.service else { return }
        busy = true
        defer { busy = false }
        do {
            try await service.setFollowing(true, username: person.username)
            followed()
            app.contentChanged()
        } catch {
            app.handle(error)
        }
    }
}
