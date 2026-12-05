import ApertureKit
import SwiftUI

/// Name, bio, website and privacy. The profile photo and the rest of the settings stay on the
/// web for now.
struct EditProfileView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var bio = ""
    @State private var website = ""
    @State private var isPrivate = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .textContentType(.name)
                TextField("Bio", text: $bio, axis: .vertical)
                    .lineLimit(2...6)
                TextField("Website", text: $website)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                Toggle("Private account", isOn: $isPrivate)
            } footer: {
                Text("Only people you approve can see your posts, stories and followers. Your existing followers keep access.")
            }
            if let error {
                Section { Text(error).foregroundStyle(Palette.heart) }
            }
        }
        .readableContent(Layout.reading)
        .navigationTitle("Edit profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView() } else { Text("Done") }
                }
                .disabled(saving)
            }
        }
        .onAppear {
            guard let me = app.me else { return }
            name = me.name ?? ""
            bio = me.bio ?? ""
            website = me.website ?? ""
            isPrivate = me.isPrivate
        }
    }

    private func save() async {
        guard let service = app.service else { return }
        saving = true
        defer { saving = false }
        do {
            _ = try await service.updateProfile(ProfileChanges(name: name, bio: bio, website: website, isPrivate: isPrivate))
            app.contentChanged()
            dismiss()
        } catch {
            self.error = app.handle(error)
        }
    }
}
