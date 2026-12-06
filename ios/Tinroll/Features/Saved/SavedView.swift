import ApertureKit
import SwiftUI

/// The posts you saved, all together or by collection. Collections are private.
struct SavedView: View {
    @Environment(AppModel.self) private var app
    @State private var collections: [PostCollection] = []
    /// nil: everything saved.
    @State private var selected: PostCollection?
    @State private var posts: [Post] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var naming: Naming?
    @State private var name = ""
    @State private var confirmingDelete = false

    private enum Naming: Identifiable {
        case new, rename(PostCollection)
        var id: String {
            switch self {
            case .new: "new"
            case .rename(let c): "rename-\(c.id)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        chip("All posts", isOn: selected == nil, id: "collection-all") { select(nil) }
                        ForEach(collections) { collection in
                            chip(collection.name, isOn: selected?.id == collection.id, id: "collection-\(collection.id)") {
                                select(collection)
                            }
                        }
                    }
                    .padding(.horizontal, Space.l)
                }
                .scrollIndicators(.hidden)

                PostGrid(posts: posts)
                if loaded, posts.isEmpty {
                    StatusView(
                        systemImage: "bookmark", title: error == nil ? "Nothing saved here" : "Couldn't load saved posts",
                        message: error ?? (selected == nil
                            ? "Tap the bookmark under a post to save it. Only you see what you save."
                            : "Press and hold the bookmark under a post to save it into this collection."))
                        .padding(.top, Space.xl)
                }
            }
            .padding(.top, Space.s)
        }
        .readableContent(Layout.grid)
        .background(Palette.paper)
        .overlay { if !loaded { ProgressView() } }
        .navigationTitle(selected?.name ?? "Saved")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("saved")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New collection", systemImage: "plus") {
                        name = ""
                        naming = .new
                    }
                    .accessibilityIdentifier("new-collection")
                    if let selected {
                        Button("Rename collection", systemImage: "pencil") {
                            name = selected.name
                            naming = .rename(selected)
                        }
                        Button("Delete collection", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Collection options")
                .accessibilityIdentifier("saved-options")
            }
        }
        .alert(naming.map { if case .new = $0 { "New collection" } else { "Rename collection" } } ?? "", isPresented: Binding(
            get: { naming != nil }, set: { if !$0 { naming = nil } }
        )) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                // The alert clears `naming` as it closes, so take it now.
                let request = naming
                Task { await commitName(request) }
            }
        }
        .confirmationDialog("Delete \(selected?.name ?? "")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await deleteSelected() } }
        } message: {
            Text("The posts stay in All posts.")
        }
        .refreshable { await load() }
        .task(id: app.contentVersion) { await load() }
    }

    private func chip(_ title: String, isOn: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Space.m)
                .padding(.vertical, 7)
                .background(isOn ? Palette.ink : Palette.sunken, in: .capsule)
                .foregroundStyle(isOn ? Palette.paper : Palette.ink)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func select(_ collection: PostCollection?) {
        selected = collection
        Task { await loadPosts() }
    }

    private func load() async {
        guard let service = app.service else { return }
        collections = (try? await service.collections()) ?? collections
        if let selected, !collections.contains(where: { $0.id == selected.id }) { self.selected = nil }
        await loadPosts()
    }

    private func loadPosts() async {
        guard let service = app.service else { return }
        do {
            posts = try await service.saved(collectionID: selected?.id)
            app.remember(posts)
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }

    private func commitName(_ naming: Naming?) async {
        guard let service = app.service, let naming else { return }
        do {
            switch naming {
            case .new:
                let created = try await service.createCollection(name)
                collections.append(created)
            case .rename(let collection):
                let renamed = try await service.renameCollection(collection.id, to: name)
                if let i = collections.firstIndex(where: { $0.id == renamed.id }) { collections[i].name = renamed.name }
                selected?.name = renamed.name
            }
        } catch {
            self.error = app.handle(error)
        }
    }

    private func deleteSelected() async {
        guard let service = app.service, let selected else { return }
        do {
            try await service.deleteCollection(selected.id)
            collections.removeAll { $0.id == selected.id }
            select(nil)
        } catch {
            self.error = app.handle(error)
        }
    }
}
