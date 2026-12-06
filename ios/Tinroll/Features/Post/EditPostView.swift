import ApertureKit
import SwiftUI

/// Changes one of your posts: caption, place, the date it shows (earlier backdates it, later
/// schedules it), and whether it takes comments or shows its like count. The photos and videos
/// stay as they are.
struct EditPostView: View {
    var post: Post
    var onSaved: (Post) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var edit: PostEdit
    @State private var saving = false
    @State private var error: String?

    init(post: Post, onSaved: @escaping (Post) -> Void) {
        self.post = post
        self.onSaved = onSaved
        _edit = State(initialValue: PostEdit(post))
    }

    private var changed: Bool { !edit.changes(from: post).isEmpty }
    private var scheduled: Bool { edit.displayAt > .now }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Write a caption… #tags and @people work", text: $edit.caption, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("edit-caption")
                    TextField("Add a place", text: $edit.location)
                }

                Section {
                    DatePicker("Shows on", selection: $edit.displayAt, in: Self.earliest...Self.latest)
                    HStack {
                        Text("Stamp").foregroundStyle(Palette.muted)
                        Spacer()
                        DateStampView(date: edit.displayAt, height: 18, style: scheduled ? .outlined : .lit)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(.black, in: .rect(cornerRadius: 6))
                    }
                } header: {
                    SectionHeader("When")
                } footer: {
                    Text(scheduled
                         ? "A date ahead schedules it: only you can see it until then."
                         : "Feeds and your profile sort it by this date, and it's stamped on the photo.")
                }

                Section {
                    Toggle("Turn off comments", isOn: $edit.commentsDisabled)
                    Toggle("Hide like count", isOn: $edit.hideLikeCount)
                }

                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.heart) }
                }
            }
            .readableContent(Layout.reading)
            .accessibilityIdentifier("edit-post")
            .navigationTitle("Edit post")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving { ProgressView() } else { Text("Save") }
                    }
                    .disabled(!changed || saving)
                    .accessibilityIdentifier("save-post")
                }
            }
        }
    }

    private func save() async {
        guard let service = app.service else { return }
        saving = true
        defer { saving = false }
        do {
            let updated = try await service.updatePost(post, edit)
            onSaved(updated)
            dismiss()
        } catch {
            self.error = app.handle(error)
        }
    }

    private static let earliest = Calendar.current.date(from: DateComponents(year: 1900, month: 1, day: 1))!
    private static var latest: Date { Date.now.addingTimeInterval(86_400 * 365 * 2) }
}
