#!/bin/bash

application_pid() {
  local executable="$1"
  ps -axww -o pid=,comm= | while read -r candidate_id candidate_path; do
    if [[ "$candidate_path" == "$executable" ]]; then printf '%s\n' "$candidate_id"; fi
  done
}
