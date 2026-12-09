#!/usr/bin/env bash
# Validate answers.yaml against schema + shell-injection safety patterns.
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"

ANSWERS="${UBROUTER_ANSWERS:?}"
SCHEMA="${UBROUTER_SCHEMA:-$ROOT/configs/answers.schema.json}"

[[ -f "$ANSWERS" ]] || die "answers not found: $ANSWERS"
[[ -f "$SCHEMA" ]] || { warn "schema missing: $SCHEMA — skip validate"; exit 0; }

python3 - "$ANSWERS" "$SCHEMA" "$ROOT" <<'PY'
import json, re, sys
from pathlib import Path

ans_path, schema_path, root = sys.argv[1:4]
try:
    import yaml
except ImportError:
    print("WARN: python3-yaml missing — skip schema validate", file=sys.stderr)
    raise SystemExit(0)

data = yaml.safe_load(Path(ans_path).read_text(encoding="utf-8")) or {}

# YAML 1.1: bare off/on/yes/no → bool; normalize known footguns before schema
wan = data.get("wan")
if isinstance(wan, dict) and isinstance(wan.get("ipv6"), bool):
    wan["ipv6"] = "off" if wan["ipv6"] is False else "dhcpv6"

# --- schema ---
try:
    import jsonschema
except ImportError:
    for k in ("version", "interfaces", "wan", "lan", "services"):
        if k not in data:
            print(f"ERROR: answers missing required key: {k}", file=sys.stderr)
            raise SystemExit(1)
    print("--> validate: basic keys OK (jsonschema not installed)")
else:
    schema = json.loads(Path(schema_path).read_text(encoding="utf-8"))
    try:
        from jsonschema import Draft202012Validator
        Draft202012Validator(schema).validate(data)
    except Exception:
        jsonschema.validate(instance=data, schema=schema)
    print("--> validate: schema OK")

# --- shell-injection / unsafe token pass ---
sys.path.insert(0, str(Path(root) / "scripts" / "lib"))
from shell_safe import IFACE_RE, IPV4_RE, CIDR_RE, BW_RE, HOST_RE, require_route, require_proto, require_cidr, require_cidr_list, require_endpoint, require_host, require_wg_key, require_ipv4, require_iface  # noqa: E402

errors = []

def bad(msg):
    errors.append(msg)

def iface_ok(v, label):
    s = str(v or "").strip()
    if not IFACE_RE.match(s):
        bad(f"{label}: invalid iface {v!r}")

def host_ok(v, label):
    s = str(v or "").strip()
    if s in ("", "auto", "null"):
        return
    if IPV4_RE.match(s):
        parts = [int(x) for x in s.split(".")]
        if any(p > 255 for p in parts):
            bad(f"{label}: invalid ip {v!r}")
        return
    if not HOST_RE.match(s) or ".." in s:
        bad(f"{label}: invalid host {v!r}")

def cidr_ok(v, label):
    s = str(v or "").strip()
    if not CIDR_RE.match(s):
        bad(f"{label}: invalid cidr {v!r}")
        return
    ip, pfx = s.split("/", 1)
    parts = [int(x) for x in ip.split(".")]
    if any(p > 255 for p in parts) or not 0 <= int(pfx) <= 32:
        bad(f"{label}: invalid cidr {v!r}")

host = data.get("host") or {}
hn = host.get("hostname")
if hn is not None and str(hn).strip():
    if not re.match(r"^[A-Za-z0-9]([A-Za-z0-9.-]{0,61}[A-Za-z0-9])?$", str(hn)):
        bad(f"host.hostname: invalid {hn!r}")

iface = data.get("interfaces") or {}
for e in iface.get("map") or []:
    if isinstance(e, dict) and e.get("name"):
        iface_ok(e["name"], "interfaces.map.name")
br = iface.get("bridge") or {}
if br.get("name"):
    iface_ok(br["name"], "interfaces.bridge.name")
for m in br.get("members") or []:
    iface_ok(m, "interfaces.bridge.members")

wan = data.get("wan") or {}
if wan.get("interface"):
    iface_ok(wan["interface"], "wan.interface")
lan = data.get("lan") or {}
if lan.get("interface"):
    iface_ok(lan["interface"], "lan.interface")
if lan.get("cidr"):
    cidr_ok(lan["cidr"], "lan.cidr")
dhcp = lan.get("dhcp") or {}
for k in ("pool_start", "pool_end"):
    if dhcp.get(k):
        host_ok(dhcp[k], f"lan.dhcp.{k}")

qos = data.get("qos") or {}
bw = qos.get("bandwidth")
if bw not in (None, "", "null"):
    if not BW_RE.match(str(bw).strip()):
        bad(f"qos.bandwidth: invalid {bw!r}")

fw = data.get("firewall") or {}
for ip in fw.get("allowlist_ssh") or []:
    host_ok(ip, "firewall.allowlist_ssh")
