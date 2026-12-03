#!/usr/bin/env bash
set -euo pipefail

usage="Usage: $0 APP SERVICE HOST REVISION"
app=${1:?$usage}
service=${2:?$usage}
host=${3:?$usage}
revision=${4:?$usage}
root=$(cd "$(dirname "$0")/../.." && pwd)
source="$root/kamal/$app/$service"
dir="/srv/$app/config/$service"

[ -n "$(ls -A "$source" | grep -vE '^deploy(\..+)?\.yml$')" ] || exit 0

tar -C "$source" --exclude=deploy.yml --exclude='deploy.*.yml' -cf - . | ssh "deploy@$host" "
  set -e
  if [ -f '$dir/$revision/.copied' ]; then
    cat > /dev/null
  else
    rm -rf '$dir/.incoming' '$dir/$revision' && mkdir -p '$dir/.incoming'
    tar -xf - -C '$dir/.incoming'
    touch '$dir/.incoming/.copied' '$dir/.incoming'
    mv '$dir/.incoming' '$dir/$revision'
  fi
  ls -1t '$dir' | tail -n +11 | sed 's|^|$dir/|' | xargs -r rm -rf || echo 'Could not prune old revisions in $dir' >&2
"
