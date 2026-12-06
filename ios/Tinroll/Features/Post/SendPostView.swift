import ApertureKit
import SwiftUI

/// Sending a post to people in direct messages, with a note if you like.
struct SendPostView: View {
    var post: Post

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var people: [UserSummary] = []
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PeoplePicker(selection: $people)
                VStack(spacing: Space.s) {
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(Palette.heart)
                    }
                    TextField("Add a note…", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(Space.m)
                        .background(Palette.sunken, in: .rect(cornerRadius: 10))
                        .accessibilityIdentifier("send-note")
                    Button {
                        Task { await send() }
                    } label: {
                        Text(people.count > 1 ? "Send separately" : "Send")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(people.isEmpty || sending)
                    .accessibilityIdentifier("send-post-confirm")
                }
                .padding(Space.l)
                .background(Palette.surface)
            }
            .navigationTitle("Send to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("send-post-sheet")
    }

    private func send() async {
        guard let service = app.service else { return }
        sending = true
        defer { sending = false }
        do {
            try await service.sharePost(post.id, with: people.map(\.username), message: note)
            dismiss()
        } catch {
            self.error = app.handle(error)
        }
    }
}
