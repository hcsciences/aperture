import ApertureKit
import SwiftUI

/// Your close friends, who see the stories you share with Close friends only. Add anyone you
/// follow; nobody is told when you add or remove them.
struct CloseFriendsView: View {
    @Environment(AppModel.self) private var app
    @State private var friends: [UserSummary] = []
    @State private var following: [UserSummary] = []
    @State private var loaded = false
    @State private var error: String?

    private var others: [UserSummary] {
        let ids = Set(friends.map(\.id))
        return following.filter { !ids.contains($0.id) }
    }

    var body: some View {
        List {
            Section {
                if friends.isEmpty, loaded {
                    Text("No one yet").foregroundStyle(Palette.muted)
                }
                ForEach(friends) { person in
                    PersonRow(person: person, size: 40) {
                        Button("Remove") { Task { await set(person, closeFriend: false) } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("remove-close-friend-\(person.username)")
                    }
                }
            } header: {
                SectionHeader("Close friends")
            } footer: {
                Text("Only they see stories you share with Close friends, marked with a green ring. They aren't told when you add or remove them.")
            }
            if !others.isEmpty {
                Section {
                    ForEach(others) { person in
                        PersonRow(person: person, size: 40) {
                            Button("Add") { Task { await set(person, closeFriend: true) } }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .accessibilityIdentifier("add-close-friend-\(person.username)")
                        }
                    }
                } header: {
                    SectionHeader("People you follow")
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(Palette.heart) }
            }
        }
        .readableContent(Layout.reading)
        .overlay { if !loaded { ProgressView() } }
        .navigationTitle("Close friends")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("close-friends")
        .task { await load() }
    }

    private func load() async {
        guard let service = app.service, let me = app.me else { return }
        do {
            async let list = service.closeFriends()
            async let follows = service.following(of: me.username, offset: 0)
            friends = try await list
            following = try await follows
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func set(_ person: UserSummary, closeFriend: Bool) async {
        guard let service = app.service else { return }
        do {
            try await service.setCloseFriend(closeFriend, username: person.username)
            withAnimation {
                if closeFriend { friends.append(person) } else { friends.removeAll { $0.id == person.id } }
            }
        } catch {
            self.error = app.handle(error)
        }
    }
}
