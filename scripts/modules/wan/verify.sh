#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

iface="$(ans_get wan.interface)"
mode="$(ans_get wan.mode)"

if [[ "$mode" == "none" ]]; then
  info "wan: verify: skip (mode=none)"
  exit 0
fi

# PPPoE: L3 может появиться позже (pppd) — только наличие интерфейса/peer
if [[ "$mode" == "pppoe" ]]; then
  if ip link show "$iface" >/dev/null 2>&1 || ip link show ppp0 >/dev/null 2>&1; then
    info "wan: verify: pppoe link present"
    exit 0
  fi
  warn "wan: verify: pppoe iface/ppp0 ещё нет (ожидаемо сразу после apply)"
  exit 0
fi

if ! ip link show "$iface" >/dev/null 2>&1; then
  warn "wan: verify: $iface ещё нет (rename после netplan/reboot?)"
  exit 0
fi

if ! ip -4 route show default 2>/dev/null | grep -q .; then
  die "wan: verify: нет default route (mode=$mode iface=$iface)"
fi
info "wan: verify OK $iface mode=$mode"
