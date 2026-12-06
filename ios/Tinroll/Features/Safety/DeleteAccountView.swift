import ApertureKit
import AuthenticationServices
import SwiftUI

/// Permanently deleting your account on the server. You type your username to confirm, and if
/// you signed in more than a few minutes ago, the server asks you to sign in again first.
struct DeleteAccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var typed = ""
    @State private var working = false
    @State private var problem: String?
    @State private var needsSignIn = false

    private var username: String { app.me?.username ?? "" }
    private var matches: Bool {
        !username.isEmpty && typed.trimmingCharacters(in: .whitespaces).lowercased() == username.lowercased()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This permanently deletes @\(username)\(serverName.map { " on \($0)" } ?? ""): your posts, reels, stories, comments, messages and followers. It can't be undone.")
                }
                Section {
                    TextField("Your username", text: $typed)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("delete-confirm-field")
                } header: {
                    Text("Type \(username) to confirm")
                }
                if needsSignIn {
                    Section {
                        Text("For your security, sign in again. Then your account is deleted.")
                        Button("Sign in and delete", role: .destructive) { Task { await signInAndDelete() } }
                            .disabled(working)
                    }
                } else {
                    Section {
                        Button("Delete my account", role: .destructive) { Task { await delete() } }
                            .disabled(!matches || working)
                            .accessibilityIdentifier("delete-account-confirm")
                    }
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Palette.heart) }
                }
            }
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .overlay { if working { ProgressView() } }
        }
        .interactiveDismissDisabled(working)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("delete-account")
    }

    private var serverName: String? { app.server?.host() }

    private func delete() async {
        guard let service = app.service else { return }
        problem = nil
        working = true
        defer { working = false }
        do {
            try await service.deleteAccount(confirm: typed)
            dismiss()
            app.accountDeleted()
        } catch let error as APIError where error.needsRecentSignIn {
            needsSignIn = true
        } catch {
            problem = app.handle(error)
        }
    }

    private func signInAndDelete() async {
        guard let server = app.server else { return }
        problem = nil
        working = true
        do {
            let info = try await SignIn.serverInfo(at: server)
            guard let credentials = try await BrowserSignIn.run(server: server, info: info, using: webAuthenticationSession) else {
                working = false
                return
            }
            await app.replaceSignIn(with: credentials)
            working = false
            needsSignIn = false
            await delete()
        } catch {
            working = false
            problem = app.handle(error)
        }
    }
}
