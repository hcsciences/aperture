#!/usr/bin/env bash
# Validate, then upload the exported .ipa to App Store Connect, where TestFlight picks it up.
#
#     bash ios/Scripts/upload.sh
#
# The API key (.p8) is read from ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8, the
# issuer from ~/.appstoreconnect/issuer_id. The same team key every hcsciences app uses.
set -euo pipefail
cd "$(dirname "$0")/.."

ASC_KEY_ID="${ASC_KEY_ID:-7PDL8D66CC}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-$(tr -d '[:space:]' < ~/.appstoreconnect/issuer_id)}"
EXPORT_DIR="${EXPORT_DIR:-.build/export}"
IPA="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' | head -1)"
[ -n "$IPA" ] || { echo "no .ipa in ${EXPORT_DIR}; run Scripts/archive.sh first" >&2; exit 1; }

# A rejection here costs seconds; after upload it costs a build number and a processing wait.
echo "==> validating ${IPA}"
xcrun altool --validate-app --file "$IPA" --type ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"

echo "==> uploading ${IPA}"
xcrun altool --upload-app --file "$IPA" --type ios --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
echo "==> uploaded. App Store Connect processes the build before TestFlight shows it."
