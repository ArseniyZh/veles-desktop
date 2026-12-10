#!/bin/bash
set -euo pipefail
readonly POLL_INTERVAL_SECONDS=0.2
readonly STARTUP_POLLS=50
readonly OBSERVATION_POLLS=40
readonly SHUTDOWN_POLLS=50

app="$(cd "${1:?App path is required}" && pwd -P)"
logs="${2:?Log directory is required}"
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/application-process.sh"
mkdir -p "$logs" "$root/build/e2e-tools"
[[ -z "$(pgrep -x Veles || true)" ]] || { echo 'Close existing Veles instances before the E2E test' >&2; exit 2; }
for log in stdout.log stderr.log window.json; do
  : > "$logs/$log"
done
probe="$root/build/e2e-tools/window-probe"
quit_application="$root/build/e2e-tools/quit-application"
for tool in window-probe quit-application; do
  if [[ ! -x "$root/build/e2e-tools/$tool" || "$root/scripts/$tool.swift" -nt "$root/build/e2e-tools/$tool" ]]; then
    xcrun swiftc "$root/scripts/$tool.swift" -o "$root/build/e2e-tools/$tool"
  fi
done
executable="$app/Contents/MacOS/Veles"
process_id=""
launch_requested=false
temporary_logs="$(mktemp -d /tmp/veles-launch.XXXXXX)"

wait_for_application_exit() {
  local attempt
  for ((attempt = 0; attempt < SHUTDOWN_POLLS; attempt++)); do
    if ! kill -0 "$process_id" 2>/dev/null; then
      process_id=""
      return 0
    fi
    sleep "$POLL_INTERVAL_SECONDS"
  done
  return 1
}

terminate_application() {
  if [[ -z "$process_id" && "$launch_requested" == true ]]; then
    process_id="$(application_pid "$executable")"
  fi
  [[ -n "$process_id" ]] || return 0
  if kill -0 "$process_id" 2>/dev/null; then
    "$quit_application" "$process_id" || return 1
  fi
  wait_for_application_exit
}

cleanup_process() {
  local exit_status=$?
  trap - EXIT
  if ! terminate_application; then
    echo 'Veles did not stop after the quit request; forcing test-process cleanup' >&2
    if ! kill -KILL "$process_id" || ! wait_for_application_exit; then
      echo "Could not stop test process $process_id" >&2
    fi
    exit_status=1
  fi
  if cp "$temporary_logs/stdout.log" "$temporary_logs/stderr.log" "$logs/"; then
    /usr/bin/find "$temporary_logs" -depth -delete || exit_status=1
  else
    echo "Could not save launch logs; retained $temporary_logs" >&2
    exit_status=1
  fi
  exit "$exit_status"
}
trap cleanup_process EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
launch_requested=true
# Launch Services не может открыть перенаправления в защищённом Desktop-каталоге.
# После остановки приложения логи копируются из /tmp в каталог отчёта.
: > "$temporary_logs/stdout.log"
: > "$temporary_logs/stderr.log"
open -n -g -a "$app" --stdout "$temporary_logs/stdout.log" --stderr "$temporary_logs/stderr.log"
for ((attempt = 0; attempt < STARTUP_POLLS; attempt++)); do
  process_id="$(application_pid "$executable")"
  if [[ -n "$process_id" ]]; then break; fi
  sleep "$POLL_INTERVAL_SECONDS"
done
[[ -n "$process_id" ]] || { echo 'Veles did not start; inspect crash reports' >&2; exit 1; }
window_visible=false
for ((observation = 0; observation < OBSERVATION_POLLS; observation++)); do
  kill -0 "$process_id" 2>/dev/null || { echo 'Veles crashed during startup' >&2; exit 1; }
  probe_status=0
  "$probe" "$process_id" > "$logs/window.json" || probe_status=$?
  case "$probe_status" in
    0) window_visible=true ;;
    1) window_visible=false ;;
    *) echo "Window probe failed with status $probe_status" >&2; exit "$probe_status" ;;
  esac
  sleep "$POLL_INTERVAL_SECONDS"
done
[[ "$window_visible" == true ]] || { echo 'Veles did not show a normal window with regular activation policy' >&2; exit 1; }
if grep -E 'Unhandled Exception|Library not loaded|code signature.*not valid' "$temporary_logs/stderr.log"; then
  echo 'Application startup reported an error' >&2
  exit 1
fi
terminate_application || { echo 'Veles did not terminate' >&2; exit 1; }
echo "Application launch, regular activation, main window and termination passed: $app"
