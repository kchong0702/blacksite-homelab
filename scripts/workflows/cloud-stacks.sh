#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  aws) echo '["prod/aws/network","prod/aws/ec2"]' ;;
  gcp) echo '["prod/gcp/network","prod/gcp/gce"]' ;;
  tencent) echo '["prod/tencent/network","prod/tencent/lighthouse"]' ;;
  contabo) echo '["prod/contabo/vps"]' ;;
  *) echo "Unknown cloud: ${1:-}" >&2; exit 1 ;;
esac
