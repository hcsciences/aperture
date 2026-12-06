import ApertureKit
import SwiftUI

/// The people you've blocked, each with Unblock.
struct BlockedAccountsView: View {
    @Environment(AppModel.self) private var app
    @State private var people: [UserSummary] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            ForEach(people) { person in
                HStack(spacing: Space.m) {
                    Avatar(url: person.avatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.username).font(.subheadline.weight(.semibold))
                        if let name = person.name, !name.isEmpty {
                            Text(name).font(.footnote).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer()
                    Button("Unblock") {
                        Task {
                            if await app.setBlocked(false, username: person.username) {
                                people.removeAll { $0.id == person.id }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("unblock-\(person.username)")
                }
            }
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if let error {
                StatusView(systemImage: "exclamationmark.triangle", title: "Couldn't load", message: error)
            } else if people.isEmpty {
                StatusView(systemImage: "hand.raised", title: "No one blocked", message: "Block someone from the … menu on their profile or posts.")
            }
        }
        .readableContent(Layout.reading)
        .navigationTitle("Blocked")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("blocked-accounts")
        .task { await load() }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            people = try await service.blockedAccounts()
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }
}
