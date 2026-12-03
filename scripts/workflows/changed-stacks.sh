#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
stacks=${1:?Usage: $0 STACKS_JSON < pulls-files-json}
changed=$(jq -r '.[] | .filename, .previous_filename // empty')

if grep -qxE '\.?mise(\.local)?\.toml|\.tool-versions|\.github/workflows/(plan-infra|reusable-terraform)\.yml|\.github/actions/(r2-profile|cloud-login)/action\.yml' <<< "$changed"; then
  jq -c . <<< "$stacks"
  exit 0
fi

dirs() {
  echo "${1#"$root/"}"
  for source in $(sed -n 's/^ *source *= *"\(\.[^"]*\)"$/\1/p' "$1"/*.tf); do
    dirs "$(cd "$1/$source" && pwd)"
  done
}

for stack in $(jq -r '.[]' <<< "$stacks"); do
  for dir in $(dirs "$root/terraform/$stack"); do
    if grep -q "^$dir/" <<< "$changed"; then echo "$stack"; break; fi
  done
done | jq -Rsc 'split("\n") | map(select(. != ""))'
