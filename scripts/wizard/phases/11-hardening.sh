#!/usr/bin/env bash
# Фаза 11 — Hardening (fail2ban, UU) + Netwatch / Telegram / digest / backup
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
TMP="${UBROUTER_WIZARD_TMP:?}"

uu=false
confirm "unattended-upgrades (security)?" Y && uu=true

# --- fail2ban: детект runtime + сервисы, выбранные ранее в wizard (06 SSH, 07 VPN) ---
f2b=false
jails_yaml='[]'
maxretry=5
bantime="1h"
findtime="10m"

svc_is_up() {
  local u
  for u in "$@"; do
    systemctl is-active --quiet "$u" 2>/dev/null && return 0
    systemctl is-enabled --quiet "$u" 2>/dev/null && return 0
  done
  return 1
}

detected=()
# SSH — почти всегда на роутере
if systemctl list-unit-files ssh.service sshd.service 2>/dev/null | grep -qE 'ssh|sshd' \
  || command -v sshd >/dev/null 2>&1; then
  detected+=("sshd:SSH (sshd)")
fi
# Runtime
if systemctl list-units --type=service --state=running --no-legend 2>/dev/null | grep -qiE 'openvpn'; then
  detected+=("openvpn:OpenVPN")
fi
if svc_is_up nginx; then detected+=("nginx:nginx HTTP auth"); fi
if svc_is_up apache2 httpd; then detected+=("apache:Apache auth"); fi
if svc_is_up vsftpd; then detected+=("vsftpd:vsftpd FTP"); fi
if svc_is_up postfix; then detected+=("postfix:Postfix SASL"); fi
if svc_is_up dovecot; then detected+=("dovecot:Dovecot"); fi

# Wizard session: VPN servers already chosen in phase 07
if [[ -f "$TMP/vpn.yaml" ]]; then
  vpn_srv_line="$(grep -E '^vpn_servers:' "$TMP/vpn.yaml" 2>/dev/null || true)"
  if echo "$vpn_srv_line" | grep -qi 'openvpn'; then
    detected+=("openvpn:OpenVPN (из wizard VPN)")
  fi
  # IKEv2/WG: стандартного jail нет — только info
  if echo "$vpn_srv_line" | grep -qi 'ikev2\|wireguard'; then
    info "VPN IKEv2/WireGuard в answers: отдельного fail2ban-jail нет (логи иные)."
  fi
fi

detected_uniq="$(
  printf '%s\n' "${detected[@]:-}" | awk -F: '!seen[$1]++ {print}'
)"

