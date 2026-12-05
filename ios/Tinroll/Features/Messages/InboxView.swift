import ApertureKit
import SwiftUI

/// Your conversations, most recent first.
struct InboxView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var conversations: [Conversation] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            ForEach(conversations) { conversation in
                Button { router.push(.conversation(conversation)) } label: {
                    row(conversation)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conversation-\(conversation.id)")
            }
        }
        .listStyle(.plain)
        .readableContent(Layout.reading)
        .accessibilityIdentifier("inbox")
        .overlay {
            if loaded, conversations.isEmpty {
                StatusView(systemImage: "paperplane", title: error == nil ? "No messages yet" : "Couldn't load messages",
                           message: error ?? "Story replies and messages show up here. Start a conversation from someone's profile on the web.")
            } else if !loaded {
                ProgressView()
            }
        }
        .refreshable { await load() }
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func row(_ conversation: Conversation) -> some View {
        let other = conversation.otherParticipant(me: app.me?.id)
        return HStack(spacing: Space.m) {
            Avatar(url: other?.avatarURL, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(conversation.isGroup ? conversation.title : (other?.username ?? conversation.title))
                        .font(.subheadline.weight(conversation.unread ? .bold : .semibold))
                        .lineLimit(1)
                    if other?.isAgent == true, !conversation.isGroup { AILabel() }
                }
                HStack(spacing: 4) {
                    Text(preview(conversation.lastMessage))
                        .lineLimit(1)
                    if let at = conversation.lastMessageAt {
                        Text("· \(at.shortAge)")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(conversation.unread ? Palette.ink : Palette.muted)
            }
            Spacer(minLength: 0)
            if conversation.unread {
                Circle().fill(Palette.action).frame(width: 9, height: 9).accessibilityLabel("Unread")
            }
        }
        .padding(.vertical, 2)
        // The whole row, Spacer included: a plain button is otherwise tappable only where it
        // draws, which leaves a dead middle on a wide screen.
        .contentShape(.rect)
    }

    private func preview(_ message: Message?) -> String {
        guard let message else { return "Say hi" }
        let mine = message.sender?.id == app.me?.id
        let text: String =
            if let body = message.body, !body.isEmpty { body }
            else if message.sharedPost != nil { "Shared a post" }
            else if message.storyID != nil { "Replied to a story" }
            else if message.media != nil { "Sent a photo" }
            else { "Message" }
        return mine ? "You: \(text)" : text
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            conversations = try await service.conversations()
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        loaded = true
    }
}

/// One conversation: messages as bubbles, newest at the bottom, and a box to reply.
struct ThreadView: View {
    var conversation: Conversation

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var loaded = false

    private var other: UserSummary? { conversation.otherParticipant(me: app.me?.id) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s) {
                ForEach(messages) { message in
                    bubble(message)
                        .id(message.id)
                }
            }
            .padding(Space.m)
        }
        .readableContent(Layout.reading)
        .defaultScrollAnchor(.bottom)
        .accessibilityIdentifier("thread")
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.paper)
        .overlay {
            if !loaded { ProgressView() }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(conversation.isGroup ? conversation.title : (other?.username ?? conversation.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let other, !conversation.isGroup {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.push(.profile(other.username)) } label: {
                        Avatar(url: other.avatarURL, size: 28)
                    }
                    .accessibilityLabel("Open \(other.username)'s profile")
                }
            }
        }
        .task { await load() }
        .task(id: conversation.id) {
            // Without push yet, check for replies every few seconds while the thread is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                await load()
            }
        }
    }

    private func bubble(_ message: Message) -> some View {
        let mine = message.sender?.id == app.me?.id
        return HStack(alignment: .bottom, spacing: Space.s) {
            if mine { Spacer(minLength: 48) } else if conversation.isGroup {
                Avatar(url: message.sender?.avatarURL, size: 24)
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if message.storyID != nil {
                    Label(mine ? "You replied to their story" : "Replied to your story", systemImage: "circle.dashed")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                if let shared = message.sharedPost {
                    Button { router.push(.postID(shared.id)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(shared.author?.username ?? "Post", systemImage: "photo")
                                .font(.caption.weight(.semibold))
                            if let caption = shared.caption, !caption.isEmpty {
                                Text(caption).font(.caption).lineLimit(2)
                            }
                        }
                        .padding(Space.m)
                        .background(Palette.surface, in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line))
                    }
                    .buttonStyle(.plain)
                }
                if let media = message.media {
                    RemoteImage(url: media.previewURL, maxSize: 240)
                        .frame(width: 200, height: 200)
                        .clipShape(.rect(cornerRadius: 16))
                }
                if let body = message.body, !body.isEmpty {
                    Text(RichText.attributed(body))
                        .font(.body)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .foregroundStyle(mine ? Palette.actionInk : Palette.ink)
                        .background(mine ? Palette.action : Palette.sunken, in: .rect(cornerRadius: 20))
                        .tint(mine ? Palette.actionInk : Palette.action)
                }
                if !message.reactions.isEmpty {
                    Text(message.reactions.map(\.emoji).joined())
                        .font(.caption)
                }
            }
            if !mine { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mine ? "You" : (message.sender?.username ?? "")), \(message.createdAt.shortAge): \(message.body ?? "")")
    }

    private var composer: some View {
        HStack(spacing: Space.s) {
            TextField("Message…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, Space.l)
                .padding(.vertical, 10)
                .background(Palette.sunken, in: .rect(cornerRadius: 22))
                .accessibilityIdentifier("message-field")
            Button {
                Task { await send() }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(maxWidth: Layout.reading)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func load() async {
        guard let service = app.service else { return }
        do {
            let page = try await service.messages(conversationID: conversation.id)
            let sorted = page.data.sorted { $0.createdAt < $1.createdAt }
            if sorted.map(\.id) != messages.map(\.id) { messages = sorted }
            if !loaded, conversation.unread { await app.refreshMe() }
        } catch {
            app.handle(error)
        }
        loaded = true
    }

    private func send() async {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let service = app.service else { return }
        sending = true
        defer { sending = false }
        do {
            let message = try await service.sendMessage(body, conversationID: conversation.id)
            messages.append(message)
            draft = ""
        } catch {
            app.handle(error)
        }
    }
}
