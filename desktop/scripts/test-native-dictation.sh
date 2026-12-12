#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/AudioLevelScale.swift \
  macos/Runner/Recording/AudioTrackWriter.swift \
  macos/Runner/Recording/CoreProcess.swift \
  macos/Runner/Recording/CoreConfiguration.swift \
  macos/Runner/Dictation/DictationEvent.swift \
  macos/Runner/Dictation/DictationPCM.swift \
  macos/Runner/Dictation/DictationMicrophone.swift \
  macos/Runner/Dictation/DictationCore.swift \
  test/native/DictationTests.swift -o build/native-tests/dictation-tests
build/native-tests/dictation-tests
