#!/bin/bash
set -euo pipefail

repository_root="$(cd "$(dirname "$0")/.." && pwd -P)"
desktop_root="$repository_root/desktop"
core_root="$repository_root/core"
source "$repository_root/scripts/source-state.sh"
cd "$repository_root"
mode="${1:-bundle}"
[[ "$mode" == bundle || "$mode" == release ]] || { echo 'Expected bundle or release' >&2; exit 2; }
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo 'Requires Apple Silicon macOS' >&2; exit 2; }
for component in "$core_root" "$desktop_root"; do
  [[ "$(git -C "$component" rev-parse --show-toplevel)" == "$repository_root" ]] || {
    echo 'Core and Desktop must belong to the same monorepository checkout' >&2; exit 2;
  }
done
manifest="$repository_root/release/release.json"
source_revision="$(git rev-parse HEAD)"
source_dirty="$(git status --porcelain --untracked-files=normal)"
if [[ "$mode" == release ]]; then require_clean_sources "$repository_root"; fi
fingerprint="$(source_fingerprint "$repository_root")"
core_lock="$(shasum -a 256 "$core_root/Cargo.lock" | awk '{print $1}')"
core_bundle="$core_root/tmp/bundle/VelesCore.app"
version="$(sed -n 's/^version: //p' "$desktop_root/pubspec.yaml")"
flutter_version="$(sed -n "s/^  flutter: '\([^']*\)'/\1/p" "$desktop_root/pubspec.yaml")"
actual_flutter="$(flutter --version --machine | plutil -extract frameworkVersion raw -)"
[[ "$flutter_version" == "$actual_flutter" ]] || { echo 'Flutter version differs from pubspec.yaml' >&2; exit 2; }
identity=-
if [[ "$mode" == bundle ]]; then
  local_signing="$desktop_root/macos/Runner/Configs/Signing.local.xcconfig"
  if [[ -f "$local_signing" ]]; then
    identity="$(sed -n 's/^CODE_SIGN_IDENTITY = //p' "$local_signing")"
    [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo 'Invalid local signing configuration; run make local-signing' >&2; exit 2; }
    security find-identity -v -p codesigning | grep -F "$identity" >/dev/null || { echo 'Local signing identity unavailable; run make local-signing' >&2; exit 2; }
  else
    echo 'Warning: ad-hoc bundle cannot preserve permissions across rebuilds. Run make local-signing for local development.' >&2
  fi
fi
if [[ "$mode" == release ]]; then
  identity="${VELES_SIGN_IDENTITY:-}"
  [[ "$identity" == 'Developer ID Application:'* ]] || { echo 'Set VELES_SIGN_IDENTITY to a Developer ID Application identity' >&2; exit 2; }
  [[ -n "${VELES_NOTARY_PROFILE:-}" ]] || { echo 'Set VELES_NOTARY_PROFILE to a notarytool Keychain profile' >&2; exit 2; }
  security find-identity -v -p codesigning | grep -F -- "$identity" >/dev/null || { echo 'Signing identity is not available in Keychain' >&2; exit 2; }
fi

