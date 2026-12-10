#!/bin/bash
set -euo pipefail
readonly VM_SERVICE_POLL_INTERVAL_SECONDS=0.2
readonly VM_SERVICE_STARTUP_POLLS=150
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/application-process.sh"
cd "$root"
[[ -f macos/Runner/Configs/Signing.local.xcconfig ]] || {
  echo 'Run make local-signing and make local-signing-access first' >&2; exit 2;
}
[[ -z "$(pgrep -x Veles || true)" ]] || {
  echo 'Quit Veles before make dev; an existing recording will not be interrupted automatically.' >&2; exit 2;
}
flutter build macos --debug
app="$root/build/macos/Build/Products/Debug/Veles.app"
bash scripts/check-local-signing.sh "$app"
mkdir -p "$root/build/e2e-tools"
quit_application="$root/build/e2e-tools/quit-application"
if [[ ! -x "$quit_application" || "$root/scripts/quit-application.swift" -nt "$quit_application" ]]; then
  xcrun swiftc "$root/scripts/quit-application.swift" -o "$quit_application"
fi
umask 077
logs="$root/build/dev"
mkdir -p "$logs"
# Launch Services не открывает перенаправления в защищённом Desktop-каталоге.
launch_logs="$(mktemp -d /tmp/veles-dev.XXXXXX)"
launch_requested=false
save_launch_logs() {
  local exit_status=$?
  local process_id
  trap - EXIT
  if [[ "$launch_requested" == true ]]; then
    process_id="$(application_pid "$app/Contents/MacOS/Veles")"
    if [[ -n "$process_id" ]] && ! "$quit_application" "$process_id"; then
      echo "Could not close the development app (PID $process_id); logs: $logs" >&2
      exit_status=1
    fi
  fi
  if ! cp "$launch_logs/stdout.log" "$launch_logs/stderr.log" "$logs/"; then
    echo "Could not save launch logs; retained at $launch_logs" >&2
    exit 1
  fi
  rm -rf "$launch_logs"
  exit "$exit_status"
}
trap save_launch_logs EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
: > "$launch_logs/stdout.log"
: > "$launch_logs/stderr.log"
# Launch Services делает Veles ответственным за TCC, вместо родительского Terminal.
launch_requested=true
open -n -g -a "$app" --stdout "$launch_logs/stdout.log" --stderr "$launch_logs/stderr.log" --args --library
service_url=""
for ((attempt = 0; attempt < VM_SERVICE_STARTUP_POLLS; attempt++)); do
  service_url="$(sed -nE 's#.*The Dart VM service is listening on (http://127\.0\.0\.1:[0-9]+/[^[:space:]]+).*#\1#p' "$launch_logs/stdout.log" | head -1)"
  if [[ -n "$service_url" ]]; then break; fi
  sleep "$VM_SERVICE_POLL_INTERVAL_SECONDS"
done
[[ -n "$service_url" ]] || {
  echo "Dart VM Service not found. Veles logs: $logs" >&2; exit 1;
}
flutter attach -d macos --debug-url "$service_url"
