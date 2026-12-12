#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/TranscriptionAudio.swift \
  macos/Runner/Recording/CoreProcess.swift \
  macos/Runner/Recording/CoreConfiguration.swift \
  macos/Runner/Recording/CoreTranscriber.swift \
  macos/Runner/Recording/TranscriptionService.swift \
  test/native/TranscriptionTests.swift \
  -o build/native-tests/transcription-tests
build/native-tests/transcription-tests
