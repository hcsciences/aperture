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
    /// Fill the frame (cropping), or fit inside it (full screen).
    var fills = true
    /// Given the player while this video is the active one, so a full-screen view can take it.
    var handle: VideoHandle?
    /// Sound on or off, kept by the screen (Reels, so it stays on from one reel to the next).
    /// When set, the screen draws its own sound button and this one draws none.
    var soundOn: Bool?

    @Environment(AppModel.self) private var app
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var muted: Bool
    @State private var demoPhase = false
    /// The newest `isActive`. The player loads asynchronously; checking the property after
    /// loading read a stale copy, so a video that came on screen meanwhile never started.
    @State private var wantsPlay = false
    @State private var playing = false

    init(media: MediaItem, loops: Bool = true, isActive: Bool = true, startsMuted: Bool = true,
         fills: Bool = true, handle: VideoHandle? = nil, soundOn: Bool? = nil) {
        self.media = media
        self.loops = loops
        self.isActive = isActive
        self.fills = fills
        self.handle = handle
        self.soundOn = soundOn
        _muted = State(initialValue: soundOn.map { !$0 } ?? startsMuted)
    }

    var body: some View {
        // The frame comes from the container: a filled poster mustn't widen it (on a reel it
        // pushed the caption off the screen's edge).
        Color.clear.overlay {
            if let demo = DemoImage.parse(media.url) {
                DemoArtwork(seed: demo.seed, label: demo.label)
                    .scaleEffect(demoPhase ? 1.12 : 1)
                    .animation(.easeInOut(duration: 6).repeatForever(autoreverses: true), value: demoPhase)
                    .onAppear { demoPhase = true }
            } else {
                RemoteImage(url: media.posterURL ?? media.thumbnailURL, maxSize: 1200)
                if let player {
                    VideoSurface(player: player, fills: fills)
                        .transition(.opacity)
                }
            }
        }
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if player != nil, soundOn == nil {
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
        .onChange(of: soundOn) { _, on in
            guard let on else { return }
            muted = !on
            player?.isMuted = !on
        }
        .onChange(of: isActive, initial: true) { _, active in
            wantsPlay = active
            if active, let player {
                player.play()
                playing = true
                handle?.player = player
            } else if !active {
                player?.pause()
                playing = false
            }
        }
        .accessibilityValue(playing ? "playing" : "paused")
        .onDisappear {
            player?.pause()
            playing = false
        }
    }

    private func prepare() async {
        guard DemoImage.parse(media.url) == nil, let service = app.service else { return }
        do {
            let url = try await service.playableURL(for: media)
            #if DEBUG
            // Tests slow the link down to a phone-on-cellular pace, which is when a video
            // used to come on screen while its player was still loading.
            if let ms = ProcessInfo.processInfo.environment["APERTURE_TEST_VIDEO_DELAY_MS"].flatMap(Int.init) {
                try await Task.sleep(for: .milliseconds(ms))
            }
            #endif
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
            if wantsPlay {
                queue.play()
                playing = true
                handle?.player = queue
            }
        } catch {
            app.handle(error)
        }
    }
}

/// A bare AVPlayerLayer: no controls, fills its frame. Transparent until it draws a frame;
/// `onReady` says when it does.
struct VideoSurface: UIViewRepresentable {
    var player: AVPlayer
    var fills = true
    var onReady: (@MainActor () -> Void)?

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = player
        if let onReady {
            if view.playerLayer.isReadyForDisplay {
                Task { @MainActor in onReady() }
            } else {
                view.readyObservation = view.playerLayer.observe(\.isReadyForDisplay) { layer, _ in
                    guard layer.isReadyForDisplay else { return }
                    Task { @MainActor in onReady() }
                }
            }
        }
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var readyObservation: NSKeyValueObservation?
    }
}

/// Holds the player of the video that's playing in a feed item, so tapping it can open the same
/// player full screen: it carries on from the same moment instead of loading again.
@MainActor
final class VideoHandle {
    weak var player: AVQueuePlayer?
}
