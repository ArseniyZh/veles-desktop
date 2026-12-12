#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_app="${1:?Full Veles.app path is required}"
audio="${VELES_STT_TEST_AUDIO:?Set a test speech recording path}"
[[ -f "$audio" && -d "$source_app/Contents/Helpers/VelesCore.app" ]]
mkdir -p build/native-tests
temporary="$(mktemp -d "$PWD/build/native-tests/transcription.XXXXXX")"
app="$temporary/TranscriptionTests.app"
source scripts/application-process.sh
cleanup() {
  local status=$?
  trap - EXIT
  local process_id
  process_id="$(application_pid "$app/Contents/MacOS/transcription-tests")"
  if [[ -n "$process_id" ]] && ! "$temporary/quit-test" "$process_id"; then
    echo "Could not stop the test application; retained $temporary" >&2
    exit 1
  fi
  rm -rf "$temporary"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers" "$app/Contents/Frameworks"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>transcription-tests</string>
<key>CFBundleIdentifier</key><string>io.github.velesui.transcription-tests</string>
<key>LSUIElement</key><true/><key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
cp "$audio" "$app/Contents/Resources/speech.wav"
ditto "$source_app/Contents/Helpers/VelesCore.app" "$app/Contents/Helpers/VelesCore.app"
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift macos/Runner/Recording/AudioLevelScale.swift macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/TranscriptionAudio.swift macos/Runner/Recording/CoreProcess.swift macos/Runner/Recording/CoreConfiguration.swift macos/Runner/Recording/CoreTranscriber.swift \
  macos/Runner/Recording/TranscriptionService.swift macos/Runner/Recording/ModelPreparationService.swift test/native/SandboxTranscriptionTests.swift \
  -o "$app/Contents/MacOS/transcription-tests"
xcrun swiftc scripts/quit-application.swift -o "$temporary/quit-test"
identity=-
if [[ -f macos/Runner/Configs/Signing.local.xcconfig ]]; then
  identity="$(sed -n 's/^CODE_SIGN_IDENTITY = //p' macos/Runner/Configs/Signing.local.xcconfig)"
fi
bash scripts/sign-app.sh "$app" "$identity"
open -W -n "$app" --args --init
cache="$HOME/Library/Containers/io.github.velesui.transcription-tests/Data/Library/Caches"
# По явному параметру клонируется только тестовый кеш; рабочие веса не изменяются.
if [[ -n "${VELES_STT_TEST_MODELS_SOURCE:-}" && ! -d "$cache/Veles/models" ]]; then
  mkdir -p "$cache/Veles"
  cp -cR "$VELES_STT_TEST_MODELS_SOURCE" "$cache/Veles/models"
fi
rm -f "$cache/proof.json"
open -W -n "$app"
[[ "$(plutil -extract passed raw "$cache/proof.json")" == true ]] || { cat "$cache/proof.json"; exit 1; }
echo 'Signed sandbox transcription, model access and cleanup passed'
