import ApertureKit
import SwiftUI

/// What to open the story viewer on: the tray's people (moving on to the next person when one's
/// stories end), or a fixed list such as a highlight.
struct StoryStart: Identifiable {
    enum Source {
        case users([String])
        case stories([Story], title: String)
    }

    let id = UUID()
    var source: Source
    var index: Int
}

/// Full-screen stories: tap the right side for the next, the left for the previous, hold to
/// pause, swipe down to close. Each photo shows for five seconds.
struct StoryViewer: View {
    var start: StoryStart

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var people: [String] = []
    @State private var personIndex = 0
    @State private var stories: [Story] = []
    @State private var storyIndex = 0
    @State private var progress: Double = 0
    @State private var paused = false
    @State private var reply = ""
    @State private var dragOffset: CGFloat = 0
    @State private var sentReply = false
    @FocusState private var replyFocused: Bool

    private let duration: Double = 5
    private var current: Story? { stories.indices.contains(storyIndex) ? stories[storyIndex] : nil }
    private var isHighlight: Bool { if case .stories = start.source { true } else { false } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let story = current {
                storyMedia(story)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(alignment: .top) { chrome(story) }
                    .overlay(alignment: .bottom) { footer(story) }
                    .overlay(alignment: .bottomTrailing) {
                        DateStampView(date: story.displayAt, height: 15)
                            .padding(.trailing, Space.l)
                            .padding(.bottom, isHighlight || story.author.id == app.me?.id ? Space.xl : 84)
                    }
                    // On a wide screen the story keeps its portrait shape, centered on black.
                    .portraitFrame()
            } else {
                ProgressView().tint(.white)
            }
        }
        .offset(y: dragOffset)
        .gesture(
            DragGesture()
                .onChanged { value in dragOffset = max(0, value.translation.height) }
                .onEnded { value in
                    if value.translation.height > 120 { dismiss() } else { withAnimation(.spring) { dragOffset = 0 } }
                }
        )
        .statusBarHidden()
        .accessibilityIdentifier("story-viewer")
        .task { await begin() }
        .task(id: "\(personIndex)-\(storyIndex)-\(stories.count)") { await play() }
    }

    private func storyMedia(_ story: Story) -> some View {
        GeometryReader { geo in
            ZStack {
                if let media = story.media {
                    if media.isVideo {
                        LoopingVideoView(media: media, loops: false)
                    } else {
                        RemoteImage(url: media.url, maxSize: max(geo.size.width, geo.size.height), contentMode: .fit)
                    }
                }
                HStack(spacing: 0) {
                    Color.clear.contentShape(.rect).onTapGesture { previous() }
                        .accessibilityLabel("Previous").accessibilityAddTraits(.isButton)
                    Color.clear.contentShape(.rect).onTapGesture { next() }
                        .accessibilityLabel("Next").accessibilityAddTraits(.isButton)
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.25)
                        .onChanged { _ in paused = true }
                        .onEnded { _ in paused = false }
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func chrome(_ story: Story) -> some View {
        VStack(spacing: Space.s) {
            HStack(spacing: 3) {
                ForEach(stories.indices, id: \.self) { i in
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.35))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white)
                                    .frame(width: geo.size.width * (i < storyIndex ? 1 : (i == storyIndex ? progress : 0)))
                            }
                    }
                    .frame(height: 2.5)
                }
            }
            HStack(spacing: Space.s) {
                Avatar(url: story.author.avatarURL, size: 32)
                UsernameLabel(user: story.author)
                if story.isCloseFriends {
                    Image(systemName: "star.circle.fill").foregroundStyle(.green).accessibilityLabel("Close friends")
                }
                Text(isHighlight ? story.displayAt.formatted(date: .abbreviated, time: .omitted) : story.displayAt.shortAge)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
        }
        .padding(.horizontal, Space.m)
        .padding(.top, Space.s)
        .background(LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    @ViewBuilder
    private func footer(_ story: Story) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let caption = story.caption, !caption.isEmpty {
                Text(caption)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .shadow(radius: 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !isHighlight, story.author.id != app.me?.id {
                HStack {
                    TextField("", text: $reply, prompt: Text(sentReply ? "Sent" : "Reply to \(story.author.username)…").foregroundStyle(.white.opacity(0.7)))
                        .foregroundStyle(.white)
                        .focused($replyFocused)
                        .submitLabel(.send)
                        .onSubmit { send(to: story) }
                        .padding(.horizontal, Space.l)
                        .frame(height: 44)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.6)))
                    if !reply.isEmpty {
                        Button("Send") { send(to: story) }.foregroundStyle(.white).fontWeight(.semibold)
                    }
                }
                .onChange(of: replyFocused) { _, focused in paused = focused }
            }
        }
        .padding(Space.l)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    // MARK: Playback

    private func begin() async {
        switch start.source {
        case .stories(let list, _):
            stories = list
            storyIndex = min(start.index, max(0, list.count - 1))
        case .users(let usernames):
            people = usernames
            personIndex = start.index
            await loadPerson()
        }
    }

    private func loadPerson() async {
        guard people.indices.contains(personIndex), let service = app.service else {
            dismiss()
            return
        }
        do {
            let list = try await service.stories(of: people[personIndex])
            storyIndex = list.firstIndex { !$0.viewerHasSeen } ?? 0
            stories = list
            if list.isEmpty { advancePerson(by: 1) }
        } catch {
            app.handle(error)
            dismiss()
        }
    }

    private func play() async {
        guard let story = current else { return }
        progress = 0
        if !isHighlight, !story.viewerHasSeen {
            try? await app.service?.markStorySeen(story.id)
        }
        let step = 0.05
        while progress < 1 {
            try? await Task.sleep(for: .seconds(step))
            if Task.isCancelled { return }
            if !paused { progress = min(1, progress + step / duration) }
        }
        next()
    }

    private func next() {
        if storyIndex + 1 < stories.count {
            storyIndex += 1
        } else if case .users = start.source {
            advancePerson(by: 1)
        } else {
            dismiss()
        }
    }

    private func previous() {
        if storyIndex > 0 {
            storyIndex -= 1
        } else if case .users = start.source, personIndex > 0 {
            advancePerson(by: -1)
        } else {
            progress = 0
        }
    }

    private func advancePerson(by step: Int) {
        let target = personIndex + step
        guard people.indices.contains(target) else {
            dismiss()
            return
        }
        personIndex = target
        stories = []
        Task { await loadPerson() }
    }

    private func send(to story: Story) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        reply = ""
        replyFocused = false
        Task {
            do {
                try await app.service?.replyToStory(story.id, text: text)
                sentReply = true
            } catch {
                app.handle(error)
            }
        }
    }
}
