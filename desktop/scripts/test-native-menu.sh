#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
test_dir="$(mktemp -d "$PWD/build/native-tests/menu.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
app="$test_dir/MenuTests.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>menu-tests</string>
<key>CFBundleIdentifier</key><string>io.github.velesui.desktop.menu-tests</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
xcrun actool macos/Runner/Assets.xcassets --compile "$app/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 --output-format human-readable-text
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/RecordingMenuState.swift \
  macos/Runner/Recording/RecordingStatusIcon.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/RecordingAudioLevel.swift \
  macos/Runner/Recording/RecordingMenuHeader.swift \
  macos/Runner/Recording/RecordingMenu.swift \
  test/native/RecordingMenuTests.swift \
  -o "$app/Contents/MacOS/menu-tests"
"$app/Contents/MacOS/menu-tests"
