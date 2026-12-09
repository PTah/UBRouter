#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

WORKDIR="${UBROUTER_WORKDIR:-/var/lib/ubrouter/work}"
clients_json="[]"
servers_json="[]"
[[ -f "$WORKDIR/vpn/clients.json" ]] && clients_json="$(cat "$WORKDIR/vpn/clients.json")"
[[ -f "$WORKDIR/vpn/servers.json" ]] && servers_json="$(cat "$WORKDIR/vpn/servers.json")"
[[ "$clients_json" == "[]" ]] && clients_json="$(ans_get_json vpn.clients)"
[[ "$servers_json" == "[]" ]] && servers_json="$(ans_get_json vpn.servers)"

names="$(python3 - "$clients_json" "$servers_json" <<'PY'
import json, sys
c = [x for x in (json.loads(sys.argv[1] or "[]") or []) if (x.get("type") or "") == "wireguard"]
s = [x for x in (json.loads(sys.argv[2] or "[]") or []) if (x.get("type") or "") == "wireguard"]
if not c and not s:
    raise SystemExit(0)
for x in c + s:
    n = (x.get("name") or "").strip()
    if n:
        print(n)
PY
)" || true

[[ -n "$names" ]] || { info "wireguard: verify skip (not configured)"; exit 0; }

fail=0
while IFS= read -r name; do
  [[ -n "$name" ]] || continue
  if ! ip link show "$name" >/dev/null 2>&1; then
    warn "wireguard: нет интерфейса $name"
    fail=1
  fi
done <<<"$names"
[[ "$fail" -eq 0 ]] || die "wireguard: verify failed — ожидаемые wg-интерфейсы не подняты"
info "wireguard: verify OK"
