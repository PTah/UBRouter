# Helpers to safely embed answers.yaml values into generated root shell scripts.
from __future__ import annotations

import re
import shlex

IFACE_RE = re.compile(r"^[A-Za-z][A-Za-z0-9._-]{0,14}$")
IPV4_RE = re.compile(r"^(?:\d{1,3}\.){3}\d{1,3}$")
CIDR_RE = re.compile(r"^(?:\d{1,3}\.){3}\d{1,3}/\d{1,2}$")
HOST_RE = re.compile(r"^[A-Za-z0-9._:-]{1,253}$")  # IPv4 or simple hostname/FQDN
BW_RE = re.compile(r"^[0-9]+[kKmMgGtT]?bit$")
PROTO_RE = re.compile(r"^(tcp|udp)$")
WG_KEY_RE = re.compile(r"^[A-Za-z0-9+/]{42,44}=$")
WG_ENDPOINT_RE = re.compile(
    r"^(?:(?:\d{1,3}\.){3}\d{1,3}|[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?):"
    r"(?:6553[0-5]|655[0-2]\d|65[0-4]\d{2}|6[0-4]\d{3}|[1-5]?\d{1,4})$"
)
CONF_SAFE_RE = re.compile(r"^[A-Za-z0-9._:/,\-\s]+$")  # no newlines / config metachar


def q(value: object) -> str:
    """Shell-quote for embedding into a bash script body."""
    return shlex.quote(str(value))


def require_iface(name: object, label: str = "interface") -> str:
    s = str(name or "").strip()
    if not IFACE_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {name!r} (expected iface name)")
    return s


def require_ipv4(addr: object, label: str = "ip") -> str:
    s = str(addr or "").strip()
    if not IPV4_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {addr!r}")
    parts = [int(x) for x in s.split(".")]
    if any(p > 255 for p in parts):
        raise SystemExit(f"ERROR: invalid {label}: {addr!r}")
    return s


def require_host(host: object, label: str = "host") -> str:
    s = str(host or "").strip()
    if IPV4_RE.match(s):
        return require_ipv4(s, label)
    if not HOST_RE.match(s) or ".." in s:
        raise SystemExit(f"ERROR: invalid {label}: {host!r}")
    return s


def require_cidr(cidr: object, label: str = "cidr") -> str:
    s = str(cidr or "").strip()
    if not CIDR_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {cidr!r}")
    ip, pfx = s.split("/", 1)
    require_ipv4(ip, label)
    if not 0 <= int(pfx) <= 32:
        raise SystemExit(f"ERROR: invalid {label} prefix: {cidr!r}")
    return s


def require_route(route: object) -> str:
    s = str(route or "").strip()
    if not s or any(c in s for c in ";`$|&\n\r<>()"):
        raise SystemExit(f"ERROR: invalid route: {route!r}")
    # allow: CIDR | default | "CIDR via IP" | "via IP"
    parts = s.split()
    if parts[0] == "via":
        if len(parts) != 2:
            raise SystemExit(f"ERROR: invalid route: {route!r}")
        require_ipv4(parts[1], "route via")
        return f"via {parts[1]}"
    if parts[0] == "default":
        if len(parts) == 1:
            return s
        if len(parts) == 3 and parts[1] == "via":
            require_ipv4(parts[2], "route via")
            return s
        raise SystemExit(f"ERROR: invalid route: {route!r}")
    if "/" in parts[0]:
        require_cidr(parts[0], "route")
    else:
        require_ipv4(parts[0], "route")
    if len(parts) == 1:
        return s
    if len(parts) == 3 and parts[1] == "via":
        require_ipv4(parts[2], "route via")
        return s
    raise SystemExit(f"ERROR: invalid route: {route!r}")


def require_mtu(mtu: object) -> int:
    try:
        n = int(mtu)
    except (TypeError, ValueError) as e:
        raise SystemExit(f"ERROR: invalid mtu: {mtu!r}") from e
    if not 576 <= n <= 9000:
        raise SystemExit(f"ERROR: mtu out of range: {n}")
    return n


def require_uint(val: object, label: str, lo: int = 0, hi: int = 2**32 - 1) -> int:
    try:
        n = int(val)
    except (TypeError, ValueError) as e:
        raise SystemExit(f"ERROR: invalid {label}: {val!r}") from e
    if not lo <= n <= hi:
        raise SystemExit(f"ERROR: {label} out of range: {n}")
    return n


def require_mac(mac: object) -> str:
    s = str(mac or "").strip().lower()
    if not re.match(r"^([0-9a-f]{2}:){5}[0-9a-f]{2}$", s):
        raise SystemExit(f"ERROR: invalid mac: {mac!r}")
    return s


def require_bandwidth(bw: object) -> str:
    s = str(bw or "").strip()
    if not s or s == "null":
        return ""
    if not BW_RE.match(s):
        raise SystemExit(f"ERROR: invalid bandwidth: {bw!r} (e.g. 100mbit)")
    return s


def require_proto(proto: object, label: str = "proto") -> str:
    s = str(proto or "tcp").strip().lower()
    if not PROTO_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {proto!r} (tcp|udp)")
    return s


def require_wg_key(key: object, label: str = "wg.key") -> str:
    s = str(key or "").strip()
    if not WG_KEY_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}")
    return s


def require_endpoint(ep: object, label: str = "endpoint") -> str:
    s = str(ep or "").strip()
    if not WG_ENDPOINT_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {ep!r} (host:port)")
    host, _, port = s.rpartition(":")
    require_host(host, label)
    require_uint(port, f"{label}.port", 1, 65535)
    return s


def require_cidr_list(val: object, label: str = "allowed_ips") -> str:
    """Comma-separated CIDR/IP list (WireGuard AllowedIPs)."""
    s = str(val or "").strip()
    if not s:
        raise SystemExit(f"ERROR: empty {label}")
    parts = [p.strip() for p in s.split(",") if p.strip()]
    if not parts:
        raise SystemExit(f"ERROR: empty {label}")
    out = []
    for p in parts:
        if "/" in p:
            out.append(require_cidr(p, label))
        else:
            out.append(require_ipv4(p, label))
    return ", ".join(out)


def require_conf_token(val: object, label: str = "value") -> str:
    """Single-line config token without injection metacharacters."""
    s = str(val or "").strip()
    if not s or "\n" in s or "\r" in s or not CONF_SAFE_RE.match(s):
        raise SystemExit(f"ERROR: invalid {label}: {val!r}")
    return s
