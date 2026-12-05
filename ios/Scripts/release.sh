#!/usr/bin/env bash
# Scripts/release.sh
# Test, archive and upload to TestFlight from this Mac in one go.
#
#     VERSION=v1.0.0 bash ios/Scripts/release.sh     # SKIP_TESTS=1 skips the gate
#
# Needs the team API key in ~/.appstoreconnect (see ios/docs/testflight-setup.md).
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${SKIP_TESTS:-0}" = 1 ] || bash Scripts/test.sh
bash Scripts/archive.sh
bash Scripts/upload.sh
