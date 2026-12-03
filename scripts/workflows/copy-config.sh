#!/usr/bin/env bash
set -euo pipefail

usage="Usage: $0 APP SERVICE HOST REVISION"
app=${1:?$usage}
service=${2:?$usage}
host=${3:?$usage}
revision=${4:?$usage}
root=$(cd "$(dirname "$0")/../.." && pwd)
source="$root/kamal/$app/config/$service"
dir="/srv/$app/config/$service"

[ -d "$source" ] || exit 0

tar -C "$source" -cf - . | ssh "deploy@$host" "
  set -e
  if [ -d '$dir/$revision' ]; then
    cat > /dev/null
  else
    rm -rf '$dir/.incoming' && mkdir -p '$dir/.incoming'
    tar -xf - -C '$dir/.incoming'
    mv '$dir/.incoming' '$dir/$revision'
  fi
  ls -1t '$dir' | tail -n +6 | sed 's|^|$dir/|' | xargs -r rm -rf
"
