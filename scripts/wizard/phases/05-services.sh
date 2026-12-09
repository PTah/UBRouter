#!/usr/bin/env bash
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
TMP="${UBROUTER_WIZARD_TMP:?}"

nat=false; fw=false; dns=false; ntp=false
confirm "NAT masquerade?" Y && nat=true
confirm "Firewall baseline (nftables)?" Y && fw=true
confirm "DNS/DHCP через dnsmasq?" Y && dns=true
confirm "NTP через chrony?" Y && ntp=true
up1="$(ask "Upstream DNS #1" "9.9.9.9")"
up2="$(ask "Upstream DNS #2" "1.1.1.1")"

blocklists=false
rebind=true
block_files_yaml='[]'
if [[ "$dns" == "true" ]]; then
  confirm "DNS rebind protection (stop-dns-rebind)?" Y && rebind=true || rebind=false
  if confirm "DNS blocklists (dnsmasq conf в /etc/ubrouter/dns-blocklists)?" N; then
    blocklists=true
    bf="$(ask "Доп. conf-file пути через пробел (опц.)" "")"
    if [[ -n "$bf" ]]; then
      block_files_yaml="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' $bf)"
    fi
  fi
fi

cat >"$TMP/services.yaml" <<EOF
svc_nat: $nat
svc_firewall: $fw
svc_dnsmasq: $dns
svc_chrony: $ntp
dns_upstream: ["$up1", "$up2"]
dns_blocklists: $blocklists
dns_block_files: $block_files_yaml
dns_rebind: $rebind
EOF
info "services nat=$nat fw=$fw dns=$dns ntp=$ntp blocklists=$blocklists"
