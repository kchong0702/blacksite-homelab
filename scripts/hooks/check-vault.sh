#!/usr/bin/env bash
set -euo pipefail

status=0
for file in "$@"; do
  awk -v file="$file" '
    /^[[:space:]]+[A-Za-z0-9_]+:/ && !/!vault/ {
      sub(/:.*/, "", $1)
      print file ": " $1 " is not encrypted; use ansible-vault encrypt_string"
      bad = 1
    }
    END { exit bad }
  ' "$file" || status=1
done
exit "$status"
