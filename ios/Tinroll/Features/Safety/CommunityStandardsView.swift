import SwiftUI

/// What isn't allowed, and what to do about it. Everyone agrees to it before using Tinroll (with
/// `onAgree`); Settings shows it again to read.
struct CommunityStandardsView: View {
    var onAgree: (() -> Void)?

    var body: some View {
        if let onAgree {
            VStack(spacing: 0) {
                ScrollView { content.padding(Space.l) }
                VStack(spacing: Space.s) {
                    Button(action: onAgree) {
                        Text("Agree and continue").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("agree-standards")
                    HStack(spacing: Space.l) {
                        Link("Terms of use", destination: AppInfo.termsURL)
                        Link("Privacy policy", destination: AppInfo.privacyURL)
                    }
                    .font(.footnote)
                }
                .padding(Space.l)
                .background(.bar)
            }
            .frame(maxWidth: Layout.reading)
            .frame(maxWidth: .infinity)
            .background(Palette.paper)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("standards-agreement")
        } else {
            ScrollView { content.padding(Space.l) }
                .readableContent(Layout.reading)
                .background(Palette.paper)
                .navigationTitle("Community standards")
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("standards")
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if onAgree != nil {
                Text("Before you start").font(.largeTitle.weight(.bold))
            }
            Text("Tinroll connects you to a Tinroll server, run by its admins. Everyone on a server agrees to these standards, and there is no tolerance for objectionable content or abusive people.")

            VStack(alignment: .leading, spacing: Space.m) {
                Text("Don't post or send").font(.headline)
                rule("eye.slash", "Nudity or sexual content, and never anything sexual involving a minor.")
                rule("person.2.slash", "Harassment, bullying, threats, or hate toward anyone for who they are.")
                rule("exclamationmark.triangle", "Violence, self-harm, or anything that puts people in danger.")
                rule("envelope.badge", "Spam, scams, impersonation, or someone else's work without permission.")
                rule("building.columns", "Anything illegal where you or your server are.")
            }

            VStack(alignment: .leading, spacing: Space.m) {
                Text("If you see something").font(.headline)
                rule("exclamationmark.bubble", "Report it from the … menu on a post, profile or story, or by pressing and holding a comment or message. The person isn't told who reported them.")
                rule("hand.raised", "Block anyone you don't want to hear from. They can't find your profile or message you.")
                rule("checkmark.shield", "Your server's admins review reports, remove what breaks these standards, and suspend the accounts that post it.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rule(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Palette.action)
        }
    }
}
