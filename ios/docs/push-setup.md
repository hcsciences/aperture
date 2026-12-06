# Push notifications: setup

How a notification reaches a phone:

1. Something happens on a Tinroll server (a like, a comment, a message). `Aperture.Push`
   encrypts the notification with the key the phone registered (AES-256-GCM) and posts the
   ciphertext and the phone's device token to the relay.
2. The relay (`POST /relay/v1/push` on tinroll-demo.fly.dev, `PushRelayController`) holds
   HC Sciences' APNs key, which a self-hosted server doesn't have. It signs a request to
   Apple carrying a generic "New activity" alert and the ciphertext. It stores nothing.
3. On the phone, the notification extension (`TinrollNotifications`) opens the ciphertext with
   the key from the shared Keychain group and shows the real text. If it can't, the generic
   alert stands.

So neither the relay nor Apple can read who did what. Self-hosters change nothing: servers use
the relay by default (`PUSH_RELAY_URL`; `off` turns push off).

## One-time setup (Apple Developer account)

1. **APNs key.** Certificates, Identifiers & Profiles → Keys → +, name it "Tinroll push",
   tick Apple Push Notifications service (APNs), Continue, Register, Download. The `.p8` downloads
   once; keep it somewhere safe (it isn't committed anywhere). Note its Key ID.
2. **Push on the App ID.** Identifiers → com.hcsciences.tinroll → tick Push Notifications
   (no certificate needed: the key covers it). Save.
3. **The extension's App ID.** Identifiers → + → App IDs → App → "Tinroll Notifications",
   explicit bundle ID `com.hcsciences.tinroll.notifications`. No capabilities.
4. **Profiles.** Regenerate "Tinroll App Store" (it now includes push) and create
   "Tinroll Notifications App Store" (App Store distribution, the extension's App ID, the
   Apple Distribution certificate). Download both and double-click to install.
5. **CI.** Update the `PROVISIONING_PROFILE_BASE64` secret with the regenerated profile, and add
   `NOTIFICATIONS_PROFILE_BASE64` with the new one (`base64 -i <file> | pbcopy`).

## The relay's secrets (Fly)

Run in Terminal.app, from the repository root:

    fly secrets set --app tinroll-demo APNS_KEY_ID=<key id> APNS_KEY_P8="$(cat ~/path/to/AuthKey_<key id>.p8)"

`APNS_TEAM_ID` defaults to HRZ5TR595Y and `APNS_TOPIC` to com.hcsciences.tinroll. Setting
secrets restarts the app; the relay answers 404 until the key is there.

## Checking it

A simulator on an Apple Silicon Mac gets real sandbox tokens. Sign in to a dev server
(`mix phx.server`), turn on Settings → Notifications in the app, then like one of that
account's posts from the web as someone else. The dev server sends through the relay
(`config :aperture, :push_relay_url`), so the relay must be deployed with the key first.
`xcrun simctl push` doesn't help here: it skips notification extensions, so it always shows
the generic alert.

`push_subscriptions.last_error` on the server records the last failure for each phone.
