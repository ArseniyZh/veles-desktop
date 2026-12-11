#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s):$(uname -m)" == Darwin:arm64 ]] || {
  echo 'Automatic diarization runtime preparation supports macOS arm64; set SHERPA_ONNX_DYLIB_PATH on other platforms' >&2; exit 2;
}
cache="$root/tmp/native-runtime"
output="${NATIVE_RUNTIME_DIR:-$root/runtime/native}"
mkdir -p "$cache" "$output"
archive="$cache/sherpa-onnx-2.0.4-darwin-arm64-no-tts.tar.bz2"
url=https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/sherpa-onnx-v2.0.4-osx-arm64-shared-no-tts-lib.tar.bz2
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 2 "$url" --output "$archive.part"
  mv "$archive.part" "$archive"
fi
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == 2862e2cbd00c5a94e1a939b48f56b9d15f3a7361535e63deb92937d1928539b5 ]] || {
  echo 'Sherpa ONNX archive checksum mismatch' >&2; exit 1;
}
stage="$(mktemp -d "$cache/sherpa-XXXXXX")"
trap 'rm -rf "$stage"' EXIT
tar -xjf "$archive" -C "$stage"
source="$stage/sherpa-onnx-v2.0.4-osx-arm64-shared-no-tts-lib"
cp "$source/lib/libsherpa-onnx-c-api.dylib" "$output/libsherpa-onnx-c-api.dylib"
# Используем ORT Veles; @loader_path не зависит от рабочего каталога helper.
install_name_tool -change @rpath/libonnxruntime.dylib @loader_path/libonnxruntime.dylib "$output/libsherpa-onnx-c-api.dylib"
codesign --force --sign - "$output/libsherpa-onnx-c-api.dylib"
cp "$root/packaging/Sherpa-ONNX-LICENSE.txt" "$output/Sherpa-ONNX-LICENSE.txt"
echo 'Prepared Sherpa ONNX 2.0.4 (no model weights)' >&2
