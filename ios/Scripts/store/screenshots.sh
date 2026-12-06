#!/usr/bin/env bash
# Scripts/store/screenshots.sh
# App Store screenshots from the demo walkthrough: an iPhone 17 Pro Max (6.9-inch, 1320 x 2868)
# and an iPad Pro 13-inch (2064 x 2752), with a clean status bar (9:41, full battery). The
# walkthrough saves every screen; the frames listed in store/screenshots.txt are copied, in
# order, to store/screenshots/<device>/. Run from anywhere:
#
#     bash ios/Scripts/store/screenshots.sh            # both devices
#     DEVICES=iphone bash ios/Scripts/store/screenshots.sh
#
# Don't run it while another xcodebuild test is running: they fight over the simulator.
set -euo pipefail

cd "$(dirname "$0")/../.."
STORE="store"
RAW=".build/store-shots"
DEVICES="${DEVICES:-iphone ipad}"

udid_for() {
  xcrun simctl list devices available --json | python3 -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == name and "iOS" in runtime:
            print(d["udid"]); sys.exit()
' "$1"
}

shoot() {
  local key="$1" name="$2" folder="$3"
  local udid
  udid=$(udid_for "$name")
  [[ -n "$udid" ]] || { echo "No \"$name\" simulator. Add one in Xcode > Window > Devices." >&2; exit 1; }
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularMode active --cellularBars 4 --dataNetwork wifi
  xcrun simctl uninstall "$udid" com.hcsciences.tinroll 2>/dev/null || true

  /bin/rm -rf "$RAW/$key"
  mkdir -p "$RAW/$key"
  echo "Walking through the demo on $name..."
  xcodebuild -project Tinroll.xcodeproj -scheme Tinroll -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath .build/DerivedData -only-testing:TinrollUITests/DemoWalkthroughUITests \
    -only-testing:TinrollUITests/DemoMoreUITests test APERTURE_SCREENSHOTS_DIR="$PWD/$RAW/$key" > "$RAW/$key.log" 2>&1 \
    || { tail -30 "$RAW/$key.log"; exit 1; }
  xcrun simctl status_bar "$udid" clear

  /bin/rm -rf "$STORE/screenshots/$folder"
  mkdir -p "$STORE/screenshots/$folder"
  local n=0
  while IFS='|' read -r frame caption; do
    [[ -z "$frame" || "$frame" == \#* ]] && continue
    n=$((n + 1))
    /bin/cp -f "$RAW/$key/$frame.png" "$STORE/screenshots/$folder/$(printf '%02d' $n)-$frame.png"
  done < "$STORE/screenshots.txt"
  echo "$n screenshots in $STORE/screenshots/$folder:"
  sips -g pixelWidth -g pixelHeight "$STORE/screenshots/$folder/"*.png | awk '/pixelWidth/{w=$2} /pixelHeight/{print "  " w " x " $2}' | sort | uniq -c
}

for device in $DEVICES; do
  case "$device" in
    iphone) shoot iphone "iPhone 17 Pro Max" iphone-6.9 ;;
    ipad) shoot ipad "iPad Pro 13-inch (M5)" ipad-13 ;;
    *) echo "Unknown device $device (iphone or ipad)" >&2; exit 1 ;;
  esac
done
