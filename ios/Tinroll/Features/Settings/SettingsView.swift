import ApertureKit
import SwiftUI

/// The account, the server it's on, safety (blocked accounts, the community standards), the
/// legal pages, signing out and deleting the account. Security settings (password, two-step
/// sign-in, passkeys, signed-in devices) live on the web, where they can be checked properly.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var confirmingSignOut = false
    @State private var deleting = false

    var body: some View {
        List {
            if let me = app.me {
                Section {
                    HStack(spacing: Space.m) {
                        Avatar(url: me.avatarURL, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(me.displayName).font(.headline)
                            Text("@\(me.username)").font(.subheadline).foregroundStyle(Palette.muted)
                        }
                    }
                }
            }

            Section {
                if let server = app.server {
                    LabeledContent("Server", value: server.host() ?? server.absoluteString)
                    Button("Security and devices") {
                        openURL(server.appending(path: "accounts/security"))
                    }
                    Button("All settings") {
                        openURL(server.appending(path: "accounts/settings"))
                    }
                } else {
                    LabeledContent("Server", value: "Demo on this phone")
                }
            } header: {
                SectionHeader("Account")
            } footer: {
                if app.server != nil {
                    Text("Change your password, two-step sign-in and passkeys on the web. You can sign this phone out from there too.")
                }
            }

            if !app.isDemo {
                Section {
                    Toggle("Notifications", isOn: Binding(
                        get: { app.notificationsEnabled },
                        set: { on in Task { await app.setNotifications(on) } }
                    ))
                    .accessibilityIdentifier("notifications-toggle")
                    if let problem = app.pushProblem {
                        Text(problem).font(.footnote).foregroundStyle(Palette.heart)
                            .accessibilityIdentifier("notifications-problem")
                    }
                } header: {
                    SectionHeader("Notifications")
                } footer: {
                    Text("Likes, comments, follows and messages. Your server encrypts each notification for this phone, so the relay that delivers it and Apple can't read it.")
                }
            }

            Section(heading: "People") {
                NavigationLink(value: Route.closeFriends) { Label("Close friends", systemImage: "star.circle") }
                    .accessibilityIdentifier("close-friends-link")
                NavigationLink(value: Route.followRequests) {
                    LabeledContent {
                        if let count = app.me?.pendingFollowRequests, count > 0 { Text("\(count)") }
                    } label: {
                        Label("Follow requests", systemImage: "person.badge.clock")
                    }
                }
                NavigationLink(value: Route.saved) { Label("Saved", systemImage: "bookmark") }
                NavigationLink(value: Route.studio) { Label("Studio", systemImage: "calendar") }
            }

            Section(heading: "Safety") {
                NavigationLink(value: Route.blocked) { Label("Blocked accounts", systemImage: "hand.raised") }
                    .accessibilityIdentifier("blocked-accounts-link")
                NavigationLink(value: Route.standards) { Label("Community standards", systemImage: "checkmark.shield") }
            }

            Section(heading: "About") {
                LabeledContent("Version", value: AppInfo.version)
                Link("Help and support", destination: AppInfo.supportURL)
                Link("Privacy policy", destination: AppInfo.privacyURL)
                Link("Terms of use", destination: AppInfo.termsURL)
                Link("Source code", destination: AppInfo.sourceURL)
            }

            Section {
                Button(app.isDemo ? "Leave the demo" : "Sign out", role: .destructive) {
                    if app.isDemo {
                        Task { await app.signOut() }
                    } else {
                        confirmingSignOut = true
                    }
                }
                .accessibilityIdentifier("sign-out")
            } footer: {
                if !app.isDemo {
                    Text("Signing out removes this phone's sign-in from your server.")
                }
            }

            Section {
                Button("Delete account", role: .destructive) { deleting = true }
                    .accessibilityIdentifier("delete-account-link")
            } footer: {
                Text("Permanently deletes your account and everything you've shared on your server.")
            }
        }
        .readableContent(Layout.reading)
        .accessibilityIdentifier("settings")
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .confirmationDialog("Sign out of Tinroll on this phone?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task { await app.signOut() }
            }
        }
    }
}
