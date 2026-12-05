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
    @FocusState private var composing: Bool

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
                    ForEach(comments) { comment in
                        CommentRow(comment: comment)
                        ForEach(comment.replies) { reply in
                            CommentRow(comment: reply).padding(.leading, 44)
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
    }

    private var composer: some View {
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
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(maxWidth: Layout.column)
        .frame(maxWidth: .infinity)
        .background(.bar)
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
            let comment = try await service.addComment(body, postID: postID)
            comments.append(comment)
            post?.commentsCount += 1
            draft = ""
            composing = false
        } catch {
            app.handle(error)
        }
    }
}

struct CommentRow: View {
    var comment: Comment
    @Environment(Router.self) private var router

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
                    if comment.isPinned { Label("Pinned", systemImage: "pin.fill") }
                    if comment.author.isAgent { AILabel() }
                }
                .font(.caption)
                .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }
}
