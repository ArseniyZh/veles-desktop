#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -O -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/AudioPlayback.swift \
  macos/Runner/Recording/WaveformExtractor.swift \
  test/native/PlaybackTests.swift \
  -o build/native-tests/player-tests
build/native-tests/player-tests "$@"
