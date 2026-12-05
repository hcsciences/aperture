import ApertureKit
import SwiftUI

/// Reels, full screen, one at a time: swipe up for the next. The visible one plays.
struct ReelsView: View {
    @Environment(AppModel.self) private var app
    @State private var reels = PostListModel()
    @State private var visibleID: Int?
    /// Sound stays on, or off, from one reel to the next.
    @State private var soundOn = false

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach($reels.posts) { $reel in
                    ReelPage(post: $reel, isActive: visibleID == reel.id, soundOn: $soundOn)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(reel.id)
                        .onAppear {
                            if reel.id == reels.posts.last?.id { Task { await reels.loadMore(app: app) } }
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $visibleID)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("reels")
        .background(.black)
        // Top to bottom: each page is the screen's full height, so paging never shows a strip of
        // the next reel above the home indicator (visible on iPad, where the tab bar is at the
        // top). Not the sides: the folded iPhone Duo's tab rail is there and would cover the
        // like and comment buttons.
        .ignoresSafeArea(edges: .vertical)
        .overlay {
            if reels.loadedOnce, reels.posts.isEmpty {
                StatusView(systemImage: "play.rectangle", title: "No reels yet", message: reels.error ?? "Short videos from people you follow show up here.")
                    .foregroundStyle(.white)
            } else if !reels.loadedOnce {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topLeading) {
            Text("Reels")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .shadow(radius: 4)
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .accessibilityAddTraits(.isHeader)
        }
        .environment(\.colorScheme, .dark)
        .task(id: app.contentVersion) {
            if let service = app.service {
                reels.configure { cursor in try await service.reels(cursor: cursor) }
            }
            await reels.reload(app: app)
            if visibleID == nil { visibleID = reels.posts.first?.id }
        }
    }
}

private struct ReelPage: View {
    @Binding var post: Post
    var isActive: Bool
    @Binding var soundOn: Bool

    @Environment(AppModel.self) private var app
    @State private var showingComments = false

    /// The reel with the newest like state, which another screen may have changed.
    private var shown: Post { app.current(post) }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let media = post.cover {
                LoopingVideoView(media: media, isActive: isActive, soundOn: soundOn)
                    .id(media.id)
                    // A tap turns the sound on or off, as in other apps' reels.
                    .contentShape(.rect)
                    .onTapGesture { soundOn.toggle() }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            // A shade at the top, so the white "Reels" title reads on a bright video.
            LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.22))
                .allowsHitTesting(false)
            HStack(alignment: .bottom, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Avatar(url: post.author.avatarURL, size: 32)
                        UsernameLabel(user: post.author)
                    }
                    if let caption = post.caption, !caption.isEmpty {
                        ExpandableCaption(text: RichText.attributed(caption, linkColor: .white), lineLimit: 2, moreColor: .white.opacity(0.8))
                            .font(.subheadline)
                            .tint(.white)
                    }
                    if let audio = post.audioName {
                        Label(audio, systemImage: "music.note").font(.caption).lineLimit(1)
                    }
                    DateStampView(date: post.displayAt, height: 13, style: post.isScheduled ? .outlined : .lit)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: Space.xl) {
                    if post.cover?.isVideo == true {
                        actionButton(soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", count: nil, tint: .white,
                                     label: soundOn ? "Turn sound off" : "Turn sound on") {
                            soundOn.toggle()
                        }
                        .accessibilityIdentifier("reel-sound")
                    }
                    actionButton(shown.viewerHasLiked ? "heart.fill" : "heart", count: post.hideLikeCount ? nil : shown.likesCount, tint: shown.viewerHasLiked ? Palette.heart : .white, label: shown.viewerHasLiked ? "Unlike" : "Like") {
                        toggleLike()
                    }
                    actionButton("bubble.right", count: post.commentsCount, tint: .white, label: "Comments") {
                        showingComments = true
                    }
                    .disabled(post.commentsDisabled)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Space.l)
            .padding(.bottom, 96)
        }
        .clipped()
        // On a wide screen the reel keeps its portrait shape, with black on either side.
        .portraitFrame()
        .sheet(isPresented: $showingComments) {
            NavigationStack {
                PostDetailView(postID: post.id, initial: post)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { showingComments = false }
                        }
                    }
            }
            .environment(Router())
            .presentationDetents([.medium, .large])
        }
    }

    private func actionButton(_ symbol: String, count: Int?, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title2).foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                if let count { Text(count.compact).font(.caption.weight(.semibold)) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func toggleLike() {
        app.setLiked(!shown.viewerHasLiked, on: post)
    }
}