if confirm "fail2ban (баны после брутфорса)?" N; then
  f2b=true
  chosen=()
  echo
  info "Кандидаты для jail (runtime + то, что выбрано в wizard):"
  if [[ -z "${detected_uniq//[$'\n']/}" ]]; then
    warn "Кандидатов не видно — предложим sshd."
    detected_uniq="sshd:SSH (sshd)"
  fi
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    jid="${line%%:*}"
    jlab="${line#*:}"
    def=N
    [[ "$jid" == "sshd" ]] && def=Y
    if confirm "  jail «$jid» ($jlab)?" "$def"; then
      chosen+=("$jid")
    fi
  done <<<"$detected_uniq"
  if confirm "Дополнительно recidive (повторные баны → длинный бан)?" N; then
    chosen+=("recidive")
  fi
  if [[ ${#chosen[@]} -eq 0 ]]; then
    chosen=(sshd)
    warn "Ничего не выбрано — включим sshd."
  fi
  jails_yaml="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "${chosen[@]}")"
  maxretry="$(ask "fail2ban maxretry" "5")"
  bantime="$(ask "fail2ban bantime" "1h")"
  findtime="$(ask "fail2ban findtime" "10m")"
fi

nw=false
tg=false
hosts_yaml="[]"
interval=10
host_label="ubrouter"

if confirm "Netwatch (пинг узлов + оповещения)?" N; then
  nw=true
  host_label="$(ask "Метка роутера в сообщениях" "ubrouter")"
  interval="$(ask "Интервал проверки, сек" "10")"
  hosts_tmp="$TMP/netwatch_hosts.json"
  echo "[]" >"$hosts_tmp"
  info "Укажите узлы для мониторинга (IP или hostname)."
  while confirm "Добавить узел?" Y; do
    h="$(ask "host/IP" "1.1.1.1")"
    lab="$(ask "label" "$h")"
    md="$(ask "сообщение DOWN" "$lab is down")"
    mu="$(ask "сообщение UP" "$lab is up")"
    python3 - "$hosts_tmp" "$h" "$lab" "$md" "$mu" <<'PY'
import json, sys
from pathlib import Path
path, host, label, md, mu = sys.argv[1:6]
data = json.loads(Path(path).read_text(encoding="utf-8") or "[]")
data.append({"enabled": True, "host": host, "label": label, "msg_down": md, "msg_up": mu})
Path(path).write_text(json.dumps(data), encoding="utf-8")
PY
  done
  hosts_yaml="$(python3 -c 'import json,sys; from pathlib import Path; print(json.dumps(json.loads(Path(sys.argv[1]).read_text())))' "$hosts_tmp")"
  [[ "$hosts_yaml" != "[]" ]] || hosts_yaml='[{"enabled": true, "host": "1.1.1.1", "label": "Internet", "msg_down": "Internet is down", "msg_up": "Internet is up"}]'

  if confirm "Отправлять оповещения в Telegram?" N; then
    tg=true
    echo
    warn "Telegram: api.telegram.org часто недоступен без обхода."
    warn "Нужен рабочий коннект с роутера к Telegram (bypass-policy → VPN/туннель)."
    echo
    info "Секреты (bot token / chat_id) — в /etc/ubrouter/answers.local.yaml"
    if confirm "Ввести token/chat_id сейчас (запишем в answers.local)?" N; then
      token="$(ask "TELEGRAM_BOT_TOKEN" "")"
      chat="$(ask "TELEGRAM_CHAT_ID" "")"
      ensure_dir /etc/ubrouter 0750
      local_file="/etc/ubrouter/answers.local.yaml"
      if [[ ! -f "$local_file" ]]; then
        cat >"$local_file" <<EOF
# UBrouter secrets — chmod 0600, не коммитить
monitoring:
  telegram:
    bot_token: "$token"
    chat_id: "$chat"
EOF
      else
        python3 - "$local_file" "$token" "$chat" <<'PY'
import sys
from pathlib import Path
import yaml
path, token, chat = sys.argv[1:4]
p = Path(path)
data = yaml.safe_load(p.read_text(encoding="utf-8")) if p.is_file() else {}
data = data or {}
mon = data.setdefault("monitoring", {})
tg = mon.setdefault("telegram", {})
if token:
    tg["bot_token"] = token
if chat:
    tg["chat_id"] = chat
p.write_text(yaml.safe_dump(data, default_flow_style=False, allow_unicode=True, sort_keys=False), encoding="utf-8")
PY
      fi
      chmod 0600 "$local_file"
      info "secrets → $local_file"
    fi
  fi
fi

vpn_notify=false
if confirm "Telegram-уведомления о VPN (IKEv2 connect/disconnect, GRE/EOIP/WG up/down)?" N; then
  vpn_notify=true
  if [[ "$tg" != "true" ]]; then
    warn "Нужен тот же Telegram token в answers.local (monitoring.telegram.*)."
    warn "api.telegram.org часто требует bypass/VPN с роутера."
    tg=true
  fi
fi

doctor_digest=false
digest_hour=7
if confirm "Ежедневный doctor digest в Telegram/syslog?" Y; then
  doctor_digest=true
  digest_hour="$(ask "Час отправки (0-23)" "7")"
  if [[ "$tg" != "true" ]]; then
    warn "Без Telegram digest уйдёт в syslog; token — answers.local monitoring.telegram.*"
  fi
fi

backup_en=false
backup_on=daily
backup_hour=3
backup_target=local
backup_dest="/var/lib/ubrouter/backups"
if confirm "Расписание backup (export tar.gz)?" N; then
  backup_en=true
  echo "Период: 1) daily  2) weekly  3) hourly"
  b="$(ask "Выбор" "1")"
  case "$b" in 2) backup_on=weekly ;; 3) backup_on=hourly ;; *) backup_on=daily ;; esac
  backup_hour="$(ask "Час (для daily/weekly)" "3")"
  echo "Куда: 1) local  2) sftp  3) smb"
  t="$(ask "Выбор" "1")"
  case "$t" in 2) backup_target=sftp ;; 3) backup_target=smb ;; *) backup_target=local ;; esac
  backup_dest="$(ask "Локальный каталог (и staging)" "/var/lib/ubrouter/backups")"
  if [[ "$backup_target" != "local" ]]; then
    warn "Секреты SFTP/SMB → /etc/ubrouter/backup.env после apply"
  fi
fi

cat >"$TMP/hardening.yaml" <<EOF
unattended_upgrades: $uu
fail2ban: $f2b
fail2ban_jails: $jails_yaml
fail2ban_maxretry: $maxretry
fail2ban_bantime: $bantime
fail2ban_findtime: $findtime
netwatch_enabled: $nw
netwatch_telegram: $tg
netwatch_interval: $interval
netwatch_host_label: $host_label
netwatch_hosts: $hosts_yaml
vpn_notify_enabled: $vpn_notify
doctor_digest_enabled: $doctor_digest
doctor_digest_hour: $digest_hour
backup_enabled: $backup_en
backup_on: $backup_on
backup_hour: $backup_hour
backup_target: $backup_target
backup_dest: $backup_dest
EOF
info "hardening fail2ban=$f2b jails=$jails_yaml uu=$uu"
