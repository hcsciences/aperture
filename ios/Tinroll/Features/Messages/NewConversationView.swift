import ApertureKit
import SwiftUI

/// Starting a conversation: one person, or several for a group with a name.
struct NewConversationView: View {
    var started: (Conversation) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var people: [UserSummary] = []
    @State private var title = ""
    @State private var starting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if people.count > 1 {
                    TextField("Group name (optional)", text: $title)
                        .padding(Space.m)
                        .background(Palette.sunken, in: .rect(cornerRadius: 10))
                        .padding(.horizontal, Space.l)
                        .padding(.bottom, Space.s)
                        .accessibilityIdentifier("group-name")
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Palette.heart).padding(.horizontal, Space.l)
                }
                PeoplePicker(selection: $people)
            }
            .navigationTitle("New message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chat") { Task { await start() } }
                        .disabled(people.isEmpty || starting)
                        .accessibilityIdentifier("start-chat")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("new-conversation")
    }

    private func start() async {
        guard let service = app.service else { return }
        starting = true
        defer { starting = false }
        do {
            let conversation = try await service.startConversation(
                with: people.map(\.username), title: people.count > 1 ? title : nil)
            dismiss()
            started(conversation)
        } catch {
            self.error = app.handle(error)
        }
    }
}
