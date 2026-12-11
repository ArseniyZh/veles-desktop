#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/native-tests
xcrun swiftc -warnings-as-errors -target "$(uname -m)-apple-macos14.0" -parse-as-library \
  macos/Runner/Recording/RecordingManifest.swift \
  macos/Runner/Recording/CoreProcess.swift \
  macos/Runner/Recording/ModelPreparationService.swift \
  test/native/ModelPreparationTests.swift \
  -o build/native-tests/model-preparation-tests
build/native-tests/model-preparation-tests
