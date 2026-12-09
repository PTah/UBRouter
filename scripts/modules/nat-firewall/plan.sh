#!/usr/bin/env bash
# Module: nat-firewall — sysctl forward + nftables NAT baseline
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require
need_root

WORKDIR="${UBROUTER_WORKDIR:-/var/lib/ubrouter/work}"
ensure_dir "$WORKDIR/nat-firewall"

wan_if="$(ans_get wan.interface)"
lan_if="$(ans_get lan.interface)"
if ans_true interfaces.bridge.enabled; then
  lan_if="$(ans_get interfaces.bridge.name)"
  [[ -n "$lan_if" ]] || lan_if=br-lan
fi

# PPPoE: L3 on ppp0 (not parent eth / vlan)
wan_mode="$(ans_get wan.mode)"
if [[ "$wan_mode" == "pppoe" ]]; then
  wan_if="ppp0"
fi

# Primary + wan.multi secondaries — NAT/forward must cover all (failover/LB)
multi_json="$(ans_get_json wan.multi 2>/dev/null || echo '[]')"
wan_ifaces="$(
  python3 - "$wan_if" "$multi_json" <<'PY'
import json, sys
primary = sys.argv[1]
seen = set()
out = []
for iface in [primary] + [
    (w or {}).get("interface")
    for w in (json.loads(sys.argv[2] or "[]") or [])
]:
    if not iface or iface in seen:
        continue
    seen.add(iface)
    out.append(iface)
print(" ".join(out))
PY
)"
[[ -n "$wan_ifaces" ]] || wan_ifaces="$wan_if"

nat=true
fw=true
ans_true services.nat || nat=false
ans_true services.firewall || fw=false
wan_ssh="$(ans_get firewall.wan_ssh)"
[[ -n "$wan_ssh" ]] || wan_ssh=deny
icmp_wan="$(ans_get firewall.icmp_wan)"
[[ -n "$icmp_wan" ]] || icmp_wan=rate

ipv6_mode="$(ans_get wan.ipv6)"
[[ -n "$ipv6_mode" ]] || ipv6_mode=off
ipv6_fwd=0
[[ "$ipv6_mode" != "off" ]] && ipv6_fwd=1
ans_true lan.ipv6.enabled 2>/dev/null && ipv6_fwd=1

cat >"$WORKDIR/nat-firewall/plan.env" <<EOF
WAN_IF=$wan_if
WAN_IFACES=$wan_ifaces
LAN_IF=$lan_if
NAT=$nat
FW=$fw
WAN_SSH=$wan_ssh
ICMP_WAN=$icmp_wan
IPV6_MODE=$ipv6_mode
IPV6_FWD=$ipv6_fwd
EOF
info "nat-firewall: plan wan=$wan_if wans=[$wan_ifaces] lan=$lan_if nat=$nat fw=$fw ipv6=$ipv6_mode"
