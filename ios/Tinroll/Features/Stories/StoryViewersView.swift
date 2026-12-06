import ApertureKit
import SwiftUI

/// Who saw one of your stories, newest first, with any emoji they sent.
struct StoryViewersView: View {
    var story: Story

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var viewers: [StoryViewing] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(viewers) { viewer in
                PersonRow(person: viewer.user, size: 40) {
                    HStack(spacing: Space.s) {
                        if let reaction = viewer.reaction { Text(reaction).font(.title3) }
                        Text(viewer.viewedAt.shortAge).font(.caption).foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityIdentifier("viewer-\(viewer.user.username)")
            }
            .listStyle(.plain)
            .overlay {
                if !loaded {
                    ProgressView()
                } else if let error {
                    StatusView(systemImage: "eye.slash", title: "Couldn't load viewers", message: error)
                } else if viewers.isEmpty {
                    StatusView(systemImage: "eye", title: "No views yet", message: "People who see this story appear here.")
                }
            }
            .navigationTitle(viewers.isEmpty ? "Viewers" : "\(viewers.count) viewers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story-viewers-sheet")
        .task {
            guard let service = app.service else { return }
            do {
                viewers = try await service.storyViewers(story.id)
            } catch {
                self.error = app.handle(error)
            }
            loaded = true
        }
    }
}
