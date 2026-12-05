import ApertureKit
import AVKit
import SwiftUI

/// Plays a video from the server. Media is private, so the player gets a short-lived signed
/// link from the server instead of a token; the poster shows until it starts. Demo videos are
/// drawings with a slow pan.
struct LoopingVideoView: View {
    var media: MediaItem
    var loops = true
    var isActive = true

    @Environment(AppModel.self) private var app
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var muted = true
    @State private var demoPhase = false

    var body: some View {
        ZStack {
            if let demo = DemoImage.parse(media.url) {
                DemoArtwork(seed: demo.seed, label: demo.label)
                    .scaleEffect(demoPhase ? 1.12 : 1)
                    .animation(.easeInOut(duration: 6).repeatForever(autoreverses: true), value: demoPhase)
                    .onAppear { demoPhase = true }
            } else {
                RemoteImage(url: media.posterURL ?? media.thumbnailURL, maxSize: 1200)
                if let player {
                    VideoSurface(player: player)
                        .transition(.opacity)
                }
            }
        }
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if player != nil {
                Button {
                    muted.toggle()
                    player?.isMuted = muted
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote)
                        .padding(8)
                        .background(.black.opacity(0.5), in: .circle)
                        .foregroundStyle(.white)
                }
                .padding(Space.m)
                .accessibilityLabel(muted ? "Turn sound on" : "Turn sound off")
            }
        }
        .task(id: media.id) { await prepare() }
        .onChange(of: isActive) { _, active in
            if active { player?.play() } else { player?.pause() }
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func prepare() async {
        guard DemoImage.parse(media.url) == nil, let service = app.service else { return }
        do {
            let url = try await service.playableURL(for: media)
            let item = AVPlayerItem(url: url)
            let queue = AVQueuePlayer()
            queue.isMuted = muted
            queue.preventsDisplaySleepDuringVideoPlayback = true
            if loops {
                looper = AVPlayerLooper(player: queue, templateItem: item)
            } else {
                queue.insert(item, after: nil)
            }
            withAnimation(.easeOut(duration: 0.2)) { player = queue }
            if isActive { queue.play() }
        } catch {
            app.handle(error)
        }
    }
}

/// A bare AVPlayerLayer: no controls, fills its frame.
private struct VideoSurface: UIViewRepresentable {
    var player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
