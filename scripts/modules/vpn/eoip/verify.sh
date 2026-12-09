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
[[ -f "$WORKDIR/vpn/clients.json" ]] && clients_json="$(cat "$WORKDIR/vpn/clients.json")"
[[ "$clients_json" == "[]" ]] && clients_json="$(ans_get_json vpn.clients)"

names="$(python3 -c 'import json,sys; print("\n".join((c.get("name") or "eoip0") for c in (json.loads(sys.argv[1] or "[]") or []) if (c.get("type") or "")=="eoip"))' "$clients_json")"
[[ -n "$names" ]] || { info "eoip: verify skip (not configured)"; exit 0; }

fail=0
while IFS= read -r name; do
  [[ -n "$name" ]] || continue
  if ! ip tunnel show "$name" >/dev/null 2>&1 && ! ip link show "$name" >/dev/null 2>&1; then
    warn "eoip: туннель $name не найден"
    fail=1
  fi
done <<<"$names"
[[ "$fail" -eq 0 ]] || die "eoip: verify failed"
info "eoip: verify OK"
