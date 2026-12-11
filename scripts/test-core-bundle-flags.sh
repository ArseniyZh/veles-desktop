#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
temporary="$(mktemp -d /tmp/veles-bundle-flags.XXXXXX)"
trap 'rm -rf "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
fixture="$temporary/Core with spaces"
mkdir -p "$fixture/scripts"
cp "$root/core/scripts/bundle.sh" "$fixture/scripts/"
# Подготовка runtime не относится к проверке аргументов компилятора.
printf '#!/bin/bash\nexit 0\n' > "$fixture/scripts/native-runtime.sh"
cp "$fixture/scripts/native-runtime.sh" "$fixture/scripts/diarization-runtime.sh"
cat > "$temporary/cargo" <<'SH'
#!/bin/bash
set -euo pipefail
printf '%s' "$CARGO_ENCODED_RUSTFLAGS" > "$CAPTURE_PATH"
exit 23
SH
chmod +x "$temporary/cargo"
fixture="$(cd "$fixture" && pwd -P)"
remap="--remap-path-prefix=$fixture=veles-core"

for scenario in default whitespace encoded empty-encoded; do
  (
    unset RUSTFLAGS CARGO_ENCODED_RUSTFLAGS
    case "$scenario" in
      default) expected="$remap" ;;
      whitespace)
        export RUSTFLAGS=$' \t-C opt-level=1\n--cfg=literal* \r'
        expected=$'-C\x1fopt-level=1\x1f--cfg=literal*\x1f'"$remap"
        ;;
      encoded)
        export RUSTFLAGS='--cfg=ignored'
        export CARGO_ENCODED_RUSTFLAGS=$'-C\x1flink-arg=/path with spaces'
        expected="$CARGO_ENCODED_RUSTFLAGS"$'\x1f'"$remap"
        ;;
      empty-encoded)
        export RUSTFLAGS='--cfg=ignored'
        export CARGO_ENCODED_RUSTFLAGS=''
        expected="$remap"
        ;;
    esac
    export CARGO="$temporary/cargo" CAPTURE_PATH="$temporary/$scenario.flags"
    build_exit=0
    bash "$fixture/scripts/bundle.sh" > "$temporary/$scenario.log" 2>&1 || build_exit=$?
    [[ "$build_exit" == 23 ]] || { cat "$temporary/$scenario.log" >&2; exit 1; }
    [[ "$(cat "$CAPTURE_PATH")" == "$expected" ]] || { echo "Invalid compiler flags: $scenario" >&2; exit 1; }
  )
done
echo 'Core bundle flags passed: spaces, inherited whitespace flags and encoded flag precedence'
