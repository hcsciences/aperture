# TestFlight setup

The one-time account and signing setup behind `Scripts/archive.sh` and `Scripts/upload.sh`, and
how to redo it when signing expires. Releasing is one command:

    VERSION=v1.0.0 bash ios/Scripts/release.sh     # gate, archive, validate, upload

## What exists

- **Team** `HRZ5TR595Y`, the paid membership shared with the other hcsciences apps.
- **App ID** `com.hcsciences.tinroll` ("Tinroll", ID `TP63F5VWF2`), registered 2026-12-05 through
  the App Store Connect API (`Scripts/store/asc.sh`). No capabilities yet; push adds one later.
- **Profile** `Tinroll App Store` (`97ZWCDH896`, App Store type), made the same day with the API
  for the shared Apple Distribution certificate `69T8TTT8UD` (serial `45C906B2…`). Installed in
  `~/Library/MobileDevice/Provisioning Profiles/`, with a copy in `~/Documents/tinroll-signing/`.
  **Both expire 2027-08-23**, the same day as the other apps' signing.
- **App record** `6843373827`: store name **Tinroll**, SKU `tinroll-001`, English (U.S.), full
  access. Created 2026-12-05 in App Store Connect's web page, because the API refuses
  `POST /v1/apps`.
- **TestFlight group** "Friends and Family" (`ceed7ef1-acde-4a4e-98f9-193cfb8843ed`), internal,
  every build, made with the API like the other apps' groups. Testers are added on the web page
  (Invite Testers) so no email goes through a script.
- **API key** `AuthKey_<id>.p8` and its issuer ID in `~/.appstoreconnect/`, the team key every
  hcsciences app uploads with. `asc.sh`, `upload.sh` read it from there.
- Export compliance is answered in the Info.plist (`ITSAppUsesNonExemptEncryption = false`).
  Revisit it when push arrives: its payloads are encrypted with CryptoKit.

Build numbers are the UTC minute (`yyyyMMddHHmm`), so they always go up with nothing committed.
The marketing version comes from `VERSION` (a tag like `v1.0.1`) or else `project.yml`.

## Redoing the signing (before 2027-08-23)

    bash ios/Scripts/store/asc.sh GET '/v1/certificates?filter%5BcertificateType%5D=DISTRIBUTION'
    bash ios/Scripts/store/asc.sh POST /v1/profiles '{"data":{"type":"profiles","attributes":{"name":"Tinroll App Store","profileType":"IOS_APP_STORE"},"relationships":{"bundleId":{"data":{"type":"bundleIds","id":"TP63F5VWF2"}},"certificates":{"data":[{"type":"certificates","id":"<NEW CERT ID>"}]}}}}'

Decode `data.attributes.profileContent` (base64) into
`~/Library/MobileDevice/Provisioning Profiles/<uuid>.mobileprovision`. Delete the old profile
first or give the new one another name: `Scripts/archive.sh` signs by profile *name*.

## The demo server for App Review

App Review can't reach a server on your tailnet, so `https://tinroll-demo.fly.dev` runs Aperture
with the seed data (`deploy/fly/`, Fly.io app `tinroll-demo` in the personal organization,
region `sjc`, volume `tinroll_demo_data`). Created 2026-12-05.

- Sign-ups are closed and no account is an admin. Every seed account's password is the
  `SEED_PASSWORD` secret; the sign-in for App Review's notes is in `~/.config/tinroll/demo-login`.
- The machine stops when idle and starts on the next visit. At the first start more than 24 hours
  after the last seeding, it deletes everything and seeds again (`deploy/fly/start.sh`).
- Deploy from the repository root:
  `fly deploy . --config deploy/fly/fly.toml --dockerfile deploy/fly/Dockerfile --ha=false`
