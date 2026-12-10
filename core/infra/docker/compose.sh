#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Linux || -z "${SSH_CONNECTION:-}" ]]; then
    echo 'Docker разрешён только на homeserver через SSH. Выполните команду через ssh homeserver.' >&2
    exit 1
fi

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export LOCAL_UID="$(id -u)"
export LOCAL_GID="$(id -g)"

exec docker compose \
    --project-name veles-core \
    --project-directory "$PROJECT_ROOT" \
    --env-file /dev/null \
    --file "$PROJECT_ROOT/compose.yaml" \
    "$@"
