#!/usr/bin/env bash
# Archive and export a signed .ipa for App Store Connect. The build half of a TestFlight
# release; Scripts/upload.sh is the other half. Runs the same on a laptop and on a runner.
#
#     bash ios/Scripts/archive.sh
#
# Signing is manual on purpose (as in the other hcsciences apps): `-allowProvisioningUpdates` would mint a new
# distribution certificate on an ephemeral runner every time, and Apple caps how many exist.
set -euo pipefail
cd "$(dirname "$0")/.."

PROVISIONING_PROFILE_NAME="${PROVISIONING_PROFILE_NAME:-Tinroll App Store}"
# The notification extension (com.hcsciences.tinroll.notifications) has its own profile.
NOTIFICATIONS_PROFILE_NAME="${NOTIFICATIONS_PROFILE_NAME:-Tinroll Notifications App Store}"
TEAM_ID="${TEAM_ID:-HRZ5TR595Y}"
BUNDLE_ID="${BUNDLE_ID:-com.hcsciences.tinroll}"
# Every upload needs a build number no earlier upload used. The UTC minute always goes up and
# needs nothing committed (the scheme every hcsciences app uses).
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
# A tag like v1.0.1 sets the marketing version; otherwise project.yml's stands.
VERSION="${VERSION:-}"

DERIVED_DATA=".build/ReleaseDerivedData"
ARCHIVE=".build/Tinroll.xcarchive"
EXPORT_DIR=".build/export"
EXPORT_OPTIONS=".build/ExportOptions.plist"

rm -rf "$ARCHIVE" "$EXPORT_DIR" "$EXPORT_OPTIONS"
mkdir -p .build
xcodegen generate

# Expanded as ${extra[@]+...}: macOS's /bin/bash 3.2 (a CI runner's bash) calls an empty
# array unbound under `set -u`.
extra=()
if [ -n "$VERSION" ]; then extra+=(MARKETING_VERSION="${VERSION#v}"); fi

echo "==> archiving ${BUNDLE_ID} build ${BUILD_NUMBER}"
xcodebuild \
  -project Tinroll.xcodeproj \
  -scheme Tinroll \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -archivePath "$ARCHIVE" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  ${extra[@]+"${extra[@]}"} \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_IDENTITY="Apple Distribution" \
  TINROLL_PROFILE="$PROVISIONING_PROFILE_NAME" \
  NOTIFICATIONS_PROFILE="$NOTIFICATIONS_PROFILE_NAME" \
  archive

cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>Apple Distribution</string>
    <key>provisioningProfiles</key>
    <dict>
        <key>${BUNDLE_ID}</key>
        <string>${PROVISIONING_PROFILE_NAME}</string>
        <key>${BUNDLE_ID}.notifications</key>
        <string>${NOTIFICATIONS_PROFILE_NAME}</string>
    </dict>
    <key>uploadSymbols</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> exporting .ipa"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$EXPORT_OPTIONS" -exportPath "$EXPORT_DIR"

IPA="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' | head -1)"
[ -n "$IPA" ] || { echo "no .ipa produced in ${EXPORT_DIR}" >&2; exit 1; }

# The checks App Store Connect would otherwise make us wait for.
PLIST_IN_APP="$ARCHIVE/Products/Applications/Tinroll.app/Info.plist"
for key in CFBundleIconName CFBundleShortVersionString CFBundleVersion ITSAppUsesNonExemptEncryption; do
  /usr/libexec/PlistBuddy -c "Print :$key" "$PLIST_IN_APP" >/dev/null || { echo "Info.plist is missing $key" >&2; exit 1; }
done
echo "==> ${IPA} ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST_IN_APP") build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST_IN_APP"))"
