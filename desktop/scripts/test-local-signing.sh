#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
config="$root/macos/Runner/Configs/Signing.local.xcconfig"
[[ -f "$config" ]] || { echo 'Run make local-signing first' >&2; exit 2; }
identity="$(sed -n 's/^CODE_SIGN_IDENTITY = //p' "$config")"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/veles-signing-tests.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
for version in first second adhoc; do
  app="$temporary/$version.app"
  mkdir -p "$app/Contents/MacOS"
  cp /usr/bin/true "$app/Contents/MacOS/probe"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>probe</string>
<key>CFBundleIdentifier</key><string>io.github.velesui.signing-test</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$version</string>
</dict></plist>
PLIST
  signer="$identity"
  if [[ "$version" == adhoc ]]; then signer=-; fi
  codesign --force --sign "$signer" --timestamp=none "$app"
done
bash "$root/scripts/check-local-signing.sh" "$temporary/second.app" "$temporary/first.app"
if bash "$root/scripts/check-local-signing.sh" "$temporary/adhoc.app" > "$temporary/adhoc.log" 2>&1; then
  echo 'Ad-hoc identity incorrectly accepted' >&2; exit 1
fi
grep -q 'Unstable app identity' "$temporary/adhoc.log"
codesign --force --sign "$identity" --timestamp=none \
  -r '=designated => identifier "io.github.velesui.signing-test"' "$temporary/adhoc.app"
if bash "$root/scripts/check-local-signing.sh" "$temporary/adhoc.app" > "$temporary/unanchored.log" 2>&1; then
  echo 'Identity without a certificate anchor incorrectly accepted' >&2; exit 1
fi
grep -q 'Unstable app identity' "$temporary/unanchored.log"
printf 'Tampered\n' >> "$temporary/second.app/Contents/Info.plist"
if bash "$root/scripts/check-local-signing.sh" "$temporary/second.app" > "$temporary/tampered.log" 2>&1; then
  echo 'Tampered app incorrectly accepted' >&2; exit 1
fi
echo 'Signing regression checks passed: compatible updates, ad-hoc rejection, unanchored rejection, tamper detection.'
