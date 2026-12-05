#!/usr/bin/env bash
# Scripts/test.sh
# The one verification command for the iPhone app (Tinroll): package tests, project generation, then a
# simulator build and the scheme's tests. Run from anywhere:
#
#     bash ios/Scripts/test.sh
#
# APERTURE_DESTINATION overrides the simulator, e.g. an older runtime:
#     APERTURE_DESTINATION='platform=iOS Simulator,id=<udid>' bash ios/Scripts/test.sh
set -euo pipefail

cd "$(dirname "$0")/.."

# A DerivedData directory this script owns. Sharing Xcode's has reused a stale compilation of
# an edited file and still reported success.
DERIVED_DATA=".build/DerivedData"
RESULT_BUNDLE=".build/TestResults.xcresult"

# Seconds on the Mac, no simulator: decoding, sign-in, token refresh, demo data.
swift test --package-path Packages/ApertureKit

# The generated .pbxproj lists sources explicitly; a file added since the last generate is
# invisible without this.
xcodegen generate

# An iPhone 17 Pro simulator on the newest iOS runtime that has one, unless overridden. Pinning
# by id keeps a loosely matching name from selecting a beta.
if [[ -z "${APERTURE_DESTINATION:-}" ]]; then
  UDID=$(xcrun simctl list devices available --json | python3 -c '
import json, sys, re
data = json.load(sys.stdin)["devices"]
def version(key):
    m = re.search(r"iOS-(\d+)-(\d+)", key)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
runtimes = sorted((k for k in data if "iOS" in k), key=version, reverse=True)
# An ordinary iPhone 17 Pro on the newest runtime that has one, else any iPhone.
for wanted in (lambda d: d["name"] == "iPhone 17 Pro", lambda d: d["name"].startswith("iPhone")):
    found = [d for r in runtimes for d in data[r] if wanted(d)]
    if found:
        print(found[0]["udid"])
        break
')
  if [[ -z "$UDID" ]]; then
    echo "No iPhone simulator found. Install an iOS runtime in Xcode > Settings > Components." >&2
    exit 1
  fi
  APERTURE_DESTINATION="platform=iOS Simulator,id=$UDID"
  # A stale install keeps old resources around; start clean.
  xcrun simctl uninstall "$UDID" com.hcsciences.tinroll 2>/dev/null || true
fi

# Cleared immediately before the run: xcodebuild refuses to overwrite a result bundle.
rm -rf "$RESULT_BUNDLE"

xcodebuild -project Tinroll.xcodeproj -scheme Tinroll \
  -destination "$APERTURE_DESTINATION" \
  -derivedDataPath "$DERIVED_DATA" \
  -resultBundlePath "$RESULT_BUNDLE" \
  test
