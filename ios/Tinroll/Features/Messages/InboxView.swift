import ApertureKit
import PhotosUI
import SwiftUI

/// Your conversations, most recent first.
struct InboxView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var conversations: [Conversation] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var composing = false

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
                           message: error ?? "Story replies and messages show up here. Tap the pencil to start a conversation.")
            } else if !loaded {
                ProgressView()
            }
        }
        .refreshable { await load() }
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { composing = true } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New message")
                    .accessibilityIdentifier("new-message")
            }
        }
        .sheet(isPresented: $composing) {
            NewConversationView { conversation in
                router.push(.conversation(conversation))
                Task { await load() }
            }
        }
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
    @State private var reporting: ReportTarget?
    @State private var confirmingBlock = false
    @State private var photo: PhotosPickerItem?

    private static let reactions = ["❤️", "😂", "😮", "😢", "👍", "🔥"]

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
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Block @\(other.username)", systemImage: "hand.raised", role: .destructive) {
                            confirmingBlock = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Conversation options")
                }
            }
        }
        .reportSheet($reporting, onBlocked: leave)
        .blockConfirmation(username: other?.username ?? "", isPresented: $confirmingBlock, done: leave)
        .task { await load() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await sendPhoto(item) }
        }
        .task(id: conversation.id) {
            // Replies arrive while the thread is open (push covers the rest).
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
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.surface, in: .capsule)
                        .overlay(Capsule().strokeBorder(Palette.line))
                        .accessibilityLabel("Reactions: \(message.reactions.map(\.emoji).joined(separator: " "))")
                }
            }
            if !mine { Spacer(minLength: 48) }
        }
        .contentShape(.rect)
        .contextMenu {
            ControlGroup {
                ForEach(Self.reactions, id: \.self) { emoji in
                    Button(emoji) { Task { await react(emoji, to: message) } }
                }
            }
            .controlGroupStyle(.compactMenu)
            if let body = message.body, !body.isEmpty {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = body }
            }
            if mine {
                Button("Unsend", systemImage: "arrow.uturn.backward", role: .destructive) { Task { await unsend(message) } }
                    .accessibilityIdentifier("unsend-action")
            }
            if !mine, let sender = message.sender {
                Button("Report", systemImage: "exclamationmark.bubble", role: .destructive) {
                    reporting = ReportTarget(subject: .message(message.id), username: sender.username)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mine ? "You" : (message.sender?.username ?? "")), \(message.createdAt.shortAge): \(message.body ?? "")")
        .accessibilityAction(named: "Report") {
            if !mine, let sender = message.sender {
                reporting = ReportTarget(subject: .message(message.id), username: sender.username)
            }
        }
        .accessibilityAction(named: "React with a heart") { Task { await react("❤️", to: message) } }
        .accessibilityAction(named: "Unsend") { if mine { Task { await unsend(message) } } }
        .accessibilityIdentifier("message-\(message.id)")
    }

    /// After blocking, the conversation is closed to both of you.
    private func leave() {
        if !router.path.isEmpty { router.path.removeLast() }
    }

    private var composer: some View {
        HStack(spacing: Space.s) {
            PhotosPicker(selection: $photo, matching: .images) {
                Image(systemName: "photo").font(.title3)
            }
            .disabled(sending)
            .accessibilityLabel("Send a photo")
            .accessibilityIdentifier("send-photo")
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
            if sorted != messages { messages = sorted }
            if !loaded, conversation.unread { await app.refreshMe() }
        } catch {
            app.handle(error)
        }
        loaded = true
    }

    private func sendPhoto(_ item: PhotosPickerItem) async {
        guard let service = app.service else { return }
        sending = true
        defer {
            sending = false
            photo = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                let jpeg = ImagePipeline.jpeg(data, maxPixelSize: 2048)
            else { return }
            let media = try await service.upload(jpeg, filename: "photo.jpg", mimeType: "image/jpeg")
            messages.append(try await service.sendPhoto(media.id, conversationID: conversation.id))
        } catch {
            app.handle(error)
        }
    }

    private func react(_ emoji: String, to message: Message) async {
        guard let service = app.service else { return }
        do {
            try await service.reactToMessage(message.id, emoji: emoji)
            await load()
        } catch {
            app.handle(error)
        }
    }

    private func unsend(_ message: Message) async {
        guard let service = app.service else { return }
        do {
            try await service.unsendMessage(message.id)
            withAnimation { messages.removeAll { $0.id == message.id } }
        } catch {
            app.handle(error)
        }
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

/// A conversation opened from a notification, which only carries its ID.
struct ConversationLoader: View {
    var id: Int
    @Environment(AppModel.self) private var app
    @State private var conversation: Conversation?
    @State private var problem: String?

    var body: some View {
        Group {
            if let conversation {
                ThreadView(conversation: conversation)
            } else if let problem {
                StatusView(systemImage: "paperplane", title: "Couldn't open the conversation", message: problem)
            } else {
                ProgressView()
            }
        }
        .task {
            guard let service = app.service else { return }
            do {
                conversation = try await service.conversations().first { $0.id == id }
                if conversation == nil { problem = "It may have been deleted." }
            } catch {
                problem = app.handle(error) ?? ""
            }
        }
    }
}
