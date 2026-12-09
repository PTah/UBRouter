#!/usr/bin/env bash
# Module: qos — Cake/fq_codel on LAN, WAN uplink, and/or VPN tunnels
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require
need_root

cake_lan=false
cake_tun=false
cake_wan=false
ans_true qos.cake_lan && cake_lan=true
ans_true services.sqm && cake_lan=true
ans_true qos.cake_tunnels && cake_tun=true
ans_true qos.cake_wan && cake_wan=true

lan_if="$(ans_get lan.interface 2>/dev/null || true)"
if ans_true interfaces.bridge.enabled 2>/dev/null; then
  lan_if="$(ans_get interfaces.bridge.name 2>/dev/null || echo br-lan)"
fi

wan_if="$(ans_get wan.interface 2>/dev/null || true)"
wan_mode="$(ans_get wan.mode 2>/dev/null || true)"
if [[ "$wan_mode" == "pppoe" ]]; then
  wan_if="ppp0"
fi

clear_qdisc() {
  local iface="$1"
  [[ -n "$iface" ]] || return 0
  tc qdisc del dev "$iface" root 2>/dev/null || true
  tc qdisc del dev "$iface" handle ffff: ingress 2>/dev/null || true
}

if [[ "$cake_lan" != "true" && "$cake_tun" != "true" && "$cake_wan" != "true" ]]; then
  info "qos: skip — cleanup SQM"
  systemctl disable --now ubrouter-sqm.service 2>/dev/null || true
  clear_qdisc "${lan_if:-}"
  clear_qdisc "${wan_if:-}"
  if [[ -f /var/lib/ubrouter/qos-ifaces.list ]]; then
    while IFS= read -r t; do
      [[ -n "$t" ]] && clear_qdisc "$t"
    done </var/lib/ubrouter/qos-ifaces.list
    rm -f /var/lib/ubrouter/qos-ifaces.list
  fi
  rm -f /var/lib/ubrouter/qos-tunnels.list 2>/dev/null || true
  exit 0
fi

bw="$(ans_get qos.bandwidth)"
wan_bw="$(ans_get qos.wan_bandwidth 2>/dev/null || true)"
[[ -z "$wan_bw" || "$wan_bw" == "null" ]] && wan_bw="$bw"
if [[ -n "$bw" && "$bw" != "null" ]]; then
  [[ "$bw" =~ ^[0-9]+[kKmMgGtT]?bit$ ]] || die "qos: invalid bandwidth: $bw (e.g. 100mbit)"
fi
if [[ -n "$wan_bw" && "$wan_bw" != "null" ]]; then
  [[ "$wan_bw" =~ ^[0-9]+[kKmMgGtT]?bit$ ]] || die "qos: invalid wan_bandwidth: $wan_bw"
fi

tunnel_ifaces=""
if [[ "$cake_tun" == "true" ]]; then
  tunnel_ifaces="$(
    python3 - "$UBROUTER_ANSWERS" <<'PY'
import sys
from pathlib import Path
import yaml
ans = yaml.safe_load(Path(sys.argv[1]).read_text(encoding="utf-8")) or {}
vpn = ans.get("vpn") or {}
tun_types = {"wireguard", "openvpn", "gre", "ipip", "eoip", "l2tp"}
seen = []
for section in ("servers", "clients"):
    for item in vpn.get(section) or []:
        if not isinstance(item, dict):
            continue
        t = (item.get("type") or "").lower()
        if t not in tun_types:
            continue
        name = item.get("name")
        if name and isinstance(name, str) and name not in seen:
            seen.append(name)
print(" ".join(seen))
PY
  )"
fi

# entries: iface|bandwidth  (bandwidth may be empty)
entries=()
if [[ "$cake_lan" == "true" ]]; then
  [[ "$lan_if" =~ ^[A-Za-z][A-Za-z0-9._-]{0,14}$ ]] || die "qos: invalid lan interface: $lan_if"
  entries+=("${lan_if}|${bw:-}")
fi
if [[ "$cake_wan" == "true" ]]; then
  [[ -n "$wan_if" && "$wan_if" =~ ^[A-Za-z][A-Za-z0-9._-]{0,14}$ ]] || die "qos: invalid wan interface: ${wan_if:-empty}"
  entries+=("${wan_if}|${wan_bw:-}")
fi
for t in $tunnel_ifaces; do
  [[ "$t" =~ ^[A-Za-z][A-Za-z0-9._-]{0,14}$ ]] || die "qos: invalid tunnel interface: $t"
  entries+=("${t}|${bw:-}")
done

if [[ ${#entries[@]} -eq 0 ]]; then
  info "qos: nothing to shape — cleanup"
  systemctl disable --now ubrouter-sqm.service 2>/dev/null || true
  exit 0
fi

modprobe sch_cake 2>/dev/null || true
modprobe sch_fq_codel 2>/dev/null || true

ensure_dir /usr/local/lib/ubrouter
ensure_dir /var/lib/ubrouter

: >/var/lib/ubrouter/qos-ifaces.list
assign_lines=""
for e in "${entries[@]}"; do
  iface="${e%%|*}"
  e_bw="${e#*|}"
  echo "$iface" >>/var/lib/ubrouter/qos-ifaces.list
  assign_lines+="ENTRIES+=( $(printf '%q' "$iface") $(printf '%q' "$e_bw") )"$'\n'
done

cat >/usr/local/lib/ubrouter/sqm-lan.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
ENTRIES=()
${assign_lines}
apply_one() {
  local IFACE="\$1" BW="\$2"
  ip link show "\$IFACE" >/dev/null 2>&1 || return 0
  tc qdisc del dev "\$IFACE" root 2>/dev/null || true
  if [[ -n "\$BW" && "\$BW" != "null" && "\$BW" != "" ]]; then
    if modprobe sch_cake 2>/dev/null && tc qdisc replace dev "\$IFACE" root cake bandwidth "\$BW" ethernet; then
      return 0
    fi
  fi
  if modprobe sch_cake 2>/dev/null && tc qdisc replace dev "\$IFACE" root cake ethernet; then
    return 0
  fi
  tc qdisc replace dev "\$IFACE" root fq_codel || true
}
i=0
while [[ \$i -lt \${#ENTRIES[@]} ]]; do
  apply_one "\${ENTRIES[\$i]}" "\${ENTRIES[\$((i+1))]}"
  i=\$((i+2))
done
EOF
chmod 0755 /usr/local/lib/ubrouter/sqm-lan.sh

cat >/etc/systemd/system/ubrouter-sqm.service <<'EOF'
[Unit]
Description=UBrouter SQM (cake/fq_codel) on LAN/WAN/tunnels
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/lib/ubrouter/sqm-lan.sh

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable ubrouter-sqm.service
/usr/local/lib/ubrouter/sqm-lan.sh || warn "sqm apply soft-fail"
systemctl start ubrouter-sqm.service 2>/dev/null || true
info "qos: SQM entries=${#entries[@]} wan=$cake_wan lan=$cake_lan tun=$cake_tun"
