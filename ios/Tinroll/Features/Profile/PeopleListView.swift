import ApertureKit
import SwiftUI

/// Which people a list shows.
enum PeopleList: String, Hashable {
    case followers
    case following

    var title: String {
        switch self {
        case .followers: "Followers"
        case .following: "Following"
        }
    }
}

/// Someone's followers, or the people they follow. Tap a person for their profile.
struct PeopleListView: View {
    var username: String
    var list: PeopleList

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var people: [UserSummary] = []
    @State private var loaded = false
    @State private var hasMore = true
    @State private var error: String?

    var body: some View {
        List {
            ForEach(people) { person in
                Button { router.push(.profile(person.username)) } label: {
                    HStack(spacing: Space.m) {
                        Avatar(url: person.avatarURL, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            UsernameLabel(user: person)
                            if let name = person.name, !name.isEmpty, name != person.username {
                                Text(name).font(.subheadline).foregroundStyle(Palette.muted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("person-\(person.username)")
                .onAppear {
                    if person.id == people.last?.id, hasMore { Task { await load(more: true) } }
                }
            }
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .accessibilityIdentifier("people-\(list.rawValue)")
        .overlay {
            if loaded, people.isEmpty {
                StatusView(
                    systemImage: "person.2", title: error == nil ? emptyTitle : "Couldn't load this list",
                    message: error)
            } else if !loaded {
                ProgressView()
            }
        }
        .refreshable { await load(more: false) }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(more: false) }
    }

    private var emptyTitle: String {
        switch list {
        case .followers: "No followers yet"
        case .following: "Not following anyone yet"
        }
    }

    private func load(more: Bool) async {
        guard let service = app.service else { return }
        let offset = more ? people.count : 0
        do {
            let page = switch list {
            case .followers: try await service.followers(of: username, offset: offset)
            case .following: try await service.following(of: username, offset: offset)
            }
            if more {
                let known = Set(people.map(\.id))
                people += page.filter { !known.contains($0.id) }
            } else {
                people = page
            }
            hasMore = page.count >= peoplePageSize
            error = nil
        } catch {
            hasMore = false
            self.error = app.handle(error)
        }
        loaded = true
    }
}
