#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/source-state.sh"
temporary="$(mktemp -d /tmp/veles-source-tests.XXXXXX)"
trap 'rm -rf "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
repository="$temporary/repository with spaces"
mkdir -p "$repository/core" "$repository/desktop"
git -C "$repository" init -q
git -C "$repository" config core.filemode true
printf '/build/\n' > "$repository/.gitignore"
printf 'Initial\n' > "$repository/README.md"
printf 'Core\n' > "$repository/core/input.txt"
printf 'Desktop\n' > "$repository/desktop/input.txt"
git -C "$repository" add .
# Коммиты создаются только в изолированном тестовом репозитории, без пользовательских hooks.
git -C "$repository" -c user.name='Veles Test' -c user.email='test@example.invalid' \
  -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm 'Initial fixture'
revision="$(git -C "$repository" rev-parse HEAD)"
baseline="$(source_fingerprint "$repository")"
require_clean_sources "$repository"
[[ "$baseline" == "$(source_fingerprint "$repository/core")" ]]
verify_source_snapshot "$repository" "$revision" "$baseline"

mkdir "$repository/build"
printf 'Generated\n' > "$repository/build/output.txt"
[[ "$baseline" == "$(source_fingerprint "$repository")" ]]
require_clean_sources "$repository"

for path in README.md core/input.txt desktop/input.txt; do
  printf 'Changed\n' >> "$repository/$path"
  [[ "$baseline" != "$(source_fingerprint "$repository")" ]]
  if verify_source_snapshot "$repository" "$revision" "$baseline" 2> "$temporary/error.log"; then
    echo "Build accepted a changed source: $path" >&2; exit 1;
  fi
  grep -q 'sources changed during the build' "$temporary/error.log"
  git -C "$repository" restore -- "$path"
done

untracked="$repository/desktop/new source.txt"
printf 'Untracked\n' > "$untracked"
new_fingerprint="$(source_fingerprint "$repository")"
[[ "$baseline" != "$new_fingerprint" ]]
if require_clean_sources "$repository" 2> "$temporary/error.log"; then
  echo 'Release accepted an untracked source' >&2; exit 1;
fi
grep -q 'clean monorepository checkout' "$temporary/error.log"
chmod +x "$untracked"
[[ "$new_fingerprint" != "$(source_fingerprint "$repository")" ]]
rm "$untracked"

ln -s input.txt "$repository/desktop/link"
link_fingerprint="$(source_fingerprint "$repository")"
rm "$repository/desktop/link"
ln -s ../core/input.txt "$repository/desktop/link"
[[ "$link_fingerprint" != "$(source_fingerprint "$repository")" ]]
rm "$repository/desktop/link"

printf 'Staged\n' >> "$repository/core/input.txt"
unstaged_fingerprint="$(source_fingerprint "$repository")"
git -C "$repository" add core/input.txt
[[ "$unstaged_fingerprint" == "$(source_fingerprint "$repository")" ]]
if require_clean_sources "$repository" 2> "$temporary/error.log"; then
  echo 'Release accepted a staged change' >&2; exit 1;
fi
git -C "$repository" restore --staged -- core/input.txt
git -C "$repository" restore -- core/input.txt
rm "$repository/desktop/input.txt"
[[ "$baseline" != "$(source_fingerprint "$repository")" ]]
git -C "$repository" restore -- desktop/input.txt

git -C "$repository" -c user.name='Veles Test' -c user.email='test@example.invalid' \
  -c commit.gpgsign=false -c core.hooksPath=/dev/null commit --allow-empty -qm 'Changed revision'
[[ "$baseline" == "$(source_fingerprint "$repository")" ]]
if verify_source_snapshot "$repository" "$revision" "$baseline" 2> "$temporary/error.log"; then
  echo 'Build accepted a changed revision' >&2; exit 1;
fi
echo 'Source-state checks passed: nested paths, ignored output, changes, file modes, symlinks, staging and revisions'
