#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/TranscriptionAudio.swift \
  macos/Runner/Recording/AudioImportFile.swift \
  macos/Runner/Recording/AudioImportService.swift \
  macos/Runner/Recording/AudioPlayback.swift \
  macos/Runner/Recording/WaveformExtractor.swift \
  test/native/AudioImportTests.swift \
  -o build/native-tests/import-tests
build/native-tests/import-tests