for pf in fw.get("port_forwards") or []:
    if not isinstance(pf, dict):
        continue
    if pf.get("lan_ip"):
        host_ok(pf["lan_ip"], "firewall.port_forwards.lan_ip")
    proto = pf.get("proto")
    if proto is not None and str(proto).strip() != "":
        try:
            require_proto(proto, "firewall.port_forwards.proto")
        except SystemExit as e:
            bad(str(e).replace("ERROR: ", ""))
    for pk in ("wan_port", "lan_port"):
        if pf.get(pk) is None:
            continue
        try:
            n = int(pf[pk])
            if not 1 <= n <= 65535:
                bad(f"firewall.port_forwards.{pk}: out of range")
        except (TypeError, ValueError):
            bad(f"firewall.port_forwards.{pk}: not an int")

ig = data.get("igmpproxy") or {}
for k in ("upstream", "downstream"):
    if ig.get(k):
        iface_ok(ig[k], f"igmpproxy.{k}")

by = data.get("bypass") or {}
if by.get("target"):
    iface_ok(by["target"], "bypass.target")

for kind in ("clients", "servers"):
    for i, c in enumerate((data.get("vpn") or {}).get(kind) or []):
        if not isinstance(c, dict):
            continue
        t = (c.get("type") or "").strip()
        label = f"vpn.{kind}[{i}]"
        if c.get("name"):
            iface_ok(c["name"], f"{label}.name")
        if t in ("gre", "ipip", "eoip", "l2tp", "ikev2"):
            if c.get("remote"):
                host_ok(c["remote"], f"{label}.remote")
            if c.get("server"):
                host_ok(c["server"], f"{label}.server")
            loc = c.get("local")
            if loc not in (None, "", "auto", "null"):
                host_ok(loc, f"{label}.local")
            if c.get("address"):
                cidr_ok(c["address"], f"{label}.address")
            for r in c.get("routes") or []:
                try:
                    require_route(r)
                except SystemExit as e:
                    bad(f"{label}.routes: {str(e).replace('ERROR: ', '')}")
        if t in ("wireguard", "openvpn") and c.get("listen") is not None:
            try:
                n = int(c["listen"])
                if not 1 <= n <= 65535:
                    bad(f"{label}.listen: out of range")
            except (TypeError, ValueError):
                bad(f"{label}.listen: not an int")
        if t == "wireguard":
            if c.get("address"):
                cidr_ok(c["address"], f"{label}.address")
            for j, p in enumerate(c.get("peers") or []):
                if not isinstance(p, dict):
                    continue
                pl = f"{label}.peers[{j}]"
                try:
                    if p.get("public_key"):
                        require_wg_key(p["public_key"], f"{pl}.public_key")
                    if p.get("preshared_key"):
                        require_wg_key(p["preshared_key"], f"{pl}.preshared_key")
                    if p.get("allowed_ips"):
                        require_cidr_list(p["allowed_ips"], f"{pl}.allowed_ips")
                    if p.get("endpoint"):
                        require_endpoint(p["endpoint"], f"{pl}.endpoint")
                except SystemExit as e:
                    bad(str(e).replace("ERROR: ", ""))
        if t == "openvpn":
            if c.get("proto"):
                try:
                    require_proto(c["proto"], f"{label}.proto")
                except SystemExit as e:
                    bad(str(e).replace("ERROR: ", ""))
            if c.get("network"):
                cidr_ok(c["network"], f"{label}.network")
            dns = c.get("dns")
            if isinstance(dns, list) and dns:
                host_ok(dns[0], f"{label}.dns")
            elif dns:
                host_ok(dns, f"{label}.dns")
            ph = c.get("public_host") or c.get("id")
            if ph and ph != "auto":
                host_ok(ph, f"{label}.public_host")

# OSPF
ospf = ((data.get("routing") or {}).get("ospf")) or {}
if ospf.get("enabled") in (True, "true", "1", "yes"):
    if ospf.get("router_id"):
        try:
            require_ipv4(ospf["router_id"], "ospf.router_id")
        except SystemExit as e:
            bad(str(e).replace("ERROR: ", ""))
    for p in ospf.get("passive_interfaces") or []:
        iface_ok(p, "ospf.passive")
    for n in ospf.get("networks") or []:
        if isinstance(n, dict):
            prefix = n.get("prefix") or n.get("network")
            area = n.get("area") or "0.0.0.0"
        else:
            prefix, area = str(n), "0.0.0.0"
        if prefix:
            cidr_ok(prefix, "ospf.network")
        a = str(area).strip()
        if not a.isdigit():
            try:
                require_ipv4(a, "ospf.area")
            except SystemExit as e:
                bad(str(e).replace("ERROR: ", ""))

if errors:
    for e in errors:
        print(f"ERROR: answers unsafe: {e}", file=sys.stderr)
    raise SystemExit(1)
print("--> validate: shell-safe tokens OK")
PY
