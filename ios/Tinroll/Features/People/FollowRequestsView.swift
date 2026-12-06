import ApertureKit
import SwiftUI

/// People asking to follow your private account: Confirm or Delete each.
struct FollowRequestsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var people: [UserSummary] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var answering: Set<String> = []

    var body: some View {
        List {
            ForEach(people) { person in
                PersonRow(person: person) {
                    HStack(spacing: Space.s) {
                        Button("Confirm") { Task { await answer(person, accept: true) } }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("accept-\(person.username)")
                        Button("Delete") { Task { await answer(person, accept: false) } }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("decline-\(person.username)")
                    }
                    .controlSize(.small)
                    .disabled(answering.contains(person.username))
                }
                .onTapGesture { router.push(.profile(person.username)) }
            }
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .overlay {
            if !loaded {
                ProgressView()
            } else if let error {
                StatusView(systemImage: "exclamationmark.triangle", title: "Couldn't load requests", message: error)
            } else if people.isEmpty {
                StatusView(systemImage: "person.badge.clock", title: "No requests", message: "When someone asks to follow your private account, they'll appear here.")
            }
        }
        .navigationTitle("Follow requests")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("follow-requests")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            people = try await service.followRequests()
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func answer(_ person: UserSummary, accept: Bool) async {
        guard let service = app.service else { return }
        answering.insert(person.username)
        defer { answering.remove(person.username) }
        do {
            try await service.answerFollowRequest(from: person.username, accept: accept)
            withAnimation { people.removeAll { $0.id == person.id } }
            await app.refreshMe()
        } catch {
            self.error = app.handle(error)
        }
    }
}
