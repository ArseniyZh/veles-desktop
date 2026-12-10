#!/bin/bash
set -euo pipefail
app="${1:?App path is required}"
identity="${2:--}"
root="$(cd "$(dirname "$0")/.." && pwd)"
options=(--force --sign "$identity")
# Локальный сертификат не имеет Apple Team ID для library validation.
# Hardened Runtime и timestamp нужны только публичной Developer ID сборке.
if [[ "$identity" == 'Developer ID Application:'* ]]; then
  options+=(--options runtime --timestamp)
else
  options+=(--timestamp=none)
fi
while IFS= read -r -d '' binary; do
  if file -b "$binary" | grep -q 'Mach-O'; then
    case "$binary" in
      */Contents/Helpers/VelesCore.app/Contents/MacOS/veles-core)
        codesign "${options[@]}" --entitlements "$root/release/helper.entitlements" "$binary" ;;
      *) codesign "${options[@]}" "$binary" ;;
    esac
  fi
done < <(find "$app/Contents/Helpers" "$app/Contents/Frameworks" -type f -print0)
while IFS= read -r framework; do
  codesign "${options[@]}" "$framework"
done < <(find "$app/Contents/Helpers" "$app/Contents/Frameworks" -depth -type d -name '*.framework')
codesign "${options[@]}" --entitlements "$root/release/helper.entitlements" "$app/Contents/Helpers/VelesCore.app"
codesign "${options[@]}" --entitlements "$root/macos/Runner/Release.entitlements" "$app"
