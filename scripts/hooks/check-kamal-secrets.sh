#!/usr/bin/env bash
set -euo pipefail

status=0
for file in "$@"; do
  lines=$(grep -nv -e '^$' -e '^\([A-Z0-9_][A-Z0-9_]*\)=\$\1$' "$file" | cut -d: -f1 | paste -sd, -) || true
  if [ -n "$lines" ]; then
    echo "$file: line $lines must read NAME=\$NAME; keep the value in the app's GitHub environment"
    status=1
  fi
done
exit "$status"
