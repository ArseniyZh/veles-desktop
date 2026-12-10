#!/bin/bash
set -euo pipefail
app="$(cd "${1:?Built app path is required}" && pwd -P)"
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ -z "$(pgrep -x Veles || true)" ]] || { echo 'Close Veles before release-tool tests' >&2; exit 2; }
temporary="$(mktemp -d /tmp/veles-release-tests.XXXXXX)"
cleanup_tests() {
  local exit_status=$?
  trap - EXIT
  if [[ "$exit_status" != 0 ]]; then
    echo "Release-tool test failed; diagnostics retained at $temporary" >&2
    exit "$exit_status"
  fi
  /usr/bin/find "$temporary" -depth -delete || exit_status=1
  exit "$exit_status"
}
trap cleanup_tests EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fixture="$temporary/fixture"
mkdir -p "$fixture/scripts" "$fixture/build/e2e-tools"
cp "$root/scripts/smoke-app.sh" "$root/scripts/window-probe.swift" "$root/scripts/quit-application.swift" "$root/scripts/application-process.sh" "$fixture/scripts/"
# Ошибка тестового probe моделируется в отдельном каталоге, не заменяя рабочий инструмент.
printf '#!/bin/bash\nexit 2\n' > "$fixture/build/e2e-tools/window-probe"
chmod +x "$fixture/build/e2e-tools/window-probe"
probe_status=0
bash "$fixture/scripts/smoke-app.sh" "$app" "$temporary/probe-failure" > "$temporary/probe-failure.log" 2>&1 || probe_status=$?
[[ "$probe_status" == 2 ]] || { cat "$temporary/probe-failure.log" >&2; exit 1; }
grep -q 'Window probe failed with status 2' "$temporary/probe-failure.log" || { cat "$temporary/probe-failure.log" >&2; exit 1; }
[[ -z "$(pgrep -x Veles || true)" ]] || { echo 'Failed smoke test left Veles running' >&2; exit 1; }

mkdir "$temporary/stale-result"
printf 'Previous success\n' > "$temporary/stale-result/result.txt"
if bash "$root/scripts/e2e-bundle.sh" "$temporary/missing.dmg" "$temporary/stale-result" > "$temporary/image-failure.log" 2>&1; then
  echo 'Missing image was accepted' >&2
  exit 1
fi
[[ ! -e "$temporary/stale-result/result.txt" ]] || { echo 'Failed E2E test retained a success marker' >&2; exit 1; }

for tool in window-probe quit-application; do
  xcrun swiftc "$root/scripts/$tool.swift" -o "$temporary/$tool"
  for invalid_pid in invalid 0 -1; do
    argument_status=0
    "$temporary/$tool" "$invalid_pid" > "$temporary/argument.log" 2>&1 || argument_status=$?
    [[ "$argument_status" == 2 ]] || { cat "$temporary/argument.log" >&2; exit 1; }
    grep -q "Usage: $tool" "$temporary/argument.log" || { cat "$temporary/argument.log" >&2; exit 1; }
  done
done
echo 'Release-tool error propagation, process cleanup and invalid-input checks passed'
