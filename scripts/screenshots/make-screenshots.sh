#!/usr/bin/env bash
# Generates the App Store screenshots in the iOS Simulator (6.9" iPhone, 1320 × 2868):
#   appstore/screenshots/raw/<lang>/    plain screenshots of the app
#   appstore/screenshots/<lang>/        the same with captions (captions.json), ready to upload
#
# The Simulator has no camera, so the app runs with sample data (see App/Support/ScreenshotMode.swift):
# CC0 panoramas from Poly Haven for the gallery, a synthetic capture rendered from one of them
# that the app really stitches at launch, and a rendered "camera view" behind the capture screen.
# Usage: scripts/screenshots/make-screenshots.sh [en-US de-DE …]
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
WORK=$ROOT/scripts/screenshots/.work
OUT=$ROOT/appstore/screenshots
LANGS=("$@")
[ ${#LANGS[@]} -gt 0 ] || LANGS=(en-US de-DE)
mkdir -p "$WORK/panoramas"

# 1. Sample panoramas (CC0, polyhaven.com). The newest one in the gallery comes first.
PANOS=(potsdamer_platz spaichingen_hill museum_of_ethnography old_hall venice_sunset)
CAPTURE_SOURCE=rosendal_plains_2
for name in "${PANOS[@]}" $CAPTURE_SOURCE; do
  f="$WORK/panoramas/$name.jpg"
  [ -f "$f" ] || curl -fsSL --retry 3 -o "$f" "https://dl.polyhaven.org/file/ph-assets/HDRIs/extra/Tonemapped%20JPG/$name.jpg"
done

# 2. Seed data for the app.
(cd scripts/screenshots && swift build -c release -q)
TOOL=$ROOT/scripts/screenshots/.build/release/screenshot-tool
SEED=$WORK/seed
rm -rf "$SEED" && mkdir -p "$SEED/Panoramas" "$SEED/Captures"
day=1
for name in "${PANOS[@]}"; do
  id="PANO_202611$(printf %02d $day)-120000"
  cp "$WORK/panoramas/$name.jpg" "$SEED/Panoramas/$id.jpg"
  sips -Z 768 "$SEED/Panoramas/$id.jpg" --out "$SEED/Panoramas/${id}_thumb.jpg" >/dev/null
  SetFile -d "11/$(printf %02d $day)/2026 12:00:00" "$SEED/Panoramas/$id.jpg"
  day=$((day + 1))
done
"$TOOL" capture "$WORK/panoramas/$CAPTURE_SOURCE.jpg" "$SEED/Captures/capture-screenshots"
"$TOOL" view "$WORK/panoramas/old_hall.jpg" "$WORK/backdrop.jpg" 100 4 1320 2868 66

# 3. A dedicated iPhone 17 Pro Max Simulator with a clean status bar.
RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; print([r['identifier'] for r in json.load(sys.stdin)['runtimes'] if r['platform']=='iOS' and r['isAvailable']][-1])")
UDID=$(xcrun simctl list devices -j | python3 -c "
import json,sys
for rt, ds in json.load(sys.stdin)['devices'].items():
    for d in ds:
        if d['name'] == 'Pano Screenshots' and rt == '$RUNTIME' and d['isAvailable']: print(d['udid']); break" | head -1)
[ -n "$UDID" ] || UDID=$(xcrun simctl create "Pano Screenshots" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max "$RUNTIME")
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" >/dev/null
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

# 4. Run the UI test per language (Release build: stitching takes about a minute).
[ -d Models/DepthAnythingV2SmallF16.mlpackage ] || scripts/fetch-models.sh
xcodegen generate --quiet
for lang in "${LANGS[@]}"; do
  rm -rf "$OUT/raw/$lang"
  xcrun simctl uninstall "$UDID" com.moritzwolf.pano360 2>/dev/null || true
  xcrun simctl privacy "$UDID" grant camera com.moritzwolf.pano360 2>/dev/null || true
  TEST_RUNNER_SCREENSHOT_DIR="$OUT/raw/$lang" \
  TEST_RUNNER_SCREENSHOT_LANGUAGE="${lang%%-*}" \
  TEST_RUNNER_PANO_SEED_DIR="$SEED" \
  TEST_RUNNER_PANO_CAPTURE_BACKDROP="$WORK/backdrop.jpg" \
  xcodebuild test -project Pano360.xcodeproj -scheme Pano360 -configuration Release \
    -destination "id=$UDID" -derivedDataPath "$WORK/DerivedData" \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) SCREENSHOTS' CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    -quiet
  "$TOOL" frame "$OUT/raw/$lang" "$OUT/$lang" "$OUT/captions.json" "$lang"
done
echo "Screenshots in $OUT"
