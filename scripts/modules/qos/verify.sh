#!/usr/bin/env bash
# Module: qos / verify
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

need=false
ans_true qos.cake_lan && need=true
ans_true services.sqm && need=true
ans_true qos.cake_tunnels && need=true
if [[ "$need" != "true" ]]; then
  exit 0
fi

if ! systemctl is-enabled ubrouter-sqm.service >/dev/null 2>&1; then
  die "qos: ubrouter-sqm.service not enabled"
fi
# soft: qdisc may appear after iface is up
info "qos: verify OK (unit enabled)"
exit 0
