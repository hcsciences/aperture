import ApertureKit
import ImageIO
import SwiftUI
import UIKit

/// Loads photos from the server with the signed-in token, decodes them at the size they're
/// shown, and keeps recent ones in memory. Media on an Aperture server is private, so plain
/// `AsyncImage` (which can't send the token) won't do.
actor ImagePipeline {
    static let shared = ImagePipeline()

    // NSCache is thread-safe, so `cached(_:maxPixelSize:)` can read it without waiting for the actor.
    nonisolated(unsafe) private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage, Error>] = [:]
    private let session: URLSession

    init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        let config = URLSessionConfiguration.default
        // Responses are marked private; a private cache on the device is allowed. The app's
        // files are protected by the phone's encryption until first unlock.
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        config.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: config)
    }

    /// A picture already decoded at this size, at once: a view showing it again (after a sheet,
    /// a tab switch, a scroll back) draws it in its first frame instead of flashing a placeholder.
    nonisolated func cached(_ url: URL, maxPixelSize: CGFloat) -> UIImage? {
        memory.object(forKey: Self.key(url, maxPixelSize))
    }

    private nonisolated static func key(_ url: URL, _ maxPixelSize: CGFloat) -> NSString {
        "\(url.absoluteString)#\(Int(maxPixelSize))" as NSString
    }

    func image(for url: URL, maxPixelSize: CGFloat, service: any ApertureService) async throws -> UIImage {
        let key = Self.key(url, maxPixelSize)
        if let cached = memory.object(forKey: key) { return cached }
        if let task = inFlight[key as String] { return try await task.value }

        let session = self.session
        let task = Task<UIImage, Error> {
            let data: Data
            if url.isFileURL {
                data = try Data(contentsOf: url, options: .mappedIfSafe)
            } else {
                let request = try await service.imageRequest(for: url)
                let (body, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                data = body
            }
            guard let image = Self.downsample(data, maxPixelSize: maxPixelSize) else {
                throw URLError(.cannotDecodeContentData)
            }
            return image
        }
        inFlight[key as String] = task
        defer { inFlight[key as String] = nil }
        let image = try await task.value
        memory.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        return image
    }

    /// Decodes straight to the needed size with ImageIO, never the full-resolution bitmap.
    nonisolated static func downsample(_ data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// A photo from the server (or a demo drawing), with a quiet placeholder while it loads.
struct RemoteImage: View {
    var url: URL?
    /// The largest side it's shown at, in points.
    var maxSize: CGFloat = 400
    var contentMode: ContentMode = .fill

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    /// The last picture loaded, and for which address (the view can be reused for another).
    @State private var loaded: (url: URL, image: UIImage)?
    @State private var failed = false

    private var pixelSize: CGFloat { maxSize * displayScale }

    /// What to draw now: from memory if it's there, else what this view loaded for this address.
    private var image: UIImage? {
        guard let url else { return nil }
        if let loaded, loaded.url == url { return loaded.image }
        return ImagePipeline.shared.cached(url, maxPixelSize: pixelSize)
    }

    var body: some View {
        if let url, let demo = DemoImage.parse(url) {
            DemoArtwork(seed: demo.seed, label: demo.label)
        } else {
            ZStack {
                Palette.sunken
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else if failed {
                    Image(systemName: "photo")
                        .foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .task(id: url) { await load() }
        }
    }

    private func load() async {
        guard let url, let service = app.service else { return }
        if image != nil { return }
        failed = false
        do {
            let fetched = try await ImagePipeline.shared.image(for: url, maxPixelSize: pixelSize, service: service)
            withAnimation(.easeOut(duration: 0.2)) { loaded = (url, fetched) }
        } catch is CancellationError {
        } catch {
            failed = true
        }
    }
}

/// Demo mode's pictures: a soft gradient from a seed, with a label in the middle, like the
/// server's demo data.
struct DemoArtwork: View {
    var seed: Int
    var label: String

    private static let pairs: [(UInt32, UInt32)] = [
        (0xFF9A8B, 0xFF6A88), (0x667EEA, 0x764BA2), (0xF6D365, 0xFDA085), (0x43E97B, 0x38F9D7),
        (0x4FACFE, 0x00F2FE), (0xFA709A, 0xFEE140), (0x30CFD0, 0x330867), (0xA18CD1, 0xFBC2EB),
        (0xFDA085, 0xF6D365), (0x89F7FE, 0x66A6FF), (0xF093FB, 0xF5576C), (0x5EE7DF, 0xB490CA),
    ]

    var body: some View {
        let pair = Self.pairs[abs(seed) % Self.pairs.count]
        LinearGradient(
            colors: [Color(hex: pair.0), Color(hex: pair.1)], startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .overlay {
            if !label.isEmpty {
                GeometryReader { geo in
                    // One size rule for every picture: a fifth of the width at most, narrowed
                    // for long labels. Avatars show just the initial.
                    let small = geo.size.width < 120
                    let text = small ? String(label.prefix(1)) : label
                    let size = small
                        ? geo.size.height * 0.42
                        : min(geo.size.height * 0.2, geo.size.width * 0.2, geo.size.width * 1.6 / CGFloat(max(text.count, 4)))
                    Text(text)
                        .font(.system(size: size, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.15), radius: size * 0.12, y: 1)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .accessibilityLabel(label.isEmpty ? "Demo picture" : label)
    }
}
