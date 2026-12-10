#!/bin/bash
set -euo pipefail
artifact="${1:?DMG path is required}"
logs="${2:?Log directory is required}"
root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$logs"
logs="$(cd "$logs" && pwd -P)"
if [[ -f "$logs/result.txt" ]]; then rm "$logs/result.txt"; fi
temporary="$(mktemp -d /tmp/veles-e2e.XXXXXX)"
mounted=false
cleanup_image() {
  local exit_status=$?
  trap - EXIT
  if [[ "$mounted" == true ]] && ! hdiutil detach "$temporary/mount" -quiet; then
    echo "Could not detach the test image; retained $temporary" >&2
    exit 1
  fi
  # Удаляется только созданный этим тестом каталог с копией приложения, не данные Veles.
  /usr/bin/find "$temporary" -depth -delete || exit_status=1
  exit "$exit_status"
}
trap cleanup_image EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$temporary/mount"
hdiutil verify "$artifact" > "$logs/image-verify.log"
hdiutil attach -readonly -nobrowse -mountpoint "$temporary/mount" "$artifact" > "$logs/mount.log"
mounted=true
bash "$root/scripts/verify-release.sh" "$temporary/mount/Veles.app" > "$logs/contents.log" 2>&1
test "$(readlink "$temporary/mount/Applications")" = /Applications
bash "$root/scripts/smoke-app.sh" "$temporary/mount/Veles.app" "$logs/from-image"
mkdir -p "$temporary/Applications with spaces"
ditto "$temporary/mount/Veles.app" "$temporary/Applications with spaces/Veles.app"
hdiutil detach "$temporary/mount" -quiet
mounted=false
installed="$temporary/Applications with spaces/Veles.app"
bash "$root/scripts/smoke-app.sh" "$installed" "$logs/installed-first"
bash "$root/scripts/smoke-app.sh" "$installed" "$logs/installed-reopen"
echo 'DMG verification, direct launch, installation copy and repeat launch passed' | tee "$logs/result.txt"
