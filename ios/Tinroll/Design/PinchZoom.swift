import ApertureKit
import AVFoundation
import SwiftUI
import UIKit

/// What a view offers to pinch: the picture it shows (its address and the size it's drawn at,
/// which is how the image cache finds the copy already decoded), or the playing video.
enum ZoomSource {
    case image(URL?, maxSize: CGFloat)
    case video(AVPlayer)
}

/// A photo or video being pinched. The root's `ZoomLayer` draws it again above everything,
/// scaled from between the fingers and following them, while the original hides; letting go
/// springs it back into place, as Instagram does.
struct ZoomState {
    enum Content {
        /// The very picture on screen, already decoded, so the copy shows on its first frame.
        case image(UIImage)
        case demo(seed: Int, label: String)
        case video(AVPlayer)
    }

    var content: Content
    /// Whether the copy is drawing. Until then the original stays visible: a new player view
    /// is blank (and transparent) until its first frame, and hiding the original sooner
    /// flashed the screen.
    var ready: Bool
    /// Where the original sits, in global coordinates.
    var frame: CGRect
    /// The point between the fingers when the pinch began, within the frame.
    var anchor: UnitPoint
    var scale: CGFloat = 1
    var offset: CGSize = .zero
}

extension View {
    /// Pinch to zoom whatever `source` says is showing (nil: nothing to zoom).
    func pinchToZoom(_ source: @escaping () -> ZoomSource?) -> some View {
        modifier(PinchToZoom(source: source))
    }
}

private struct PinchToZoom: ViewModifier {
    var source: () -> ZoomSource?

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var frame: CGRect = .zero
    @State private var start: CGPoint = .zero
    @State private var zooming = false
    /// Scroll views under the pinch, held still until it ends.
    @State private var stilled: [UIScrollView] = []

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            // Nearly invisible rather than hidden, so the pinch in progress keeps its touches.
            .opacity(zooming && app.zoom?.ready == true ? 0.001 : 1)
            .gesture(PinchRecognizer(changed: pinched))
    }

    private func pinched(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            guard let shown = content(), frame.width > 0, frame.height > 0 else { return }
            let at = pinch.location(in: nil)
            start = at
            app.zoom = ZoomState(
                content: shown, ready: !isVideo(shown), frame: frame,
                anchor: UnitPoint(x: (at.x - frame.minX) / frame.width, y: (at.y - frame.minY) / frame.height))
            zooming = true
            stilled = scrollViews(above: pinch.view).filter(\.isScrollEnabled)
            stilled.forEach { $0.isScrollEnabled = false }
        case .changed:
            guard zooming else { return }
            let at = pinch.location(in: nil)
            app.zoom?.scale = min(max(pinch.scale, 1), 5)
            app.zoom?.offset = CGSize(width: at.x - start.x, height: at.y - start.y)
        default:
            guard zooming else { return }
            stilled.forEach { $0.isScrollEnabled = true }
            stilled = []
            withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
                app.zoom?.scale = 1
                app.zoom?.offset = .zero
            } completion: {
                app.zoom = nil
                zooming = false
            }
        }
    }

    /// The source as the zoom layer draws it. A picture that isn't decoded yet (still loading)
    /// isn't zoomed: there'd be nothing to show.
    private func content() -> ZoomState.Content? {
        switch source() {
        case .image(let url, let maxSize):
            guard let url else { return nil }
            if let demo = DemoImage.parse(url) { return .demo(seed: demo.seed, label: demo.label) }
            return ImagePipeline.shared.cached(url, maxPixelSize: maxSize * displayScale).map { .image($0) }
        case .video(let player):
            return .video(player)
        case nil:
            return nil
        }
    }

    private func isVideo(_ content: ZoomState.Content) -> Bool {
        if case .video = content { true } else { false }
    }

    private func scrollViews(above view: UIView?) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var next = view?.superview
        while let current = next {
            if let scroll = current as? UIScrollView { found.append(scroll) }
            next = current.superview
        }
        return found
    }
}

/// UIKit's pinch, which (unlike SwiftUI's magnify gesture) reports where the fingers are.
private struct PinchRecognizer: UIGestureRecognizerRepresentable {
    var changed: (UIPinchGestureRecognizer) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        UIPinchGestureRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        changed(recognizer)
    }
}

/// Draws the photo or video being pinched above everything else, over a dimmed screen.
struct ZoomLayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        GeometryReader { _ in
            if let zoom = app.zoom {
                Color.black.opacity(min(0.7, (zoom.scale - 1) * 0.6))
                Group {
                    switch zoom.content {
                    case .image(let image):
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    case .demo(let seed, let label):
                        DemoArtwork(seed: seed, label: label)
                    case .video(let player):
                        VideoSurface(player: player) { app.zoom?.ready = true }
                    }
                }
                .frame(width: zoom.frame.width, height: zoom.frame.height)
                .clipped()
                .scaleEffect(zoom.scale, anchor: zoom.anchor)
                .offset(zoom.offset)
                .position(x: zoom.frame.midX, y: zoom.frame.midY)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
