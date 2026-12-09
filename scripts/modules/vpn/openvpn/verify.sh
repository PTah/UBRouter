#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

WORKDIR="${UBROUTER_WORKDIR:-/var/lib/ubrouter/work}"
servers_json="[]"
[[ -f "$WORKDIR/vpn/servers.json" ]] && servers_json="$(cat "$WORKDIR/vpn/servers.json")"
[[ "$servers_json" == "[]" ]] && servers_json="$(ans_get_json vpn.servers)"
clients_json="[]"
[[ -f "$WORKDIR/vpn/clients.json" ]] && clients_json="$(cat "$WORKDIR/vpn/clients.json")"
[[ "$clients_json" == "[]" ]] && clients_json="$(ans_get_json vpn.clients)"

names="$(python3 - "$servers_json" "$clients_json" <<'PY'
import json, sys
servers = [s for s in (json.loads(sys.argv[1] or "[]") or []) if (s.get("type") or "") == "openvpn"]
clients = [c for c in (json.loads(sys.argv[2] or "[]") or []) if (c.get("type") or "") == "openvpn"]
if not servers and not clients:
    raise SystemExit(0)
for s in servers:
    n = s.get("name") or "ovpn-server"
    print(f"server:{n}")
for c in clients:
    n = c.get("name") or ""
    if n:
        print(f"client:{n}")
PY
)" || true

[[ -n "$names" ]] || { info "openvpn: verify skip (not configured)"; exit 0; }

fail=0
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  kind="${line%%:*}"
  name="${line#*:}"
  if [[ "$kind" == "server" ]]; then
    if ! systemctl is-active --quiet "openvpn-server@${name}" 2>/dev/null \
      && ! systemctl is-active --quiet "openvpn@${name}" 2>/dev/null; then
      warn "openvpn: server unit не active ($name)"
      fail=1
    fi
  else
    if ! ip link show "tun-${name}" >/dev/null 2>&1 \
      && ! ip link show "tap-${name}" >/dev/null 2>&1 \
      && ! ip link show "$name" >/dev/null 2>&1; then
      # client may use imported conf with arbitrary dev — soft if unit exists
      if ! systemctl is-active --quiet "openvpn-client@${name}" 2>/dev/null \
        && ! systemctl is-active --quiet "openvpn@${name}" 2>/dev/null; then
        warn "openvpn: client $name не виден (iface/unit)"
        fail=1
      fi
    fi
  fi
done <<<"$names"

[[ "$fail" -eq 0 ]] || die "openvpn: verify failed"
info "openvpn: verify OK"
