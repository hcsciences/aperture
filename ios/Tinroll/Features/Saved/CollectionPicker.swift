import ApertureKit
import SwiftUI

/// Saving a post into one of your collections, or a new one.
struct CollectionPicker: View {
    var post: Post

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var collections: [PostCollection] = []
    @State private var newName = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(collections) { collection in
                        Button {
                            Task { await save(to: collection) }
                        } label: {
                            HStack {
                                Label(collection.name, systemImage: "rectangle.stack")
                                Spacer()
                                if let count = collection.postsCount {
                                    Text("\(count)").foregroundStyle(Palette.muted)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("collection-\(collection.id)")
                    }
                }
                Section {
                    HStack {
                        TextField("New collection", text: $newName)
                            .accessibilityIdentifier("new-collection-name")
                        Button("Create and save") { Task { await createAndSave() } }
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("create-collection")
                    }
                } footer: {
                    Text("Collections are private: only you see them.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(Palette.heart) }
                }
            }
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle("Save to collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collection-picker")
        .task { await load() }
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            collections = try await service.collections()
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func save(to collection: PostCollection) async {
        guard let service = app.service else { return }
        do {
            try await service.save(post.id, to: collection.id)
            app.setSaved(true, on: post, sync: false)
            dismiss()
        } catch {
            self.error = app.handle(error)
        }
    }

    private func createAndSave() async {
        guard let service = app.service else { return }
        do {
            let collection = try await service.createCollection(newName)
            await save(to: collection)
        } catch {
            self.error = app.handle(error)
        }
    }
}
