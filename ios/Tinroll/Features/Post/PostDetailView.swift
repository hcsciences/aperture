import ApertureKit
import SwiftUI

/// One post with its comments and a box to add one.
struct PostDetailView: View {
    var postID: Int
    var initial: Post?

    @Environment(AppModel.self) private var app
    @State private var post: Post?
    @State private var comments: [Comment] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var reporting: ReportTarget?
    @State private var replyingTo: Comment?
    @FocusState private var composing: Bool

    private var actions: CommentActions {
        CommentActions(
            reply: { comment in
                replyingTo = comment
                if draft.isEmpty { draft = "@\(comment.author.username) " }
                composing = true
            },
            like: { comment in Task { await toggleLike(comment) } },
            delete: { comment in Task { await delete(comment) } },
            pin: { comment in Task { await pin(comment) } },
            report: report,
            ownsPost: post?.author.id == app.me?.id)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let binding = Binding($post) {
                    PostCard(post: binding, showsAllComments: true)
                    Divider().overlay(Palette.line)
                    if binding.wrappedValue.commentsDisabled {
                        Text("Comments are turned off.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .padding(Space.l)
                    }
                    // Pinned first, as on the web.
                    ForEach(comments.sorted { $0.isPinned && !$1.isPinned }) { comment in
                        CommentRow(comment: comment, actions: actions)
                        ForEach(comment.replies) { reply in
                            CommentRow(comment: reply, actions: actions).padding(.leading, 44)
                        }
                    }
                } else if let error {
                    StatusView(systemImage: "exclamationmark.triangle", title: "Couldn't open this post", message: error)
                        .padding(.top, 80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.bottom, Space.xl)
        }
        .readableContent(Layout.column)
        .background(Palette.paper)
        .accessibilityIdentifier("post-detail")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(post?.isReel == true ? "Reel" : "Post")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let post, !post.commentsDisabled {
                composer
            }
        }
        .task {
            if post == nil { post = initial }
            await load()
        }
        .reportSheet($reporting) { Task { await load() } }
        .onChange(of: app.contentVersion) { Task { await load() } }
    }

    private func report(_ comment: Comment) {
        reporting = ReportTarget(subject: .comment(comment.id), username: comment.author.username)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let replyingTo {
                HStack {
                    Text("Replying to @\(replyingTo.author.username)").font(.caption).foregroundStyle(Palette.muted)
                    Spacer()
                    Button {
                        self.replyingTo = nil
                        if draft == "@\(replyingTo.author.username) " { draft = "" }
                    } label: {
                        Image(systemName: "xmark").font(.caption)
                    }
                    .accessibilityLabel("Cancel reply")
                }
                .padding(.horizontal, Space.m)
                .padding(.top, Space.s)
            }
            composerField
        }
        .frame(maxWidth: Layout.column)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var composerField: some View {
        HStack(spacing: Space.s) {
            Avatar(url: app.me?.avatarURL, size: 32)
            TextField("Add a comment…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($composing)
                .accessibilityIdentifier("comment-field")
            Button {
                Task { await send() }
            } label: {
                if sending { ProgressView() } else { Text("Post").fontWeight(.semibold) }
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
            .accessibilityIdentifier("send-comment")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            async let fresh = service.post(postID)
            async let list = service.comments(postID: postID)
            let loaded = try await fresh
            app.remember([loaded])
            post = loaded
            comments = (try? await list) ?? []
        } catch {
            if post == nil { self.error = app.handle(error) } else { app.handle(error) }
        }
    }

    private func send() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let service = app.service else { return }
        sending = true
        defer { sending = false }
        do {
            if let parent = replyingTo {
                let reply = try await service.reply(body, to: parent)
                let rootID = parent.parentID ?? parent.id
                if let i = comments.firstIndex(where: { $0.id == rootID }) {
                    comments[i].replies.append(reply)
                    comments[i].repliesCount += 1
                }
            } else {
                comments.append(try await service.addComment(body, postID: postID))
            }
            post?.commentsCount += 1
            draft = ""
            replyingTo = nil
            composing = false
        } catch {
            app.handle(error)
        }
    }

    /// Changes one comment wherever it is, top level or a reply.
    private func update(_ id: Int, _ change: (inout Comment) -> Void) {
        for i in comments.indices {
            if comments[i].id == id { change(&comments[i]) }
            for j in comments[i].replies.indices where comments[i].replies[j].id == id {
                change(&comments[i].replies[j])
            }
        }
    }

    private func toggleLike(_ comment: Comment) async {
        guard let service = app.service else { return }
        let liked = !comment.viewerHasLiked
        update(comment.id) {
            $0.viewerHasLiked = liked
            $0.likesCount += liked ? 1 : -1
        }
        do {
            try await service.setCommentLiked(liked, commentID: comment.id)
        } catch {
            update(comment.id) {
                $0.viewerHasLiked = !liked
                $0.likesCount += liked ? -1 : 1
            }
            app.handle(error)
        }
    }

    private func delete(_ comment: Comment) async {
        guard let service = app.service else { return }
        do {
            try await service.deleteComment(comment.id)
            withAnimation {
                comments.removeAll { $0.id == comment.id }
                for i in comments.indices { comments[i].replies.removeAll { $0.id == comment.id } }
            }
            post?.commentsCount = max(0, (post?.commentsCount ?? 1) - 1 - comment.replies.count)
        } catch {
            app.handle(error)
        }
    }

    private func pin(_ comment: Comment) async {
        guard let service = app.service else { return }
        do {
            try await service.togglePinnedComment(comment.id)
            let pinning = !comment.isPinned
            for i in comments.indices { comments[i].isPinned = pinning && comments[i].id == comment.id }
        } catch {
            app.handle(error)
        }
    }
}

/// What a comment's controls do; the detail view owns the list they change.
struct CommentActions {
    var reply: (Comment) -> Void
    var like: (Comment) -> Void
    var delete: (Comment) -> Void
    var pin: (Comment) -> Void
    var report: (Comment) -> Void
    /// The post is yours: you can pin, and delete anyone's comment.
    var ownsPost: Bool
}

struct CommentRow: View {
    var comment: Comment
    var actions: CommentActions?
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var app

