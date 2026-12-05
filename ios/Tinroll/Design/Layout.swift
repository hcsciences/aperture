import SwiftUI

/// Widths for wide screens: iPad, and the iPhone Duo open. On a phone each is wider than the
/// screen, so nothing changes there.
enum Layout {
    /// The feed, a post and its comments. About the width of a post on Instagram's web.
    static let column: CGFloat = 600
    /// Profile and Explore grids, with the profile header above.
    static let grid: CGFloat = 935
    /// Lists, forms and message threads.
    static let reading: CGFloat = 680
    /// Reels and stories are portrait video: never wider than this share of their height.
    static let portrait: CGFloat = 9.0 / 16.0
}

extension View {
    /// Centers a scroll view's or list's content at no more than `width`, by widening its content
    /// margins. The view itself still fills the screen, so it scrolls from anywhere and keeps its
    /// own background; on a phone the margins are the system's.
    func readableContent(_ width: CGFloat) -> some View {
        modifier(ReadableContent(width: width))
    }

    /// Fits portrait media (reels, stories) to the available height, centered, with the
    /// container's background on either side. On a phone it fills the screen as before.
    func portraitFrame() -> some View {
        modifier(PortraitFrame())
    }
}

private struct ReadableContent: ViewModifier {
    var width: CGFloat
    @State private var margin: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // nil keeps the system's margins where there is no extra room.
            .contentMargins(.horizontal, margin > 0 ? margin : nil, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available in
                margin = max(0, ((available - width) / 2).rounded())
            }
    }
}

private struct PortraitFrame: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { geo in
            content
                .frame(width: min(geo.size.width, geo.size.height * Layout.portrait), height: geo.size.height)
                .frame(maxWidth: .infinity)
        }
    }
}
