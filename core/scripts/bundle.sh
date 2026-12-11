#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
[[ "$(uname -s):$(uname -m)" == Darwin:arm64 ]] || { echo 'Core bundle requires macOS Apple Silicon' >&2; exit 2; }
cargo_bin="${CARGO:-cargo}"
bash scripts/native-runtime.sh
bash scripts/diarization-runtime.sh
export MACOSX_DEPLOYMENT_TARGET=14.0
# Cargo делит RUSTFLAGS по пробелам, поэтому путь checkout передаётся одним аргументом
# через ASCII Unit Separator. Уже заданные encoded-флаги имеют приоритет, как у Cargo.
encoded_flags="${CARGO_ENCODED_RUSTFLAGS-}"
if [[ -z "${CARGO_ENCODED_RUSTFLAGS+x}" ]]; then
  encoded_flags="$(printf '%s' "${RUSTFLAGS:-}" | tr -s '[:space:]' '\037')"
  encoded_flags="${encoded_flags#$'\x1f'}"
  encoded_flags="${encoded_flags%$'\x1f'}"
fi
export CARGO_ENCODED_RUSTFLAGS="${encoded_flags:+$encoded_flags$'\x1f'}--remap-path-prefix=$root=veles-core"
"$cargo_bin" build --locked --release
target/release/veles-core prepare-models
stage="$(mktemp -d "$root/tmp/core-bundle-XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/VelesCore.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$contents/Frameworks" "$resources/ThirdPartyNotices" "$root/tmp/bundle"
cp target/release/veles-core "$contents/MacOS/veles-core"
cp runtime/native/libonnxruntime.dylib runtime/native/libsherpa-onnx-c-api.dylib "$contents/Frameworks/"
cp packaging/assets/gigaam_v3.onnx "$resources/"
cp packaging/runtime-assets.sha256 "$resources/runtime-assets.sha256"
cp LICENSE "$resources/ThirdPartyNotices/Veles-Core.txt"
cp packaging/Diarization-models-NOTICE.txt packaging/Sherpa-ONNX-LICENSE.txt packaging/ONNX-ASR-LICENSE.txt runtime/native/ONNXRuntime-LICENSE.txt runtime/native/ONNXRuntime-ThirdPartyNotices.txt "$resources/ThirdPartyNotices/"
"$cargo_bin" metadata --locked --format-version 1 --filter-platform "$(rustc -vV | sed -n 's/^host: //p')" | target/release/veles-core license-report > "$resources/ThirdPartyNotices/Core-dependencies.txt"
sysroot="$(rustc --print sysroot)"
cp "$sysroot/share/doc/rust/COPYRIGHT-library.html" "$resources/ThirdPartyNotices/Rust-COPYRIGHT-library.html"
cp "$sysroot/share/doc/rust/COPYRIGHT.html" "$resources/ThirdPartyNotices/Rust-COPYRIGHT.html"
version="$(target/release/veles-core --version)"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>veles-core</string>
<key>CFBundleIdentifier</key><string>io.github.velesui.desktop.core</string>
<key>CFBundleName</key><string>VelesCore</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
manifest="$resources/bundle-manifest.json"
plutil -create xml1 "$manifest"
for field in core_version architecture minimum_macos runtime_kind rust_version onnx_runtime_version lock_sha256; do
  case "$field" in
    core_version) value="$version" ;;
    architecture) value=arm64 ;;
    minimum_macos) value=14.0 ;;
    runtime_kind) value=rust ;;
    rust_version) value="$(rustc --version)" ;;
    onnx_runtime_version) value="$(cat packaging/onnxruntime.version)" ;;
    lock_sha256) value="$(shasum -a 256 Cargo.lock | awk '{print $1}')" ;;
  esac
  plutil -insert "$field" -string "$value" "$manifest"
done
plutil -insert protocol_version -integer 1 "$manifest"
plutil -convert json -r "$manifest"
(cd "$app" && shasum -a 256 -c Contents/Resources/runtime-assets.sha256)
if [[ -d tmp/bundle/VelesCore.app ]]; then mv tmp/bundle/VelesCore.app "$stage/previous.app"; fi
mv "$app" tmp/bundle/VelesCore.app
echo 'Built tmp/bundle/VelesCore.app (Rust, no Python or model weights)' >&2
