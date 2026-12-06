#!/usr/bin/env bash
# Scripts/test.sh
# The one verification command for the iPhone app (Tinroll): package tests, project generation, then a
# simulator build and the scheme's tests. Run from anywhere:
#
#     bash ios/Scripts/test.sh
#
# The simulator tests run on an iPhone 17 Pro and an iPad Pro 11-inch, one after the other.
# APERTURE_DESTINATION overrides the iPhone, APERTURE_IPAD_DESTINATION the iPad, and
# APERTURE_IPAD_DESTINATION=none skips the iPad:
#     APERTURE_DESTINATION='platform=iOS Simulator,id=<udid>' bash ios/Scripts/test.sh
#
# CI splits the run across machines (see .github/workflows/ios.yml) with:
#     APERTURE_DEVICES=iphone|ipad|both   which simulators (default both)
#     APERTURE_SUITES="DemoMoreUITests"   only these UI test classes (default: every test)
#     APERTURE_SKIP_PACKAGE_TESTS=1       leave the package tests to another machine
# Run with none of them, it's the whole gate, as before.
#
# The iPhone Duo isn't here: no script can fold or open its simulator, so check it by hand
# (see ios/CLAUDE.md).
set -euo pipefail

cd "$(dirname "$0")/.."

# A DerivedData directory this script owns. Sharing Xcode's has reused a stale compilation of
# an edited file and still reported success.
DERIVED_DATA=".build/DerivedData"
RESULT_BUNDLE=".build/TestResults.xcresult"


# A simulator by exact name on the newest iOS runtime that has one, else the first whose name
# starts with the fallback. Pinning by id keeps a loosely matching name from selecting a beta.
find_simulator() {
  xcrun simctl list devices available --json | python3 -c '
import json, sys, re
exact, prefix = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)["devices"]
def version(key):
    m = re.search(r"iOS-(\d+)-(\d+)", key)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
runtimes = sorted((k for k in data if "iOS" in k), key=version, reverse=True)
for wanted in (lambda d: d["name"] == exact, lambda d: d["name"].startswith(prefix)):
    found = [d for r in runtimes for d in data[r] if wanted(d)]
    if found:
        print(found[0]["udid"])
        break
' "$1" "$2"
}

destination_for() {
  local udid
  udid=$(find_simulator "$1" "$2")
  if [[ -z "$udid" ]]; then
    echo "No $2 simulator found. Install an iOS runtime in Xcode > Settings > Components." >&2
    exit 1
  fi
  # A stale install keeps old resources around; start clean.
  xcrun simctl uninstall "$udid" com.hcsciences.tinroll 2>/dev/null || true
  echo "platform=iOS Simulator,id=$udid"
}

DEVICES="${APERTURE_DEVICES:-both}"
if [[ "$DEVICES" == "ipad" ]]; then APERTURE_DESTINATION="${APERTURE_DESTINATION:-none}"; fi
if [[ "$DEVICES" == "iphone" ]]; then APERTURE_IPAD_DESTINATION="${APERTURE_IPAD_DESTINATION:-none}"; fi

DESTINATIONS=()
if [[ "${APERTURE_DESTINATION:-}" != "none" ]]; then
  APERTURE_DESTINATION="${APERTURE_DESTINATION:-$(destination_for "iPhone 17 Pro" "iPhone")}"
  DESTINATIONS+=(-destination "$APERTURE_DESTINATION")
fi
if [[ "${APERTURE_IPAD_DESTINATION:-}" != "none" ]]; then
  APERTURE_IPAD_DESTINATION="${APERTURE_IPAD_DESTINATION:-$(destination_for "iPad Pro 11-inch (M5)" "iPad")}"
  DESTINATIONS+=(-destination "$APERTURE_IPAD_DESTINATION")
fi
if [[ ${#DESTINATIONS[@]} -eq 0 ]]; then
  echo "No simulator to test on: APERTURE_DEVICES is $DEVICES." >&2
  exit 1
fi

# On CI, boot the simulators now, while the package tests and the build run: booting one on a
# shared runner takes minutes. (A desk Mac boots fast and has other work open; it waits.)
if [[ "${CI:-}" == "true" ]]; then
  for (( i = 1; i < ${#DESTINATIONS[@]}; i += 2 )); do
    udid="${DESTINATIONS[$i]##*id=}"
    [[ "$udid" == "${DESTINATIONS[$i]}" ]] && continue
    (xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" >/dev/null 2>&1) &
  done
fi

# Seconds on the Mac, no simulator: decoding, sign-in, token refresh, demo data.
if [[ "${APERTURE_SKIP_PACKAGE_TESTS:-}" != "1" ]]; then
  swift test --package-path Packages/ApertureKit
fi

# The generated .pbxproj lists sources explicitly; a file added since the last generate is
# invisible without this.
xcodegen generate

# Only some UI test classes (CI's split). The package's tests then run in `swift test` above.
ONLY=()
for suite in ${APERTURE_SUITES:-}; do ONLY+=("-only-testing:TinrollUITests/$suite"); done

# On CI (GitHub sets CI=true) a failed UI test gets one more try: a shared runner is about
# 2.5x slower than a Mac on a desk, and its simulator sometimes times out answering a query.
# A real failure fails twice. Local runs stay strict.
RETRY=()
if [[ "${CI:-}" == "true" ]]; then RETRY=(-retry-tests-on-failure -test-iterations 2); fi

# Cleared immediately before the run: xcodebuild refuses to overwrite a result bundle.
rm -rf "$RESULT_BUNDLE"

# One device at a time: two simulators testing at once have fought over resources.
xcodebuild -project Tinroll.xcodeproj -scheme Tinroll \
  "${DESTINATIONS[@]}" -disable-concurrent-destination-testing \
  -derivedDataPath "$DERIVED_DATA" \
  -resultBundlePath "$RESULT_BUNDLE" \
  ${RETRY[@]+"${RETRY[@]}"} \
  ${ONLY[@]+"${ONLY[@]}"} \
  test
