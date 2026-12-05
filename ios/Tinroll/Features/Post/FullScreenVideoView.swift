import ApertureKit
import AVFoundation
import SwiftUI

/// A video opened from a post, and the player already playing it in the feed (nil if it hadn't
/// started).
struct FullScreenVideo: Identifiable {
    var media: MediaItem
    var player: AVQueuePlayer?

    var id: Int { media.id }
}

/// A post's video on its own, full screen, with sound: fitted to the screen on black, the
/// caption and like and comment buttons over it. Swipe down or tap the close button to go back;
/// in the feed the video carries on, muted again.
struct FullScreenVideoView: View {
    var post: Post
    var video: FullScreenVideo
    /// The comment button: closes this and opens the post's comments.
    var onComments: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var drag: CGFloat = 0
    @State private var feedWasMuted = true
    @State private var muted = false

    private var shown: Post { app.current(post) }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(drag / 500, 0.7))
                .ignoresSafeArea()
            Group {
                if let player = video.player {
                    VideoSurface(player: player, fills: false)
                } else {
                    LoopingVideoView(media: video.media, startsMuted: false, fills: false)
                }
            }
            .ignoresSafeArea()
            .offset(y: drag)
            .scaleEffect(1 - min(drag / 3000, 0.1))
            .accessibilityLabel(video.media.altText ?? "Video by \(post.author.username)")

            // A shade behind the caption and buttons, down to the screen's edge.
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .frame(height: 300)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .opacity(drag > 0 ? 0 : 1)

            details
                .opacity(drag > 0 ? 0 : 1)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Space.m) {
                if video.player != nil {
                    roundButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: muted ? "Turn sound on" : "Turn sound off") {
                        muted.toggle()
                        video.player?.isMuted = muted
                    }
                }
                roundButton("xmark", label: "Close") { dismiss() }
                    .accessibilityIdentifier("close-video")
            }
            .padding(Space.l)
            .opacity(drag > 0 ? 0 : 1)
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { drag = max(0, $0.translation.height) }
                .onEnded { value in
                    if value.translation.height > 120 || value.predictedEndTranslation.height > 400 {
                        dismiss()
                    } else {
                        withAnimation(.snappy) { drag = 0 }
                    }
                }
        )
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("full-screen-video")
        .onAppear {
            guard let player = video.player else { return }
            feedWasMuted = player.isMuted
            player.isMuted = false
            player.play()
        }
        .onDisappear {
            video.player?.isMuted = feedWasMuted
        }
    }

    private var details: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Avatar(url: post.author.avatarURL, size: 32)
                        UsernameLabel(user: post.author)
                    }
                    if let caption = post.caption, !caption.isEmpty {
                        Text(RichText.attributed(caption, linkColor: .white))
                            .font(.subheadline)
                            .lineLimit(3)
                            .tint(.white)
                    }
                    DateStampView(date: post.displayAt, height: 13, style: post.isScheduled ? .outlined : .lit)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: Space.l) {
                    Button { app.setLiked(!shown.viewerHasLiked, on: post) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: shown.viewerHasLiked ? "heart.fill" : "heart")
                                .font(.title2)
                                .foregroundStyle(shown.viewerHasLiked ? Palette.heart : .white)
                                .contentTransition(.symbolEffect(.replace))
                            if !post.hideLikeCount {
                                Text(shown.likesCount.compact).font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: shown.viewerHasLiked) { _, liked in liked }
                    .accessibilityLabel(shown.viewerHasLiked ? "Unlike" : "Like")

                    if !post.commentsDisabled {
                        Button(action: onComments) {
                            VStack(spacing: 2) {
                                Image(systemName: "bubble.right").font(.title2)
                                Text(post.commentsCount.compact).font(.caption.weight(.semibold))
                            }
                        }
                        .accessibilityLabel("Comments")
                    }
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 4)
            .padding(.horizontal, Space.l)
            .padding(.bottom, Space.xl)
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.45), in: .circle)
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
