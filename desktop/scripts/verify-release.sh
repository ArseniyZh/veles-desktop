#!/bin/bash
set -euo pipefail
app="${1:?Usage: make release-check APP_PATH=/Applications/Veles.app}"
root="$(cd "$(dirname "$0")/.." && pwd)"
bash "$root/scripts/check-contents.sh" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
signature="$(codesign -dv "$app" 2>&1)"
if [[ "$signature" == *'Signature=adhoc'* ]] && grep -Eq 'flags=.*[,(]runtime[,)]' <<< "$signature"; then
  echo 'Ad-hoc signatures cannot enable Hardened Runtime library validation' >&2
  exit 1
fi
if [[ "$(plutil -extract distribution raw "$app/Contents/Resources/release-report.json")" == release ]]; then
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=2 "$app"
fi
echo 'Static verification passed. Finder launch and upgrade acceptance are described in docs/release.md. No Desktop/Core interaction is implemented.'
