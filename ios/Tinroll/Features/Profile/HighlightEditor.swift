import ApertureKit
import SwiftUI

/// Making a highlight from your past stories, or changing one: a title and the stories in it.
struct HighlightEditor: View {
    enum Mode: Identifiable {
        case new
        case edit(Highlight)

        var id: String {
            switch self {
            case .new: "new"
            case .edit(let h): "edit-\(h.id)"
            }
        }
    }

    var mode: Mode
    var saved: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var archive: [Story] = []
    @State private var selected: [Int] = []
    @State private var loaded = false
    @State private var saving = false
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 2)]

    private var original: Highlight? {
        if case .edit(let h) = mode { h } else { nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    TextField("Highlight name", text: $title)
                        .font(.headline)
                        .padding(Space.m)
                        .background(Palette.sunken, in: .rect(cornerRadius: 10))
                        .accessibilityIdentifier("highlight-title")
                    Text("Choose stories").font(.subheadline.weight(.semibold))
                    if loaded, archive.isEmpty {
                        StatusView(systemImage: "clock.arrow.circlepath", title: "No stories yet", message: "Stories you share are kept here after they expire, ready for a highlight.")
                    }
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(archive) { story in
                            storyTile(story)
                        }
                    }
                    if let error {
                        Text(error).foregroundStyle(Palette.heart).font(.footnote)
                    }
                }
                .padding(Space.l)
            }
            .readableContent(Layout.grid)
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle(original == nil ? "New highlight" : "Edit highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(original == nil ? "Add" : "Save") { Task { await save() } }
                        .disabled(saving || selected.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("save-highlight")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("highlight-editor")
        .task { await load() }
    }

    private func storyTile(_ story: Story) -> some View {
        let isSelected = selected.contains(story.id)
        return Button {
            if isSelected { selected.removeAll { $0 == story.id } } else { selected.append(story.id) }
        } label: {
            Color.clear
                .aspectRatio(9 / 16, contentMode: .fit)
                .overlay { RemoteImage(url: story.media?.previewURL, maxSize: 200) }
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    DateStampView(date: story.displayAt, height: 8, style: .lit).padding(5)
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Palette.action : .white)
                        .background(Circle().fill(isSelected ? .white : .black.opacity(0.2)))
                        .padding(6)
                }
                .opacity(isSelected ? 1 : 0.85)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Story from \(story.displayAt.formatted(date: .long, time: .omitted))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("archive-story-\(story.id)")
    }

    private func load() async {
        guard let service = app.service else { return }
        if let original {
            title = original.title
            selected = original.stories.map(\.id)
        }
        do {
            archive = try await service.storyArchive()
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func save() async {
        guard let service = app.service else { return }
        saving = true
        defer { saving = false }
        let name = title.trimmingCharacters(in: .whitespaces)
        do {
            if let original {
                let before = Set(original.stories.map(\.id))
                let after = Set(selected)
                _ = try await service.updateHighlight(
                    original.id, title: name == original.title ? nil : name,
                    adding: selected.filter { !before.contains($0) }, removing: before.subtracting(after).sorted())
            } else {
                _ = try await service.createHighlight(title: name, storyIDs: selected)
            }
            saved()
            dismiss()
        } catch {
            self.error = app.handle(error)
        }
    }
}
