import ApertureKit
import SwiftUI

/// Who liked a post.
struct LikersView: View {
    var postID: Int

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var people: [UserSummary] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List(people) { person in
            Button { router.push(.profile(person.username)) } label: { PersonRow(person: person) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("person-\(person.username)")
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .overlay {
            if !loaded {
                ProgressView()
            } else if let error {
                StatusView(systemImage: "heart.slash", title: "Couldn't load likes", message: error)
            } else if people.isEmpty {
                StatusView(systemImage: "heart", title: "No likes yet")
            }
        }
        .navigationTitle("Likes")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("likers")
        .task {
            guard let service = app.service else { return }
            do {
                people = try await service.likers(postID: postID)
            } catch {
                self.error = app.handle(error)
            }
            loaded = true
        }
    }
}
