#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../terraform"
[ -d prod/apps ] || { echo '[]'; exit 0; }
case "${1:-}" in
  infrastructure) find prod/apps -mindepth 2 -maxdepth 2 -type d ! -name bytebase ;;
  databases) find prod/apps -mindepth 2 -maxdepth 2 -type d -name bytebase ;;
  *) echo "Usage: $0 infrastructure|databases" >&2; exit 1 ;;
esac | sort | jq -Rsc 'split("\n") | map(select(. != ""))'
