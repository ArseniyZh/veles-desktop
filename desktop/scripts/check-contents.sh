#!/bin/bash
set -euo pipefail
app="$(cd "${1:?App path is required}" && pwd)"
core="$app/Contents/Helpers/VelesCore.app"
test -x "$core/Contents/MacOS/veles-core"
test -f "$core/Contents/Resources/bundle-manifest.json"
test -f "$core/Contents/Resources/runtime-assets.sha256"
report="$app/Contents/Resources/release-report.json"
[[ "$(plutil -extract weights_included raw "$report")" == false ]] || { echo 'Weights must not be included' >&2; exit 1; }
forbidden="$(find "$app" -type f \( -iname '*.gguf' -o -iname '*.safetensors' -o -iname '*.pt' -o -iname '*.pth' -o -iname '*.ckpt' -o -iname 'ggml-*.bin' -o -iname 'pytorch_model*.bin' -o -name '*.sqlite' -o -name '.env' -o -name 'config.yaml' -o -name 'auth.json' -o -name 'direct_url.json' \) -print)"
[[ -z "$forbidden" ]] || { echo "Forbidden runtime data in app: $forbidden" >&2; exit 1; }
actual="$(while IFS= read -r -d '' path; do
  printf '%s\n' "${path#"$core/"}"
done < <(find "$app" -type f -iname '*.onnx' -print0) | LC_ALL=C sort)"
expected="$(awk '{print $2}' "$core/Contents/Resources/runtime-assets.sha256" | LC_ALL=C sort)"
[[ "$actual" == "$expected" ]] || { echo 'Unexpected ONNX files in app; only pinned preprocessing graphs are allowed' >&2; exit 1; }
(
  cd "$core"
  shasum -a 256 -c Contents/Resources/runtime-assets.sha256
)
for binary in "$app/Contents/MacOS/Veles" "$core/Contents/MacOS/veles-core"; do
  lipo -verify_arch arm64 "$binary"
done
