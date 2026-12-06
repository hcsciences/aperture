import ApertureKit
import AVFoundation
import SwiftUI

/// A post in a feed: header, media with its date stamp, actions, likes and caption.
struct PostCard: View {
    @Binding var post: Post
    var showsAllComments = false

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var likeBurst = false
    /// Which photo or video of a multi-item post is showing.
    @State private var page = 0
    @State private var fullScreen: FullScreenVideo?
    @Namespace private var zoom
    @State private var editing = false
    @State private var confirmingDelete = false
    @State private var reporting: ReportTarget?
    @State private var confirmingBlock = false
    @State private var sending = false
    @State private var choosingCollection = false

    private var isMine: Bool { post.author.id == app.me?.id }

    /// The post with the newest like and save state, which another screen may have changed.
    private var shown: Post { app.current(post) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            MediaCarousel(post: post, page: $page, onDoubleTap: { toggleLike(forceOn: true) }) { media, player in
                fullScreen = FullScreenVideo(media: media, player: player)
            }
            // Full screen grows out of this frame, and shrinks back into it.
            .matchedTransitionSource(id: post.id, in: zoom)
                .overlay {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 96))
                        .foregroundStyle(.white)
                        .shadow(radius: 12)
                        .scaleEffect(likeBurst ? 1 : 0.4)
                        .opacity(likeBurst ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            actions
            details
        }
        .padding(.bottom, Space.l)
        // A container, so the elements inside keep their own identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post-\(post.id)")
        .sheet(isPresented: $editing) {
            EditPostView(post: post) { updated in
                let moved = updated.displayAt != post.displayAt
                post = updated
                app.remember([updated])
                // A new date moves it in feeds and on your profile.
                if moved { app.contentChanged() }
            }
        }
        .confirmationDialog("Delete this post?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await remove(archiving: false) } }
                .accessibilityIdentifier("confirm-delete")
        } message: {
            Text("It's removed from your profile and everyone's feeds, with its likes and comments. This can't be undone.")
        }
        .reportSheet($reporting, onBlocked: leftBlockedPost)
        .sheet(isPresented: $sending) { SendPostView(post: post) }
        .sheet(isPresented: $choosingCollection) { CollectionPicker(post: post) }
        .blockConfirmation(username: post.author.username, isPresented: $confirmingBlock, done: leftBlockedPost)
        .fullScreenCover(item: $fullScreen) { video in
            FullScreenVideoView(post: post, video: video) {
                fullScreen = nil
                if !showsAllComments { router.push(.post(post)) }
            }
            .navigationTransition(.zoom(sourceID: post.id, in: zoom))
        }
    }

    private var header: some View {
        HStack(spacing: Space.s) {
            Button {
                router.push(.profile(post.author.username))
            } label: {
                Avatar(url: post.author.avatarURL, size: 32)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    router.push(.profile(post.author.username))
                } label: {
                    UsernameLabel(user: post.author)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(post.author.username), open profile")
                if let location = post.location, !location.isEmpty {
                    // The place opens every post tagged with it.
                    Button {
                        router.push(.location(location))
                    } label: {
                        Text(location).font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(location), see posts from here")
                    .accessibilityIdentifier("location-\(post.id)")
                } else if let audio = post.audioName, post.isReel {
                    Label(audio, systemImage: "music.note").font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            Spacer()
            if post.isScheduled {
                Label("Scheduled", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.stamp)
            }
            if isMine {
                ownerMenu
            } else {
                othersMenu
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private var actions: some View {
        HStack(spacing: Space.l) {
            Button { toggleLike() } label: {
                Image(systemName: shown.viewerHasLiked ? "heart.fill" : "heart")
                    .foregroundStyle(shown.viewerHasLiked ? Palette.heart : Palette.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .sensoryFeedback(.impact(weight: .light), trigger: shown.viewerHasLiked) { _, liked in liked }
            .accessibilityLabel(shown.viewerHasLiked ? "Unlike" : "Like")

            Button { router.push(.post(post)) } label: { Image(systemName: "bubble.right") }
                .accessibilityLabel("Comments")
                .disabled(post.commentsDisabled)

            Button { sending = true } label: { Image(systemName: "paperplane") }
                .accessibilityLabel("Send to someone")
                .accessibilityIdentifier("send-post-\(post.id)")

            Spacer()

            Button { toggleSave() } label: {
                Image(systemName: shown.viewerHasSaved ? "bookmark.fill" : "bookmark")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(shown.viewerHasSaved ? "Remove from saved" : "Save")
            .accessibilityAction(named: "Save to collection") { choosingCollection = true }
            .contextMenu {
                Button("Save to collection…", systemImage: "rectangle.stack.badge.plus") { choosingCollection = true }
            }
        }
        .font(.title3)
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.m)
        .overlay {
            if post.media.count > 1 {
                PageDots(count: post.media.count, current: page)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if !post.hideLikeCount || isMine, shown.likesCount > 0 {
                Button {
                    router.push(.likers(post.id))
                } label: {
                    Text(shown.likesCount == 1 ? "1 like" : "\(shown.likesCount.compact) likes")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows who liked it")
                .accessibilityIdentifier("likes-\(post.id)")
            }
            if let caption = post.caption, !caption.isEmpty {
                ExpandableCaption(text: RichText.attributed(caption, leading: post.author.username),
                                  lineLimit: showsAllComments ? 12 : 3)
                    .font(.subheadline)
            }
            if !showsAllComments, post.commentsCount > 0 {
                Button(post.commentsCount == 1 ? "View 1 comment" : "View all \(post.commentsCount) comments") {
                    router.push(.post(post))
                }
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .buttonStyle(.plain)
            }
            dateLine
        }
        .padding(.horizontal, Space.m)
    }

    /// The date is the point of the post, so it's always written out.
    private var dateLine: some View {
        HStack(spacing: 6) {
            Text(post.displayAt.formatted(date: .long, time: .omitted))
            if post.isScheduled {
                Text("· goes live \(post.displayAt.formatted(date: .omitted, time: .shortened))")
            } else if post.isBackdated {
                Text("· posted \(post.createdAt.shortAge) ago")
            }
            if post.editedAt != nil {
                Text("· edited")
            }
        }
        .font(.caption)
        .foregroundStyle(Palette.muted)
        .padding(.top, 2)
    }

    /// Your own post's "…": edit, archive, share, delete.
    private var ownerMenu: some View {
        Menu {
            Button("Edit", systemImage: "pencil") { editing = true }
                .accessibilityIdentifier("edit-post-action")
            Button(post.isPinned ? "Unpin from profile" : "Pin to profile", systemImage: post.isPinned ? "pin.slash" : "pin") {
                Task { await setPinned(!post.isPinned) }
            }
            .accessibilityIdentifier("pin-post-action")
            Button("Archive", systemImage: "archivebox") { Task { await remove(archiving: true) } }
            if let url = post.url, !app.isDemo {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                .accessibilityIdentifier("delete-post-action")
        } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 32)
        }
        .foregroundStyle(Palette.ink)
        .accessibilityLabel("Post options")
        .accessibilityIdentifier("post-options")
    }

    /// Someone else's post's "…": share, report, block.
    private var othersMenu: some View {
        Menu {
            if let url = post.url, !app.isDemo {
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            Button("Report", systemImage: "exclamationmark.bubble", role: .destructive) {
                reporting = ReportTarget(subject: .post(post.id), username: post.author.username)
            }
            .accessibilityIdentifier("report-post-action")
            Button("Block @\(post.author.username)", systemImage: "hand.raised", role: .destructive) {
                confirmingBlock = true
            }
            .accessibilityIdentifier("block-action")
        } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 32)
        }
        .foregroundStyle(Palette.ink)
        .accessibilityLabel("Post options")
        .accessibilityIdentifier("post-options")
    }

    /// After blocking from a post's page, the post is gone: step back.
    private func leftBlockedPost() {
        if showsAllComments, !router.path.isEmpty { router.path.removeLast() }
    }

    /// Archives or deletes this post, then refreshes the lists it was in, and leaves its page if
    /// that's where you are.
    private func remove(archiving: Bool) async {
        guard let service = app.service else { return }
        do {
            if archiving { try await service.archivePost(post.id) } else { try await service.deletePost(post.id) }
            if showsAllComments, !router.path.isEmpty { router.path.removeLast() }
            app.contentChanged()
        } catch {
            app.handle(error)
        }
    }

    private func setPinned(_ pinned: Bool) async {
        guard let service = app.service else { return }
        do {
            try await service.setPinned(pinned, postID: post.id)
            post.isPinned = pinned
            app.contentChanged()
        } catch {
            app.handle(error)
        }
    }

    private func toggleLike(forceOn: Bool = false) {
        if forceOn {
            withAnimation(.spring(duration: 0.35, bounce: 0.5)) { likeBurst = true }
            Task {
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(.easeOut(duration: 0.2)) { likeBurst = false }
            }
        }
        app.setLiked(forceOn || !shown.viewerHasLiked, on: post)
    }

    private func toggleSave() {
        app.setSaved(!shown.viewerHasSaved, on: post)
    }
}

/// A post's photos and videos, swipeable when there are several, with the date stamp in the
/// corner. Double-tap likes. A video plays while most of it is on screen and it's the item
/// showing.
struct MediaCarousel: View {
    var post: Post
    @Binding var page: Int
    var onDoubleTap: () -> Void
    /// A tap on a video: open it full screen, with the player already playing it if there is one.
    var onOpenVideo: (MediaItem, AVQueuePlayer?) -> Void = { _, _ in }

    @State private var onScreen = false
    @State private var handle = VideoHandle()

    private var current: MediaItem? {
        post.media.count > 1 ? post.media[safe: page] : post.cover
    }

    var body: some View {
        let ratio = post.cover?.feedAspectRatio ?? 1
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if post.media.count > 1 {
                    TabView(selection: $page) {
                        ForEach(Array(post.media.enumerated()), id: \.element.id) { index, item in
                            MediaItemView(item: item, maxSize: 1200, playsVideo: true, isActive: onScreen && page == index, handle: handle)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                } else if let item = post.cover {
                    MediaItemView(item: item, maxSize: 1200, playsVideo: true, isActive: onScreen, handle: handle)
                }
            }
            .clipped()
            .onScrollVisibilityChange(threshold: 0.6) { onScreen = $0 }
            .overlay(alignment: .bottomTrailing) {
                DateStampView(date: post.displayAt, height: 13, style: post.isScheduled ? .outlined : .lit)
                    .padding(Space.m)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if post.media.count > 1 {
                    Text("\(page + 1)/\(post.media.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: .capsule)
                        .foregroundStyle(.white)
                        .padding(Space.m)
                        .accessibilityLabel("Item \(page + 1) of \(post.media.count)")
                } else if post.isReel {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
                        .padding(Space.m)
                        .accessibilityHidden(true)
                }
            }
            .pinchToZoom {
                guard let item = current else { return nil }
                // The sizes MediaItemView and LoopingVideoView draw at, so the cache has them.
                if item.isVideo {
                    return handle.player.map { .video($0) } ?? .image(item.posterURL ?? item.thumbnailURL, maxSize: 1200)
                }
                return .image(item.url, maxSize: 1200)
            }
            .contentShape(.rect)
            .onTapGesture(count: 2, perform: onDoubleTap)
            .onTapGesture {
                if let item = current, item.isVideo { onOpenVideo(item, handle.player) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(current?.altText ?? "\(current?.isVideo == true ? "Video" : "Photo") by \(post.author.username)")
            .accessibilityHint(current?.isVideo == true ? "Opens full screen" : "")
            .accessibilityAction(named: "Like", onDoubleTap)
            .accessibilityIdentifier("media-\(post.id)")
    }
}

/// One photo, or a video: playing when `playsVideo` (pausing while not `isActive`), else its
/// poster.
struct MediaItemView: View {
    var item: MediaItem
    var maxSize: CGFloat
    var playsVideo = false
    var isActive = true
    var handle: VideoHandle?

    var body: some View {
        if item.isVideo, playsVideo {
            LoopingVideoView(media: item, isActive: isActive, handle: handle)
        } else {
            RemoteImage(url: item.isVideo ? (item.posterURL ?? item.thumbnailURL) : item.url, maxSize: maxSize)
        }
    }
}

/// Dots under a multi-item post, one per photo or video, the current one wider and in the
/// action color.
struct PageDots: View {
    var count: Int
    var current: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Palette.action : Palette.muted.opacity(0.35))
                    .frame(width: index == current ? 14 : 6, height: 6)
            }
        }
        .animation(.snappy(duration: 0.25), value: current)
        .accessibilityElement()
        .accessibilityLabel("Item \(current + 1) of \(count)")
    }
}
