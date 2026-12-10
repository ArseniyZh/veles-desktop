#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
case "$(uname -s):$(uname -m)" in
  Darwin:arm64) platform=darwin-arm64 ;;
  Linux:x86_64) platform=linux-x86_64 ;;
  Linux:aarch64|Linux:arm64) platform=linux-aarch64 ;;
  *) echo 'Native runtime preparation supports macOS arm64 and Linux x86_64/aarch64' >&2; exit 2 ;;
esac
row="$(awk -F '\t' -v platform="$platform" '$1==platform {print; found=1} END {if(!found) exit 1}' "$root/packaging/native-runtime.tsv")"
IFS=$'\t' read -r _ url digest entry filename <<< "$row"
cache="$root/tmp/native-runtime"
output="${NATIVE_RUNTIME_DIR:-$root/runtime/native}"
mkdir -p "$cache" "$output"
archive="$cache/$platform.whl"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 2 "$url" --output "$archive.part"
  mv "$archive.part" "$archive"
fi
if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$archive" | awk '{print $1}')"
else
  actual="$(shasum -a 256 "$archive" | awk '{print $1}')"
fi
[[ "$actual" == "$digest" ]] || { echo 'ONNX Runtime archive checksum mismatch' >&2; exit 1; }
unzip -p "$archive" "$entry" > "$output/$filename.part"
mv "$output/$filename.part" "$output/$filename"
unzip -p "$archive" onnxruntime/LICENSE > "$output/ONNXRuntime-LICENSE.txt"
unzip -p "$archive" onnxruntime/ThirdPartyNotices.txt > "$output/ONNXRuntime-ThirdPartyNotices.txt"
echo "Prepared ONNX Runtime for $platform" >&2
