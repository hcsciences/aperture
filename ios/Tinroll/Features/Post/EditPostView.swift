import ApertureKit
import SwiftUI

/// Changes one of your posts: caption, place, the date it shows (earlier backdates it, later
/// schedules it), and whether it takes comments or shows its like count. A carousel's items can
/// be reordered or removed (at least one stays), as on Instagram; new ones can't be added.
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
    private var kept: [MediaItem] {
        edit.mediaIDs.compactMap { id in post.media.first { $0.id == id } }
    }
    private var removedCount: Int { post.media.count - edit.mediaIDs.count }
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

                if post.media.count > 1 {
                    mediaSection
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
            // `.contain` first, or this identifier hides the rows' own.
            .accessibilityElement(children: .contain)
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

    private var mediaSection: some View {
        Section {
            ForEach(Array(kept.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: Space.m) {
                    MediaItemView(item: item, maxSize: 120)
                        .frame(width: 52, height: 52)
                        .clipShape(.rect(cornerRadius: 6))
                    Text("\(index + 1)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                    Spacer()
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel("Move earlier")
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == kept.count - 1)
                        .accessibilityLabel("Move later")
                    Button(role: .destructive) { remove(item.id) } label: { Image(systemName: "trash") }
                        .disabled(kept.count == 1)
                        .accessibilityLabel("Remove")
                        .accessibilityIdentifier("remove-media-\(item.id)")
                }
                .buttonStyle(.borderless)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(item.isVideo ? "Video" : "Photo") \(index + 1) of \(kept.count)")
                .accessibilityIdentifier("edit-media-\(item.id)")
            }
            .onMove { from, to in edit.mediaIDs.move(fromOffsets: from, toOffset: to) }
            .onDelete { offsets in
                guard kept.count - offsets.count >= 1 else { return }
                edit.mediaIDs.remove(atOffsets: offsets)
            }
        } header: {
            SectionHeader("Photos and videos")
        } footer: {
            Text(removedCount > 0
                 ? "\(removedCount == 1 ? "1 item" : "\(removedCount) items") will be deleted when you save. Likes and comments stay."
                 : "Reorder or remove items. A post keeps at least one.")
        }
    }

    private func move(_ index: Int, by step: Int) {
        let to = index + step
        guard edit.mediaIDs.indices.contains(index), edit.mediaIDs.indices.contains(to) else { return }
        withAnimation { edit.mediaIDs.swapAt(index, to) }
    }

    private func remove(_ id: Int) {
        guard edit.mediaIDs.count > 1 else { return }
        withAnimation { edit.mediaIDs.removeAll { $0 == id } }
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
