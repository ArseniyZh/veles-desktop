#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
temporary="$(mktemp -d /tmp/veles-dev-tests.XXXXXX)"
trap 'rm -rf "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
fixture="$temporary/Desktop with spaces"
mkdir -p "$fixture/scripts" "$fixture/macos/Runner/Configs" "$fixture/build/e2e-tools" "$temporary/bin"
cp "$root/scripts/dev.sh" "$root/scripts/application-process.sh" "$fixture/scripts/"
: > "$fixture/macos/Runner/Configs/Signing.local.xcconfig"
printf '#!/bin/bash\nexit 0\n' > "$fixture/scripts/check-local-signing.sh"

# Подменяются только внешние процессы; проверяется настоящий lifecycle dev.sh.
cat > "$temporary/bin/flutter" <<'SH'
#!/bin/bash
if [[ "$1" == attach ]]; then exit "$ATTACH_EXIT"; fi
SH
cat > "$temporary/bin/open" <<'SH'
#!/bin/bash
if [[ "$OPEN_EXIT" != 0 ]]; then exit "$OPEN_EXIT"; fi
while [[ "$#" -gt 0 ]]; do
  if [[ "$1" == --stdout ]]; then
    printf 'The Dart VM service is listening on http://127.0.0.1:12345/test/\n' > "$2"
    break
  fi
  shift
done
: > "$PROCESS_MARKER"
SH
cat > "$temporary/bin/ps" <<'SH'
#!/bin/bash
if [[ -f "$PROCESS_MARKER" ]]; then printf '4242 %s\n' "$APP_EXECUTABLE"; fi
SH
printf '#!/bin/bash\nexit 1\n' > "$temporary/bin/pgrep"
cat > "$fixture/build/e2e-tools/quit-application" <<'SH'
#!/bin/bash
[[ "$1" == 4242 ]] || exit 2
printf '%s\n' "$1" >> "$QUIT_LOG"
if [[ "$QUIT_EXIT" != 0 ]]; then exit "$QUIT_EXIT"; fi
rm "$PROCESS_MARKER"
SH
chmod +x "$temporary/bin/"* "$fixture/build/e2e-tools/quit-application"
export PATH="$temporary/bin:$PATH"
export PROCESS_MARKER="$temporary/running" QUIT_LOG="$temporary/quit.log"
export APP_EXECUTABLE="$fixture/build/macos/Build/Products/Debug/Veles.app/Contents/MacOS/Veles"

for scenario in normal attach-failure launch-failure quit-failure; do
  export ATTACH_EXIT=0 OPEN_EXIT=0 QUIT_EXIT=0
  expected_exit=0
  case "$scenario" in
    attach-failure) ATTACH_EXIT=17; expected_exit=17 ;;
    launch-failure) OPEN_EXIT=9; expected_exit=9 ;;
    quit-failure) QUIT_EXIT=3; expected_exit=1 ;;
  esac
  rm -f "$PROCESS_MARKER" "$QUIT_LOG"
  actual_exit=0
  bash "$fixture/scripts/dev.sh" > "$temporary/$scenario.log" 2>&1 || actual_exit=$?
  [[ "$actual_exit" == "$expected_exit" ]] || { cat "$temporary/$scenario.log" >&2; exit 1; }
  test -f "$fixture/build/dev/stdout.log"
  test -f "$fixture/build/dev/stderr.log"
  case "$scenario" in
    launch-failure) test ! -f "$QUIT_LOG" ;;
    quit-failure)
      test -f "$PROCESS_MARKER"
      grep -q 'Could not close the development app' "$temporary/$scenario.log"
      ;;
    *) test ! -f "$PROCESS_MARKER"; grep -qx 4242 "$QUIT_LOG" ;;
  esac
done
echo 'Development lifecycle passed: normal exit, attach failure, launch failure and quit failure'
