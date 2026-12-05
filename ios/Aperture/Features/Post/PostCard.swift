import ApertureKit
import SwiftUI

/// A post in a feed: header, media with its date stamp, actions, likes and caption.
struct PostCard: View {
    @Binding var post: Post
    var showsAllComments = false

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var likeBurst = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            MediaCarousel(post: post) { toggleLike(forceOn: true) }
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
        .accessibilityIdentifier("post-\(post.id)")
    }

    private var header: some View {
        HStack(spacing: Space.s) {
            Button {
                router.push(.profile(post.author.username))
            } label: {
                HStack(spacing: Space.s) {
                    Avatar(url: post.author.avatarURL, size: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        UsernameLabel(user: post.author)
                        if let location = post.location, !location.isEmpty {
                            Text(location).font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                        } else if let audio = post.audioName, post.isReel {
                            Label(audio, systemImage: "music.note").font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(post.author.username), open profile")
            Spacer()
            if post.isScheduled {
                Label("Scheduled", systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.stamp)
            }
            ShareLink(item: post.url ?? URL(string: "about:blank")!) {
                Image(systemName: "ellipsis").frame(width: 32, height: 32)
            }
            .disabled(post.url == nil || app.isDemo)
            .foregroundStyle(Palette.ink)
            .accessibilityLabel("Share link")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private var actions: some View {
        HStack(spacing: Space.l) {
            Button { toggleLike() } label: {
                Image(systemName: post.viewerHasLiked ? "heart.fill" : "heart")
                    .foregroundStyle(post.viewerHasLiked ? Palette.heart : Palette.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .sensoryFeedback(.impact(weight: .light), trigger: post.viewerHasLiked) { _, liked in liked }
            .accessibilityLabel(post.viewerHasLiked ? "Unlike" : "Like")

            Button { router.push(.post(post)) } label: { Image(systemName: "bubble.right") }
                .accessibilityLabel("Comments")
                .disabled(post.commentsDisabled)

            Spacer()

            Button { toggleSave() } label: {
                Image(systemName: post.viewerHasSaved ? "bookmark.fill" : "bookmark")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(post.viewerHasSaved ? "Remove from saved" : "Save")
        }
        .font(.title3)
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.m)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if !post.hideLikeCount, post.likesCount > 0 {
                Text(post.likesCount == 1 ? "1 like" : "\(post.likesCount.compact) likes")
                    .font(.subheadline.weight(.semibold))
            }
            if let caption = post.caption, !caption.isEmpty {
                Text(RichText.attributed(caption, leading: post.author.username))
                    .font(.subheadline)
                    .lineLimit(showsAllComments ? nil : 3)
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
        }
        .font(.caption)
        .foregroundStyle(Palette.muted)
        .padding(.top, 2)
    }

    private func toggleLike(forceOn: Bool = false) {
        if forceOn {
            withAnimation(.spring(duration: 0.35, bounce: 0.5)) { likeBurst = true }
            Task {
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(.easeOut(duration: 0.2)) { likeBurst = false }
            }
            if post.viewerHasLiked { return }
        }
        let liked = !post.viewerHasLiked
        post.viewerHasLiked = liked
        post.likesCount += liked ? 1 : -1
        Task {
            do {
                try await app.service?.setLiked(liked, postID: post.id)
            } catch {
                post.viewerHasLiked = !liked
                post.likesCount += liked ? -1 : 1
                app.handle(error)
            }
        }
    }

    private func toggleSave() {
        let saved = !post.viewerHasSaved
        post.viewerHasSaved = saved
        Task {
            do {
                try await app.service?.setSaved(saved, postID: post.id)
            } catch {
                post.viewerHasSaved = !saved
                app.handle(error)
            }
        }
    }
}

/// A post's photos and videos, swipeable when there are several, with the date stamp in the
/// corner. Double-tap likes.
struct MediaCarousel: View {
    var post: Post
    var onDoubleTap: () -> Void

    @State private var page = 0

    var body: some View {
        let ratio = post.cover?.feedAspectRatio ?? 1
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if post.media.count > 1 {
                    TabView(selection: $page) {
                        ForEach(Array(post.media.enumerated()), id: \.element.id) { index, item in
                            MediaItemView(item: item, maxSize: 1200).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                } else if let item = post.cover {
                    MediaItemView(item: item, maxSize: 1200)
                }
            }
            .clipped()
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
            .contentShape(.rect)
            .onTapGesture(count: 2, perform: onDoubleTap)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(post.cover?.altText ?? "Photo by \(post.author.username)")
            .accessibilityAction(named: "Like", onDoubleTap)
    }
}

/// One photo, or a video's poster with a play badge (videos play in Reels and in a post).
struct MediaItemView: View {
    var item: MediaItem
    var maxSize: CGFloat
    var playsVideo = false

    var body: some View {
        if item.isVideo, playsVideo {
            LoopingVideoView(media: item)
        } else {
            RemoteImage(url: item.isVideo ? (item.posterURL ?? item.thumbnailURL) : item.url, maxSize: maxSize)
        }
    }
}
