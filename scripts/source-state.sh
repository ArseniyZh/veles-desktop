#!/bin/bash

source_fingerprint() (
  local repository
  repository="$(git -C "${1:?Repository path is required}" rev-parse --show-toplevel)" || return
  cd "$repository" || return
  {
    git diff --binary HEAD
    while IFS= read -r -d '' source; do
      printf '%s\0' "$source"
      if [[ -L "$source" ]]; then
        printf 'symlink\0'
        readlink "$source"
      else
        if [[ -x "$source" ]]; then printf 'executable\0'; else printf 'file\0'; fi
        git hash-object --no-filters -- "$source"
      fi
    done < <(git ls-files --others --exclude-standard -z)
  } | shasum -a 256 | awk '{print $1}'
)

require_clean_sources() {
  if [[ -n "$(git -C "$1" status --porcelain --untracked-files=normal)" ]]; then
    echo 'Release requires a clean monorepository checkout' >&2
    return 1
  fi
}

verify_source_snapshot() {
  if [[ "$2" != "$(git -C "$1" rev-parse HEAD)" || "$3" != "$(source_fingerprint "$1")" ]]; then
    echo 'Monorepository sources changed during the build; run the command again' >&2
    return 1
  fi
}
