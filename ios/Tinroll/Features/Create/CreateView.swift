import ApertureKit
import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The composer: pick photos or a video, write a caption, choose the date it shows (now, a
/// past day, or a scheduled time) and share it as a post or a story.
struct CreateView: View {
    enum Destination: String, CaseIterable, Identifiable {
        case post = "Post", story = "Story"
        var id: Self { self }
    }

    enum When: String, CaseIterable, Identifiable {
        case now = "Now", backdate = "Backdate", schedule = "Schedule"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var destination: Destination
    @State private var selection: [PhotosPickerItem] = []
    @State private var picked: [PickedMedia] = []
    @State private var caption = ""
    @State private var location = ""
    @State private var when: When = .now
    @State private var backdate = Date.now.addingTimeInterval(-86_400 * 365)
    @State private var scheduled = Date.now.addingTimeInterval(86_400)
    @State private var closeFriendsOnly = false
    @State private var progress: String?
    @State private var error: String?
    @State private var posted = false

    init(startAs destination: Destination = .post) {
        _destination = State(initialValue: destination)
    }

    private var maxItems: Int { destination == .post ? 10 : 1 }
    private var displayAt: Date? {
        switch when {
        case .now: nil
        case .backdate: backdate
        case .schedule: scheduled
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Share as", selection: $destination) {
                        ForEach(Destination.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    mediaStrip
                    let pickerTitle = picked.isEmpty ? "Choose photos or a video" : "Change selection"
                    PhotosPicker(
                        selection: $selection, maxSelectionCount: maxItems, selectionBehavior: .ordered,
                        matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible
                    ) {
                        Label(pickerTitle, systemImage: "photo.on.rectangle.angled")
                    }
                    .accessibilityIdentifier("choose-media")
                } footer: {
                    Text(destination == .post ? "Up to 10 photos and videos. Swipe through them in the feed." : "One photo or video. Stories disappear after a day unless you add them to a highlight on the web.")
                }

                Section {
                    TextField(destination == .post ? "Write a caption… #tags and @people work" : "Add text", text: $caption, axis: .vertical)
                        .lineLimit(3...8)
                    if destination == .post {
                        TextField("Add a place", text: $location)
                    } else {
                        Toggle("Close friends only", isOn: $closeFriendsOnly)
                    }
                }

                Section {
                    Picker("Date", selection: $when) {
                        ForEach(When.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    switch when {
                    case .now:
                        EmptyView()
                    case .backdate:
                        DatePicker("Show it on", selection: $backdate, in: Self.earliest...Date.now, displayedComponents: [.date])
                    case .schedule:
                        DatePicker("Goes live", selection: $scheduled, in: Date.now.addingTimeInterval(300)...Self.latest)
                    }
                    HStack {
                        Text("Stamp").foregroundStyle(Palette.muted)
                        Spacer()
                        DateStampView(date: displayAt ?? .now, height: 18, style: when == .schedule ? .outlined : .lit)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(.black, in: .rect(cornerRadius: 6))
                    }
                } header: {
                    SectionHeader("When")
                } footer: {
                    switch when {
                    case .now: Text("Shows with today's date.")
                    case .backdate: Text("Sorted in feeds and on your profile by this date, with this date stamped on the photo.")
                    case .schedule: Text("Only you can see it until then. Your server publishes it on time even when your phone is off.")
                    }
                }

                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.heart) }
                }
            }
            .accessibilityIdentifier("composer")
            .readableContent(Layout.reading)
            .navigationTitle(destination == .post ? "New post" : "New story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(progress != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(shareTitle) {
                        Task { await share() }
                    }
                    .disabled(picked.isEmpty || progress != nil || picked.contains { $0.data == nil })
                    .accessibilityIdentifier("share")
                }
            }
            .overlay {
                if let progress {
                    VStack(spacing: Space.m) {
                        ProgressView()
                        Text(progress).font(.subheadline)
                    }
                    .padding(Space.xl)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .interactiveDismissDisabled(progress != nil || !picked.isEmpty)
            .sensoryFeedback(.success, trigger: posted)
            .onChange(of: selection) { _, items in
                Task { await loadSelection(items) }
            }
            .onChange(of: destination) { _, _ in
                if picked.count > maxItems {
                    selection = Array(selection.prefix(maxItems))
                }
            }
        }
    }

    private var shareTitle: String {
        switch when {
        case .schedule: "Schedule"
        default: "Share"
        }
    }

    private static let earliest = Calendar.current.date(from: DateComponents(year: 1900, month: 1, day: 1))!
    private static var latest: Date { Date.now.addingTimeInterval(86_400 * 365 * 2) }

    @ViewBuilder
    private var mediaStrip: some View {
        if !picked.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(picked) { item in
                        ZStack {
                            Palette.sunken
                            if let preview = item.preview {
                                Image(uiImage: preview).resizable().scaledToFill()
                            } else {
                                ProgressView()
                            }
                        }
                        .frame(width: 96, height: 120)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay(alignment: .topTrailing) {
                            if item.isVideo {
                                Image(systemName: "video.fill").font(.caption).foregroundStyle(.white).shadow(radius: 3).padding(6)
                            }
                        }
                        .accessibilityLabel(item.isVideo ? "Video" : "Photo")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets(top: Space.m, leading: Space.l, bottom: Space.m, trailing: Space.l))
        }
    }

    private func loadSelection(_ items: [PhotosPickerItem]) async {
        error = nil
        picked = items.map { PickedMedia(id: $0.itemIdentifier ?? UUID().uuidString, isVideo: $0.supportedContentTypes.contains { $0.conforms(to: .movie) }) }
        for (index, item) in items.enumerated() {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let type = item.supportedContentTypes.first
                guard picked.indices.contains(index) else { return }
                picked[index].data = data
                picked[index].mimeType = type?.preferredMIMEType ?? "application/octet-stream"
                picked[index].filename = "upload.\(type?.preferredFilenameExtension ?? "bin")"
                if picked[index].isVideo {
                    picked[index].preview = await Self.videoThumbnail(data, ext: type?.preferredFilenameExtension ?? "mov")
                } else {
                    picked[index].preview = ImagePipeline.downsample(data, maxPixelSize: 360)
                }
            } catch {
                self.error = "Couldn't open one of those. \(error.localizedDescription)"
            }
        }
    }

    private func share() async {
        guard let service = app.service else { return }
        error = nil
        do {
            var mediaIDs: [Int] = []
            for (index, item) in picked.enumerated() {
                guard let data = item.data else { continue }
                progress = picked.count > 1 ? "Uploading \(index + 1) of \(picked.count)…" : "Uploading…"
                let media = try await service.upload(data, filename: item.filename, mimeType: item.mimeType)
                mediaIDs.append(media.id)
            }
            progress = when == .schedule ? "Scheduling…" : "Sharing…"
            switch destination {
            case .post:
                _ = try await service.createPost(PostDraft(mediaIDs: mediaIDs, caption: caption, location: location, displayAt: displayAt))
            case .story:
                guard let first = mediaIDs.first else { return }
                _ = try await service.createStory(StoryDraft(mediaID: first, caption: caption, closeFriendsOnly: closeFriendsOnly, displayAt: displayAt))
            }
            posted = true
            progress = nil
            app.contentChanged()
            dismiss()
        } catch {
            progress = nil
            self.error = app.handle(error)
        }
    }

    /// The first frame of a picked video, for the preview strip.
    private static func videoThumbnail(_ data: Data, ext: String) async -> UIImage? {
        let url = FileManager.default.temporaryDirectory.appending(path: "preview-\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 360, height: 360)
            let (image, _) = try await generator.image(at: .zero)
            return UIImage(cgImage: image)
        } catch {
            return nil
        }
    }
}

struct PickedMedia: Identifiable {
    var id: String
    var isVideo: Bool
    var data: Data?
    var mimeType = "application/octet-stream"
    var filename = "upload.bin"
    var preview: UIImage?
}
