import ApertureKit
import SwiftUI

/// What's being reported, and whose it is (to offer blocking them afterward).
struct ReportTarget: Identifiable, Hashable {
    var subject: ReportSubject
    var username: String
    var id: String { "\(subject.type)-\(subject.id)" }
}

/// Reporting something to the server's admins: choose a reason, add a note if you like, send.
/// Afterward it offers to block the person too.
struct ReportView: View {
    var target: ReportTarget
    /// Called after blocking, so the screen underneath can leave a profile or post that's gone.
    var onBlocked: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var sending = false
    @State private var sent = false
    @State private var problem: String?
    @State private var confirmingBlock = false

    var body: some View {
        NavigationStack {
            Group {
                if sent { thanks } else { form }
            }
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("report-sheet")
    }

    private var form: some View {
        Form {
            Section {
                ForEach(ReportReason.allCases) { option in
                    Button {
                        reason = option
                    } label: {
                        HStack {
                            Text(option.label).foregroundStyle(Palette.ink)
                            Spacer()
                            if reason == option {
                                Image(systemName: "checkmark").foregroundStyle(Palette.action)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(reason == option ? .isSelected : [])
                    .accessibilityIdentifier("reason-\(option.rawValue)")
                }
            } header: {
                Text("Why are you reporting this \(target.subject.noun)?")
            } footer: {
                Text("Your report goes to the admins of your server. @\(target.username) isn't told who reported them.")
            }

            Section {
                TextField("Anything else? (optional)", text: $details, axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityIdentifier("report-details")
            }

            if let problem {
                Section { Text(problem).foregroundStyle(Palette.heart) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Send") { Task { await send() } }
                    .disabled(reason == nil || sending)
                    .accessibilityIdentifier("send-report")
            }
        }
    }

    private var thanks: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 44))
                .foregroundStyle(Palette.action)
                .accessibilityHidden(true)
            Text("Thanks for telling us").font(.title3.weight(.semibold))
            Text("Your server's admins will look at it. @\(target.username) won't know you reported them.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.muted)
            Button("Block @\(target.username)", role: .destructive) { confirmingBlock = true }
                .buttonStyle(.bordered)
                .tint(Palette.heart)
                .padding(.top, Space.s)
                .accessibilityIdentifier("block-after-report")
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("report-done")
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("report-sent")
        .blockConfirmation(username: target.username, isPresented: $confirmingBlock) {
            dismiss()
            onBlocked()
        }
    }

    private func send() async {
        guard let reason, let service = app.service else { return }
        sending = true
        defer { sending = false }
        do {
            try await service.report(target.subject, reason: reason, details: details)
            withAnimation { sent = true }
        } catch {
            problem = app.handle(error)
        }
    }
}

extension View {
    /// Asks before blocking someone, explains what it does, then blocks them and calls `done`.
    func blockConfirmation(username: String, isPresented: Binding<Bool>, done: @escaping () -> Void = {}) -> some View {
        modifier(BlockConfirmation(username: username, isPresented: isPresented, done: done))
    }

    /// Presents the report sheet for `target` when it's set.
    func reportSheet(_ target: Binding<ReportTarget?>, onBlocked: @escaping () -> Void = {}) -> some View {
        sheet(item: target) { target in
            ReportView(target: target, onBlocked: onBlocked)
        }
    }
}

private struct BlockConfirmation: ViewModifier {
    var username: String
    @Binding var isPresented: Bool
    var done: () -> Void
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog("Block @\(username)?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    if await app.setBlocked(true, username: username) { done() }
                }
            }
            .accessibilityIdentifier("confirm-block")
        } message: {
            Text("They won't be able to find your profile, posts or stories, or message you, and you won't see theirs. They aren't told. You can unblock them in Settings.")
        }
    }
}
