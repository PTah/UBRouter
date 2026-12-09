#!/usr/bin/env bash
# Module: ospf / verify — FRR up; optional Full neighbor gate for auto-rollback
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

en="$(ans_get routing.ospf.enabled 2>/dev/null || true)"
if [[ "$en" != "true" && "$en" != "1" && "$en" != "yes" ]]; then
  exit 0
fi

systemctl is-active --quiet frr 2>/dev/null || die "ospf: frr.service not active"

if ! command -v vtysh >/dev/null 2>&1; then
  die "ospf: vtysh missing"
fi

# ospfd must be listed
if ! vtysh -c 'show daemons' 2>/dev/null | grep -qw ospfd; then
  die "ospf: ospfd not running (check /etc/frr/daemons)"
fi

require=false
ans_true routing.ospf.require_neighbors 2>/dev/null && require=true
min_n="$(ans_get routing.ospf.min_neighbors 2>/dev/null || true)"
[[ -z "$min_n" || "$min_n" == "null" ]] && min_n=0
[[ "$min_n" =~ ^[0-9]+$ ]] || min_n=0
if [[ "$require" == "true" && "$min_n" -lt 1 ]]; then
  min_n=1
fi

count_full() {
  # Columns vary by FRR version; "Full/" in State is the portable signal
  vtysh -c 'show ip ospf neighbor' 2>/dev/null | awk 'BEGIN{c=0} /Full\// {c++} END{print c+0}'
}

if [[ "$min_n" -gt 0 ]]; then
  # Neighbors may take a few hellos after restart
  deadline=$((SECONDS + ${UBROUTER_OSPF_VERIFY_WAIT:-45}))
  full=0
  while (( SECONDS < deadline )); do
    full="$(count_full)"
    if [[ "$full" -ge "$min_n" ]]; then
      info "ospf: verify OK (Full neighbors=$full >= $min_n)"
      exit 0
    fi
    sleep 3
  done
  die "ospf: expected >=${min_n} Full neighbor(s), got ${full} (set require_neighbors/min_neighbors or fix peering)"
fi

info "ospf: verify OK (frr/ospfd; neighbor gate off)"
exit 0
