import ApertureKit
import PhotosUI
import SwiftUI

/// Profile photo, name, bio, website and privacy. The rest of the settings stay on the web.
struct EditProfileView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var bio = ""
    @State private var website = ""
    @State private var isPrivate = false
    @State private var saving = false
    @State private var error: String?
    @State private var photo: PhotosPickerItem?
    @State private var uploadingPhoto = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    let pickerTitle = uploadingPhoto ? "Uploading…" : "Change photo"
                    VStack(spacing: Space.s) {
                        Avatar(url: app.me?.avatarURL, size: 88)
                            .overlay { if uploadingPhoto { ProgressView().tint(.white) } }
                            .accessibilityHidden(true)
                        PhotosPicker(selection: $photo, matching: .images) {
                            Text(pickerTitle).font(.subheadline.weight(.semibold))
                        }
                        .disabled(uploadingPhoto)
                        .accessibilityIdentifier("change-photo")
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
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
                Section { Text(error).foregroundStyle(Palette.heart).accessibilityIdentifier("edit-profile-error") }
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
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await upload(item) }
        }
        .onAppear {
            guard let me = app.me else { return }
            name = me.name ?? ""
            bio = me.bio ?? ""
            website = me.website ?? ""
            isPrivate = me.isPrivate
        }
    }

    private func upload(_ item: PhotosPickerItem) async {
        guard let service = app.service else { return }
        uploadingPhoto = true
        defer {
            uploadingPhoto = false
            photo = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                let jpeg = ImagePipeline.jpeg(data, maxPixelSize: 1024)
            else {
                error = "Couldn't open that photo."
                return
            }
            _ = try await service.setAvatar(jpeg, mimeType: "image/jpeg")
            app.contentChanged()
        } catch {
            self.error = app.handle(error)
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
