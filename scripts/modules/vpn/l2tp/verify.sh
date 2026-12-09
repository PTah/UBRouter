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

need="$(python3 -c 'import json,sys; c=[x for x in (json.loads(sys.argv[1] or "[]") or []) if (x.get("type") or "")=="l2tp"]; print("1" if c else "0")' "$clients_json")"
[[ "$need" == "1" ]] || { info "l2tp: verify skip (not configured)"; exit 0; }

systemctl is-active --quiet xl2tpd || die "l2tp: xl2tpd не active"
info "l2tp: verify OK"
