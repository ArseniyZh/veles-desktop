#!/bin/bash
set -euo pipefail
app="${1:?Usage: check-local-signing.sh APP [PREVIOUS_APP]}"
codesign --verify --deep --strict "$app"
requirement="$(codesign -d -r- "$app" 2>&1 | sed -n 's/^#\{0,1\} *designated => //p')"
[[ ( "$requirement" == *certificate* || "$requirement" == *anchor* ) && "$requirement" != cdhash* ]] || {
  echo 'Unstable app identity: run make local-signing and rebuild. Ad-hoc signing cannot preserve permissions across rebuilds.' >&2
  exit 1
}
if [[ -n "${2:-}" ]]; then
  previous="$2"
  codesign --verify --deep --strict "$previous"
  previous_requirement="$(codesign -d -r- "$previous" 2>&1 | sed -n 's/^#\{0,1\} *designated => //p')"
  [[ ( "$previous_requirement" == *certificate* || "$previous_requirement" == *anchor* ) && "$previous_requirement" != cdhash* ]] || {
    echo 'Previous app has no stable signing identity' >&2; exit 1;
  }
  codesign --verify -R "=$previous_requirement" "$app"
  codesign --verify -R "=$requirement" "$previous"
fi
echo "Stable code identity verified: $requirement"
