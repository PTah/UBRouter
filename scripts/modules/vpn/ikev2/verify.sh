#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

WORKDIR="${UBROUTER_WORKDIR:-/var/lib/ubrouter/work}"
need_check=false
if [[ -f "$WORKDIR/vpn/clients.json" ]] && grep -q '"ikev2"' "$WORKDIR/vpn/clients.json" 2>/dev/null; then
  need_check=true
fi
if [[ -f "$WORKDIR/vpn/servers.json" ]] && grep -q '"ikev2"' "$WORKDIR/vpn/servers.json" 2>/dev/null; then
  need_check=true
fi
if ans_get_json vpn.servers 2>/dev/null | grep -q ikev2; then need_check=true; fi
if ans_get_json vpn.clients 2>/dev/null | grep -q ikev2; then need_check=true; fi

if [[ "$need_check" != "true" ]]; then
  info "ikev2: verify skip (not configured)"
  exit 0
fi

command -v swanctl >/dev/null 2>&1 || die "ikev2: swanctl не установлен"
systemctl is-active --quiet strongswan-starter 2>/dev/null \
  || systemctl is-active --quiet strongswan 2>/dev/null \
  || systemctl is-active --quiet charon-systemd 2>/dev/null \
  || warn "ikev2: strongswan unit не active (проверяем swanctl)"

swanctl --list-conns >/dev/null 2>&1 || die "ikev2: swanctl --list-conns failed"
info "ikev2: verify OK"
