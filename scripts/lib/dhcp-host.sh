#!/usr/bin/env bash
# Manage lan.dhcp.hosts in answers.yaml and refresh dnsmasq (dns-dhcp only apply).
# Usage:
#   dhcp-host.sh add --mac MAC [--ip IP] [--hostname NAME] [--tag TAG] [--apply]
#   dhcp-host.sh rm  --mac MAC [--apply]
#   dhcp-host.sh list
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"

ANSWERS="${UBROUTER_ANSWERS:-/etc/ubrouter/answers.yaml}"
[[ -f "$ANSWERS" ]] || die "answers not found: $ANSWERS"

cmd="${1:-}"
shift || true

MAC=""
IP=""
HN=""
TAG=""
DO_APPLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mac) MAC="${2:-}"; shift 2 ;;
    --ip) IP="${2:-}"; shift 2 ;;
    --hostname|--name) HN="${2:-}"; shift 2 ;;
    --tag) TAG="${2:-}"; shift 2 ;;
    --apply) DO_APPLY=1; shift ;;
    --answers) ANSWERS="${2:-}"; shift 2 ;;
    *) die "unknown arg: $1" ;;
  esac
done

case "$cmd" in
  list)
    python3 - "$ANSWERS" <<'PY'
import sys
from pathlib import Path
import yaml
ans = yaml.safe_load(Path(sys.argv[1]).read_text(encoding="utf-8")) or {}
hosts = ((ans.get("lan") or {}).get("dhcp") or {}).get("hosts") or []
if not hosts:
    print("(empty)")
    raise SystemExit(0)
for h in hosts:
    print("{mac}\t{ip}\t{hostname}\t{tag}".format(
        mac=h.get("mac") or "",
        ip=h.get("ip") or "",
        hostname=h.get("hostname") or "",
        tag=h.get("tag") or "",
    ))
PY
    ;;
  add)
    [[ -n "$MAC" ]] || die "dhcp-host add: --mac required"
    need_root
    python3 - "$ANSWERS" "$MAC" "$IP" "$HN" "$TAG" <<'PY'
import sys, re
from pathlib import Path
import yaml
path, mac, ip, hn, tag = sys.argv[1:6]
mac = mac.strip().lower()
if not re.match(r"^([0-9a-f]{2}:){5}[0-9a-f]{2}$", mac):
    raise SystemExit(f"invalid MAC: {mac}")
p = Path(path)
ans = yaml.safe_load(p.read_text(encoding="utf-8")) or {}
lan = ans.setdefault("lan", {})
dhcp = lan.setdefault("dhcp", {})
hosts = dhcp.setdefault("hosts", [])
entry = {"mac": mac}
if ip:
    entry["ip"] = ip
if hn:
    entry["hostname"] = hn
if tag:
    entry["tag"] = tag
# replace same mac
hosts = [h for h in hosts if str(h.get("mac") or "").lower() != mac]
hosts.append(entry)
dhcp["hosts"] = hosts
p.write_text(yaml.safe_dump(ans, default_flow_style=False, allow_unicode=True, sort_keys=False), encoding="utf-8")
print(f"dhcp-host: upsert {mac}")
PY
    if [[ "$DO_APPLY" -eq 1 ]]; then
      export UBROUTER_ANSWERS="$ANSWERS"
      export UBROUTER_ONLY_MODULES=dns-dhcp
      bash "$ROOT/scripts/lib/apply.sh" apply
    else
      info "добавлено в $ANSWERS — примените: sudo ubrouter dhcp-host add ... --apply  или  sudo ubrouter apply"
    fi
    ;;
  rm|remove|del)
    [[ -n "$MAC" ]] || die "dhcp-host rm: --mac required"
    need_root
    python3 - "$ANSWERS" "$MAC" <<'PY'
import sys
from pathlib import Path
import yaml
path, mac = sys.argv[1:3]
mac = mac.strip().lower()
p = Path(path)
ans = yaml.safe_load(p.read_text(encoding="utf-8")) or {}
lan = ans.setdefault("lan", {})
dhcp = lan.setdefault("dhcp", {})
hosts = dhcp.get("hosts") or []
new = [h for h in hosts if str(h.get("mac") or "").lower() != mac]
if len(new) == len(hosts):
    print(f"dhcp-host: MAC {mac} not found", file=sys.stderr)
    raise SystemExit(1)
dhcp["hosts"] = new
p.write_text(yaml.safe_dump(ans, default_flow_style=False, allow_unicode=True, sort_keys=False), encoding="utf-8")
print(f"dhcp-host: removed {mac}")
PY
    if [[ "$DO_APPLY" -eq 1 ]]; then
      export UBROUTER_ANSWERS="$ANSWERS"
      export UBROUTER_ONLY_MODULES=dns-dhcp
      bash "$ROOT/scripts/lib/apply.sh" apply
    fi
    ;;
  *)
    cat <<EOF
Usage:
  sudo ubrouter dhcp-host list
  sudo ubrouter dhcp-host add --mac aa:bb:cc:dd:ee:ff [--ip 10.0.0.1] [--hostname phone] [--tag Children] [--apply]
  sudo ubrouter dhcp-host rm  --mac aa:bb:cc:dd:ee:ff [--apply]
EOF
    exit 1
    ;;
esac
