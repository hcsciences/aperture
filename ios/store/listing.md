# Tinroll: App Store listing

Everything App Store Connect asks for besides the build, ready to paste. Each text field is in
`fields/` as plain text. Screenshots come from the demo walkthrough:
`bash Scripts/store/screenshots.sh` (see below).

| Field | Value |
|---|---|
| Name (30) | Tinroll (`fields/name.txt`; the app record's name) |
| Subtitle (30) | `fields/subtitle.txt` |
| Promotional text (170) | `fields/promotional-text.txt` (can change any time, without a new build) |
| Description (4000) | `fields/description.txt` |
| Keywords (100) | `fields/keywords.txt` (no words already in the name or the category) |
| What's New (4000) | `fields/whats-new.txt` |
| App Review notes | `fields/review-notes.txt` |
| Sign-in information | Username and password of the demo server's account, from `~/.config/tinroll/demo-login`. Type them into App Store Connect yourself; never paste them into a file in the repo |
| Primary category | Photo & Video |
| Secondary category | Social Networking |
| Support URL | https://www.hcsciences.com/apps/tinroll |
| Privacy Policy URL | https://www.hcsciences.com/apps/tinroll/privacy |
| Terms of use (EULA) | Apple's standard EULA (the default; nothing to upload). The community standards everyone agrees to in the app add the zero-tolerance terms Guideline 1.2 asks for |
| Copyright | 2026 HC Sciences |
| Price | Free |

## Age rating questionnaire

Answer from what the app does; App Store Connect works out the rating.

| Question | Answer | Why |
|---|---|---|
| Violence, sexual content, profanity, horror, drugs, gambling, contests and the rest of the content questions | None | Tinroll ships no content of its own; what people post is covered by the next two answers |
| User-generated content | Yes | Posts, comments, stories and messages from other people on the server |
| Messaging and chat | Yes | Direct messages |
| Advertising | No | |
| Unrestricted web access | No | Links open in Safari, outside the app; the sign-in sheet shows only the server's own pages |
| Parental controls, age assurance | No | |

## App Privacy

**Data Not Collected.** In Apple's sense, collecting means data leaving the device where the developer
(HC Sciences) or its partners can get at it. Tinroll sends what people post, and their sign-in, only to
the Tinroll server they choose to sign in to, which someone else runs: HC Sciences never receives it.
The app has no analytics, no crash reporting service, no ads and no tracking. Push notifications pass
through HC Sciences' relay to Apple, which forwards each one and keeps nothing (see the privacy policy).
The demo on the welcome screen runs entirely on the device.

## Screenshots

`screenshots/iphone-6.9/` (1320 × 2868) and `screenshots/ipad-13/` (2064 × 2752), in upload order,
from `screenshots.txt`. They're the demo walkthrough's own frames (the sample network, so no real
person's content), with the status bar at 9:41 and a full battery.

    bash Scripts/store/screenshots.sh                  # both devices (~10 minutes)
    DEVICES=iphone bash Scripts/store/screenshots.sh   # just the iPhone

Look at every frame before uploading: Apple's rules (no prices, no other platforms, nothing
explicit) all hold for the demo's content, but check that nothing is mid-animation.

## Before submitting

- [ ] Deploy the demo server (`deploy/fly`), so tinroll-demo.fly.dev has reporting, blocking and
      account deletion.
- [ ] Publish the Tinroll entry on hcsciences.com (`lib/catalog.ts`, written; push to main to
      deploy): the support page and the privacy policy above.
- [ ] Push notifications: the APNs key, the extension's App ID and profiles, and the relay's
      secrets (`docs/push-setup.md`).
- [ ] Type the demo account's sign-in into App Review Information.
- [ ] Pick the build on the version page.
