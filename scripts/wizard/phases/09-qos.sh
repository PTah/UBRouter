#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
TMP="${UBROUTER_WIZARD_TMP:?}"

cake_lan=false; cake_tun=false; cake_wan=false
bw="null"
wan_bw="null"
confirm "Cake SQM на LAN?" N && cake_lan=true
confirm "Cake SQM на WAN uplink (анти-bufferbloat, PPPoE/DHCP)?" N && cake_wan=true
confirm "Cake SQM на туннелях?" N && cake_tun=true
if [[ "$cake_lan" == "true" || "$cake_tun" == "true" ]]; then
  b="$(ask "bandwidth LAN/туннели (напр. 100mbit, пусто=без лимита)" "")"
  [[ -n "$b" ]] && bw="\"$b\""
fi
if [[ "$cake_wan" == "true" ]]; then
  wb="$(ask "WAN uplink bandwidth (напр. 50mbit — скорость Upload)" "")"
  [[ -n "$wb" ]] && wan_bw="\"$wb\""
fi
cat >"$TMP/qos.yaml" <<EOF
cake_lan: $cake_lan
cake_wan: $cake_wan
cake_tunnels: $cake_tun
bandwidth: $bw
wan_bandwidth: $wan_bw
EOF