output="$repository_root/build/distribution"
mkdir -p "$output"
stage="$(mktemp -d "$output/.stage-XXXXXX")"
trap 'rm -rf "$stage"' EXIT
make -C "$core_root" bundle
# Копия фиксирует готовый Core до замены предыдущего Desktop-билда.
ditto "$core_bundle" "$stage/VelesCore.app"
core_bundle="$stage/VelesCore.app"
(
  cd "$desktop_root"
  flutter pub get --enforce-lockfile
  flutter build macos --release
)
mkdir -p "$stage/image"
app="$stage/image/Veles.app"
ditto "$desktop_root/build/macos/Build/Products/Release/Veles.app" "$app"
mkdir -p "$app/Contents/Helpers"
ditto "$core_bundle" "$app/Contents/Helpers/VelesCore.app"
notices="$app/Contents/Resources/ThirdPartyNotices"
mkdir -p "$notices"
ditto "$core_bundle/Contents/Resources/ThirdPartyNotices" "$notices"
cp "$desktop_root/LICENSE" "$notices/Veles-Desktop.txt"
cp "$desktop_root/release/third-party/KeyboardShortcuts.txt" "$notices/KeyboardShortcuts.txt"
flutter_license="$(dirname "$(dirname "$(realpath "$(command -v flutter)")")")/LICENSE"
cp "$flutter_license" "$notices/Flutter.txt"
report="$app/Contents/Resources/release-report.json"
cp "$manifest" "$report"
plutil -insert source_revision -string "$source_revision" "$report"
plutil -insert app_version -string "$version" "$report"
plutil -insert distribution -string "$mode" "$report"
plutil -insert flutter_version -string "$actual_flutter" "$report"
plutil -insert xcode_version -string "$(xcodebuild -version)" "$report"
plutil -insert core_lock_sha256 -string "$core_lock" "$report"
plutil -insert desktop_lock_sha256 -string "$(shasum -a 256 "$desktop_root/pubspec.lock" | awk '{print $1}')" "$report"
plutil -insert source_dirty -bool "$([[ -n "$source_dirty" ]] && echo YES || echo NO)" "$report"
plutil -insert source_fingerprint -string "$fingerprint" "$report"
bundled_manifest="$app/Contents/Helpers/VelesCore.app/Contents/Resources/bundle-manifest.json"
[[ "$(plutil -extract runtime_kind raw "$bundled_manifest")" == rust ]] || {
  echo 'The packaged Core runtime must be Rust' >&2; exit 2;
}
for field in core_version protocol_version architecture minimum_macos; do
  [[ "$(plutil -extract "$field" raw "$manifest")" == "$(plutil -extract "$field" raw "$bundled_manifest")" ]] || { echo "Core $field differs from release manifest" >&2; exit 2; }
done
plutil -insert packaged_core -json "$(cat "$bundled_manifest")" "$report"
plutil -convert json -r "$report"
bash "$desktop_root/scripts/check-contents.sh" "$app"
expected_version="$(plutil -extract core_version raw "$manifest")"
# Подписанный helper требует sandbox родителя; проверяем исходный Core до подписи.
[[ "$("$core_root/tmp/bundle/VelesCore.app/Contents/MacOS/veles-core" --version)" == "$expected_version" ]] || { echo 'Core version differs from release manifest' >&2; exit 2; }
verify_source_snapshot "$repository_root" "$source_revision" "$fingerprint"
bash "$desktop_root/scripts/sign-app.sh" "$app" "$identity"
if [[ "$identity" != - ]]; then bash "$desktop_root/scripts/check-local-signing.sh" "$app"; fi
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "$mode" == release ]]; then
  archive="$stage/notarization.zip"
  ditto -c -k --keepParent "$app" "$archive"
  xcrun notarytool submit "$archive" --keychain-profile "$VELES_NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  spctl --assess --type execute --verbose=2 "$app"
fi
bash "$desktop_root/scripts/verify-release.sh" "$app"
ln -s /Applications "$stage/image/Applications"
suffix=""
if [[ "$mode" == bundle ]]; then suffix="-development"; fi
name="Veles-${version}-macos-arm64${suffix}"
hdiutil create -quiet -volname Veles -srcfolder "$stage/image" -format UDZO "$stage/$name.dmg"
if [[ "$mode" == release ]]; then
  codesign --force --sign "$identity" --timestamp "$stage/$name.dmg"
  xcrun notarytool submit "$stage/$name.dmg" --keychain-profile "$VELES_NOTARY_PROFILE" --wait
  xcrun stapler staple "$stage/$name.dmg"
  xcrun stapler validate "$stage/$name.dmg"
fi
bash "$desktop_root/scripts/e2e-bundle.sh" "$stage/$name.dmg" "$output/$name.e2e"
verify_source_snapshot "$repository_root" "$source_revision" "$fingerprint"
cp "$report" "$output/$name.json"
printf '%s  %s\n' "$(shasum -a 256 "$stage/$name.dmg" | awk '{print $1}')" "$name.dmg" > "$output/$name.dmg.sha256"
mv "$stage/$name.dmg" "$output/$name.dmg"
rm -rf "$output/Veles.app"
mv "$app" "$output/Veles.app"
echo "Built $output/$name.dmg ($mode)"
