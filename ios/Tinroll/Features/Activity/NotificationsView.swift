import ApertureKit
import SwiftUI

/// Likes, comments, follows and mentions, newest first. Opening the list marks them read.
struct NotificationsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var items: [AppNotification] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            ForEach(items) { item in
                Button { open(item) } label: {
                    HStack(alignment: .top, spacing: Space.m) {
                        Avatar(url: item.actor?.avatarURL, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                if let actor = item.actor { UsernameLabel(user: actor) }
                            }
                            Text(item.text)
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                            Text(item.createdAt.shortAge)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: symbol(for: item.type))
                            .foregroundStyle(item.type == "like" ? Palette.heart : Palette.muted)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 2)
                    // The whole row, Spacer included: a plain button is otherwise tappable only
                    // where it draws, which leaves a dead middle on a wide screen.
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(item.read ? Color.clear : Palette.action.opacity(0.06))
            }
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .accessibilityIdentifier("notifications")
        .overlay {
            if loaded, items.isEmpty {
                StatusView(systemImage: "heart", title: error == nil ? "No activity yet" : "Couldn't load activity",
                           message: error ?? "When people like or comment on your posts, you'll see it here.")
            } else if !loaded {
                ProgressView()
            }
        }
        .refreshable { await load() }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func symbol(for type: String) -> String {
        switch type {
        case "like", "comment_like": "heart.fill"
        case "comment", "reply": "bubble.right.fill"
        case "follow", "follow_request", "follow_accept": "person.badge.plus"
        case "mention", "tag": "at"
        case "story_reply", "message": "paperplane.fill"
        default: "bell.fill"
        }
    }

    private func open(_ item: AppNotification) {
        if let postID = item.postID {
            router.push(.postID(postID))
        } else if let actor = item.actor {
            router.push(.profile(actor.username))
        }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            items = try await service.notifications()
            error = nil
            if items.contains(where: { !$0.read }) {
                try? await service.markNotificationsRead()
                await app.refreshMe()
            }
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }
}