    private var isMine: Bool { comment.author.id == app.me?.id }
    private var canDelete: Bool { actions != nil && (isMine || actions?.ownsPost == true) }
    private var canPin: Bool { actions?.ownsPost == true && comment.parentID == nil }

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Button { router.push(.profile(comment.author.username)) } label: {
                Avatar(url: comment.author.avatarURL, size: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(comment.author.username), open profile")
            VStack(alignment: .leading, spacing: 2) {
                Text(RichText.attributed(comment.body, leading: comment.author.username))
                    .font(.subheadline)
                HStack(spacing: Space.m) {
                    Text(comment.createdAt.shortAge)
                    if comment.likesCount > 0 { Text(comment.likesCount == 1 ? "1 like" : "\(comment.likesCount) likes") }
                    if let actions {
                        Button("Reply") { actions.reply(comment) }
                            .fontWeight(.semibold)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("reply-\(comment.id)")
                    }
                    if comment.isPinned { Label("Pinned", systemImage: "pin.fill") }
                    if comment.author.isAgent { AILabel() }
                }
                .font(.caption)
                .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            if let actions {
                Button { actions.like(comment) } label: {
                    Image(systemName: comment.viewerHasLiked ? "heart.fill" : "heart")
                        .font(.caption)
                        .foregroundStyle(comment.viewerHasLiked ? Palette.heart : Palette.muted)
                        .frame(width: 32, height: 32)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(comment.viewerHasLiked ? "Unlike comment" : "Like comment")
                .accessibilityIdentifier("like-comment-\(comment.id)")
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .contentShape(.rect)
        .contextMenu {
            if let actions {
                if canPin {
                    Button(comment.isPinned ? "Unpin" : "Pin", systemImage: comment.isPinned ? "pin.slash" : "pin") { actions.pin(comment) }
                        .accessibilityIdentifier("pin-comment-action")
                }
                if canDelete {
                    Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(comment) }
                        .accessibilityIdentifier("delete-comment-action")
                }
                if !isMine {
                    Button("Report", systemImage: "exclamationmark.bubble", role: .destructive) { actions.report(comment) }
                        .accessibilityIdentifier("report-comment-action")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment-\(comment.id)")
        .accessibilityAction(named: "Report") { if !isMine { actions?.report(comment) } }
        .accessibilityAction(named: "Delete") { if canDelete { actions?.delete(comment) } }
    }
}
