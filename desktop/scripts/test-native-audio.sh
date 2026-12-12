#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/RecordingMixer.swift \
  macos/Runner/Recording/SystemAudioRecorder.swift \
  macos/Runner/Recording/RecordingSession.swift \
  test/native/AudioRecordingTests.swift \
  -o build/native-tests/audio-tests
build/native-tests/audio-tests
