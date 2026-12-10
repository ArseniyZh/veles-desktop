#!/bin/bash
set -euo pipefail
set +x
root="$(cd "$(dirname "$0")/.." && pwd)"
keychain="$(security default-keychain -d user | sed 's/^ *"//; s/"$//')"
name='Veles Local Development'
[[ -t 0 ]] || { echo 'Run make local-signing-access in your own Terminal; do not send the password to chat.' >&2; exit 2; }
security find-key -t private -l "$name" "$keychain" >/dev/null
printf 'Login keychain password (input hidden): '
IFS= read -rs signing_password
printf '\n'
trap 'unset signing_password' EXIT
# Фильтры ограничивают изменение одним ключом Veles. Без них команда меняет все ключи.
security set-key-partition-list -S apple-tool:,apple: -s -t private -l "$name" \
  -k "$signing_password" "$keychain" >/dev/null
unset signing_password
bash "$root/scripts/setup-local-signing.sh"
