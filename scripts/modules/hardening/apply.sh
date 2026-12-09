#!/usr/bin/env bash
# Module: hardening — unattended-upgrades + fail2ban (multi-jail)
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require
need_root

if ans_true services.unattended_upgrades; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y -qq unattended-upgrades >/dev/null || true
  systemctl enable --now unattended-upgrades 2>/dev/null || true
  info "hardening: unattended-upgrades"
else
  systemctl disable --now unattended-upgrades 2>/dev/null || true
fi

# Managed jail drop-ins (remove orphans on re-apply)
MANAGED_PREFIX="ubrouter-"
ensure_dir /etc/fail2ban/jail.d

write_jail() {
  local name="$1"
  local body="$2"
  local path="/etc/fail2ban/jail.d/${MANAGED_PREFIX}${name}.local"
  printf '%s\n' "$body" >"$path"
  chmod 0644 "$path"
  echo "$name"
}

if ans_true services.fail2ban; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get install -y -qq fail2ban >/dev/null || die "hardening: fail2ban install failed"

  jails_json="$(ans_get_json hardening.fail2ban.jails 2>/dev/null || echo '[]')"
  maxretry="$(ans_get hardening.fail2ban.maxretry 2>/dev/null || echo 5)"
  bantime="$(ans_get hardening.fail2ban.bantime 2>/dev/null || echo 1h)"
  findtime="$(ans_get hardening.fail2ban.findtime 2>/dev/null || echo 10m)"
  [[ "$maxretry" =~ ^[0-9]+$ ]] || maxretry=5

  desired="$(
    python3 - "$jails_json" <<'PY'
import json, sys
raw = sys.argv[1] or "[]"
jails = json.loads(raw) if raw not in ("", "null") else []
# legacy: empty jails + fail2ban on → sshd only
if not jails:
    jails = ["sshd"]
# normalize
out = []
for j in jails:
    if isinstance(j, dict):
        j = j.get("name") or j.get("jail") or ""
    j = str(j).strip().lower()
    if j and j not in out:
        out.append(j)
print(" ".join(out))
PY
  )"

  kept=()
  for j in $desired; do
    case "$j" in
      sshd|ssh)
        write_jail sshd "[sshd]
enabled = true
port = ssh
filter = sshd
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(sshd)
        ;;
      openvpn|openvpn-server)
        write_jail openvpn "[openvpn]
enabled = true
port = 1194
protocol = udp
filter = openvpn
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(openvpn)
        ;;
      nginx|nginx-http-auth)
        write_jail nginx "[nginx-http-auth]
enabled = true
port = http,https
filter = nginx-http-auth
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(nginx)
        ;;
      apache|apache-auth|httpd)
        write_jail apache "[apache-auth]
enabled = true
port = http,https
filter = apache-auth
logpath = /var/log/apache*/*error.log
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(apache)
        ;;
      vsftpd|ftp)
        write_jail vsftpd "[vsftpd]
enabled = true
port = ftp,ftp-data,ftps,ftps-data
filter = vsftpd
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(vsftpd)
        ;;
      postfix|postfix-sasl)
        write_jail postfix "[postfix-sasl]
enabled = true
port = smtp,465,submission
filter = postfix-sasl
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(postfix)
        ;;
      dovecot)
        write_jail dovecot "[dovecot]
enabled = true
port = pop3,pop3s,imap,imaps,submission,465,sieve
filter = dovecot
backend = systemd
maxretry = ${maxretry}
bantime = ${bantime}
findtime = ${findtime}" >/dev/null
        kept+=(dovecot)
        ;;
      recidive)
        write_jail recidive "[recidive]
enabled = true
filter = recidive
logpath = /var/log/fail2ban.log
banaction = %(banaction_allports)s
bantime = 1w
findtime = 1d
maxretry = 3" >/dev/null
        kept+=(recidive)
        ;;
      softether|charon|strongswan|ikev2)
        warn "hardening: jail '$j' — нет стандартного fail2ban filter; skip"
        ;;
      *)
        warn "hardening: unknown jail '$j' — skip"
        ;;
    esac
  done

  # Remove managed jails not in desired
  shopt -s nullglob
  for f in /etc/fail2ban/jail.d/${MANAGED_PREFIX}*.local; do
    base="$(basename "$f" .local)"
    name="${base#${MANAGED_PREFIX}}"
    keep=0
    for k in "${kept[@]:-}"; do
      [[ "$k" == "$name" ]] && keep=1 && break
    done
    if [[ "$keep" -eq 0 ]]; then
      # also drop legacy single-file jail
      rm -f "$f"
      info "hardening: removed jail $name"
    fi
  done
  shopt -u nullglob
  rm -f /etc/fail2ban/jail.d/ubrouter-ssh.local 2>/dev/null || true

  systemctl enable --now fail2ban
  systemctl restart fail2ban || warn "fail2ban restart failed"
  info "hardening: fail2ban jails=[${kept[*]}]"
else
  shopt -s nullglob
  rm -f /etc/fail2ban/jail.d/${MANAGED_PREFIX}*.local /etc/fail2ban/jail.d/ubrouter-ssh.local
  shopt -u nullglob
  if [[ ! -d /etc/fail2ban/jail.d ]] || [[ -z "$(ls -A /etc/fail2ban/jail.d 2>/dev/null)" ]]; then
    systemctl disable --now fail2ban 2>/dev/null || true
  else
    systemctl reload fail2ban 2>/dev/null || systemctl restart fail2ban 2>/dev/null || true
  fi
  info "hardening: fail2ban off (ubrouter jails removed)"
fi

info "hardening: done"
