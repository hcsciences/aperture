import ApertureKit
import SwiftUI

/// Your own posts that aren't on your profile right now: scheduled, drafts and archived, plus a
/// calendar of what went out and what's coming.
struct StudioView: View {
    enum Section: String, CaseIterable, Identifiable {
        case calendar, scheduled, drafts, archived
        var id: String { rawValue }
        var title: String {
            switch self {
            case .calendar: "Calendar"
            case .scheduled: "Scheduled"
            case .drafts: "Drafts"
            case .archived: "Archived"
            }
        }
        var filter: OwnPostsFilter? {
            switch self {
            case .calendar: nil
            case .scheduled: .scheduled
            case .drafts: .draft
            case .archived: .archived
            }
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var section: Section = .calendar
    @State private var posts: [Post] = []
    @State private var calendar: ContentCalendar?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Picker("Show", selection: $section) {
                    ForEach(Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Space.l)
                .accessibilityIdentifier("studio-picker")

                if section == .calendar {
                    calendarList
                } else {
                    postList
                }
            }
            .padding(.vertical, Space.s)
        }
        .readableContent(Layout.reading)
        .background(Palette.paper)
        .overlay { if !loaded { ProgressView() } }
        .navigationTitle("Studio")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("studio")
        .refreshable { await load() }
        .task(id: "\(section.rawValue)-\(app.contentVersion)") { await load() }
    }

    @ViewBuilder
    private var postList: some View {
        if loaded, posts.isEmpty {
            StatusView(systemImage: emptySymbol, title: emptyTitle, message: error ?? emptyMessage)
                .padding(.top, Space.xl)
        }
        LazyVStack(spacing: 0) {
            ForEach(posts) { post in
                row(post)
                Divider().overlay(Palette.line).padding(.leading, 88)
            }
        }
    }

    private func row(_ post: Post) -> some View {
        HStack(spacing: Space.m) {
            Button { router.push(.post(post)) } label: {
                HStack(spacing: Space.m) {
                    RemoteImage(url: post.cover?.previewURL, maxSize: 140)
                        .frame(width: 64, height: 64)
                        .clipShape(.rect(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.caption?.isEmpty == false ? post.caption! : "No caption")
                            .font(.subheadline)
                            .foregroundStyle(post.caption?.isEmpty == false ? Palette.ink : Palette.muted)
                            .lineLimit(2)
                        Text(dateLine(post)).font(.caption).foregroundStyle(post.isScheduled ? Palette.stamp : Palette.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if section == .archived {
                Button("Restore") { Task { await restore(post) } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("restore-\(post.id)")
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studio-post-\(post.id)")
    }

    private func dateLine(_ post: Post) -> String {
        let when = post.displayAt.formatted(date: .abbreviated, time: .shortened)
        switch section {
        case .scheduled: return "Goes live \(when)"
        case .drafts: return "Dated \(post.displayAt.formatted(date: .abbreviated, time: .omitted))"
        default: return when
        }
    }

    @ViewBuilder
    private var calendarList: some View {
        if let calendar {
            let days = Dictionary(grouping: calendar.items) { Calendar.current.startOfDay(for: $0.displayAt) }
            let order = days.keys.sorted(by: >)
            if order.isEmpty {
                StatusView(systemImage: "calendar", title: "Nothing this month", message: "Posts and stories from the last 30 days and the next 60 appear here.")
                    .padding(.top, Space.xl)
            }
            LazyVStack(alignment: .leading, spacing: Space.l) {
                ForEach(order, id: \.self) { day in
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack(spacing: Space.s) {
                            DateStampView(date: day, height: 11, style: day > calendar.now ? .outlined : .lit)
                            if Calendar.current.isDateInToday(day) {
                                Text("Today").font(.caption.weight(.semibold)).foregroundStyle(Palette.action)
                            }
                        }
                        .padding(.horizontal, Space.l)
                        ScrollView(.horizontal) {
                            HStack(spacing: Space.s) {
                                ForEach(days[day] ?? []) { entry in entryTile(entry) }
                            }
                            .padding(.horizontal, Space.l)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
        } else if let error {
            StatusView(systemImage: "calendar.badge.exclamationmark", title: "Couldn't load the calendar", message: error)
                .padding(.top, Space.xl)
        }
    }

    private func entryTile(_ entry: ContentCalendar.Entry) -> some View {
        Group {
            switch entry {
            case .post(let post):
                Button { router.push(.post(post)) } label: {
                    tile(url: post.cover?.previewURL, ratio: 1, badge: post.isScheduled ? "clock.fill" : nil)
                }
                .accessibilityLabel("Post, \(post.displayAt.formatted(date: .omitted, time: .shortened))")
            case .story(let story):
                tile(url: story.media?.previewURL, ratio: 9 / 16, badge: "circle.dashed")
                    .accessibilityLabel("Story, \(story.displayAt.formatted(date: .omitted, time: .shortened))")
            }
        }
        .buttonStyle(.plain)
    }

    private func tile(url: URL?, ratio: CGFloat, badge: String?) -> some View {
        RemoteImage(url: url, maxSize: 200)
            .frame(width: 90 * ratio, height: 90)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Image(systemName: badge).font(.caption2).foregroundStyle(.white).shadow(radius: 2).padding(4)
                }
            }
    }

    private var emptySymbol: String {
        switch section {
        case .scheduled: "clock"
        case .drafts: "doc"
        default: "archivebox"
        }
    }

    private var emptyTitle: String {
        switch section {
        case .scheduled: "Nothing scheduled"
        case .drafts: "No drafts"
        default: "Nothing archived"
        }
    }

    private var emptyMessage: String {
        switch section {
        case .scheduled: "Pick a future date when you post, and it appears on its own."
        case .drafts: "Save a post as a draft to finish it later."
        default: "Archived posts are hidden from your profile until you restore them."
        }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            if let filter = section.filter {
                posts = try await service.ownPosts(filter, cursor: nil).data
            } else {
                calendar = try await service.calendar()
            }
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func restore(_ post: Post) async {
        guard let service = app.service else { return }
        do {
            try await service.unarchivePost(post.id)
            withAnimation { posts.removeAll { $0.id == post.id } }
            app.contentChanged()
        } catch {
            self.error = app.handle(error)
        }
    }
}
