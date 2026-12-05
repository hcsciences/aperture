import ApertureKit
import SwiftUI

/// The account, the server it's on, and signing out. Security settings (password, two-step
/// sign-in, passkeys, signed-in devices) live on the web, where they can be checked properly.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var confirmingSignOut = false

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

            Section(heading: "About") {
                LabeledContent("Version", value: AppInfo.version)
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
        }
        .readableContent(Layout.reading)
        .accessibilityIdentifier("settings")
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Sign out of Tinroll on this phone?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task { await app.signOut() }
            }
        }
    }
}
