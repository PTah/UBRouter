#!/usr/bin/env bash
# Module: backup — scheduled export to local path / SFTP / SMB
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require
need_root

if ! ans_true backup.schedule.enabled 2>/dev/null; then
  info "backup: schedule off — cleanup timer"
  systemctl disable --now ubrouter-backup.timer 2>/dev/null || true
  exit 0
fi

ensure_dir /usr/local/lib/ubrouter
ensure_dir /var/lib/ubrouter/backups 0750

on="$(ans_get backup.schedule.on 2>/dev/null || echo daily)"
hour="$(ans_get backup.schedule.hour 2>/dev/null || echo 3)"
[[ "$hour" =~ ^[0-9]+$ ]] || hour=3
target="$(ans_get backup.target 2>/dev/null || echo local)"
# local | sftp | smb
dest="$(ans_get backup.dest 2>/dev/null || echo /var/lib/ubrouter/backups)"
keep="$(ans_get backup.keep 2>/dev/null || echo 7)"
[[ "$keep" =~ ^[0-9]+$ ]] || keep=7

# Embed ROOT path safely
root_q="$(printf '%q' "$ROOT")"
dest_q="$(printf '%q' "$dest")"
target_q="$(printf '%q' "$target")"
keep_q="$(printf '%q' "$keep")"

cat >/usr/local/lib/ubrouter/backup-run.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
export UBROUTER_ROOT=${root_q}
TARGET=${target_q}
DEST=${dest_q}
KEEP=${keep_q}
LOG_TAG=ubrouter-backup
mkdir -p "\$DEST"
stamp="\$(date -u +%Y%m%dT%H%M%SZ)"
out="\$DEST/ubrouter-\${stamp}.tar.gz"
bash "\$UBROUTER_ROOT/scripts/lib/backup.sh" export --out "\$out" || {
  logger -t "\$LOG_TAG" "export failed"
  exit 1
}
chmod 0600 "\$out" || true
# prune
ls -1t "\$DEST"/ubrouter-*.tar.gz 2>/dev/null | tail -n +"\$((KEEP+1))" | xargs -r rm -f

case "\$TARGET" in
  local) logger -t "\$LOG_TAG" "local ok \$out" ;;
  sftp)
    # credentials: /etc/ubrouter/backup.env (BACKUP_SFTP_HOST USER KEY/PASS REMOTE_DIR)
    # shellcheck disable=SC1091
    [[ -f /etc/ubrouter/backup.env ]] && . /etc/ubrouter/backup.env
    : "\${BACKUP_SFTP_HOST:?}" "\${BACKUP_SFTP_USER:?}" "\${BACKUP_SFTP_REMOTE:?}"
    if [[ -n "\${BACKUP_SFTP_KEY:-}" ]]; then
      scp -i "\$BACKUP_SFTP_KEY" -o StrictHostKeyChecking=accept-new "\$out" \
        "\${BACKUP_SFTP_USER}@\${BACKUP_SFTP_HOST}:\${BACKUP_SFTP_REMOTE}/" \
        && logger -t "\$LOG_TAG" "sftp ok" || logger -t "\$LOG_TAG" "sftp fail"
    else
      logger -t "\$LOG_TAG" "sftp: set BACKUP_SFTP_KEY in /etc/ubrouter/backup.env"
      exit 1
    fi
    ;;
  smb)
    [[ -f /etc/ubrouter/backup.env ]] && . /etc/ubrouter/backup.env
    : "\${BACKUP_SMB_SHARE:?}"
    # BACKUP_SMB_SHARE=//server/share  BACKUP_SMB_USER BACKUP_SMB_PASS BACKUP_SMB_DIR
    tmpmnt="\$(mktemp -d /tmp/ubrouter-smb.XXXXXX)"
    opts="ro,vers=3.0"
    [[ -n "\${BACKUP_SMB_USER:-}" ]] && opts="username=\${BACKUP_SMB_USER},password=\${BACKUP_SMB_PASS},vers=3.0"
    if mount -t cifs "\$BACKUP_SMB_SHARE" "\$tmpmnt" -o "\$opts"; then
      mkdir -p "\$tmpmnt/\${BACKUP_SMB_DIR:-ubrouter}"
      cp -a "\$out" "\$tmpmnt/\${BACKUP_SMB_DIR:-ubrouter}/" && logger -t "\$LOG_TAG" "smb ok"
      umount "\$tmpmnt" || true
    else
      logger -t "\$LOG_TAG" "smb mount fail"
    fi
    rmdir "\$tmpmnt" 2>/dev/null || true
    ;;
  *) logger -t "\$LOG_TAG" "unknown target \$TARGET" ;;
esac
EOF
chmod 0755 /usr/local/lib/ubrouter/backup-run.sh

cat >/etc/systemd/system/ubrouter-backup.service <<'EOF'
[Unit]
Description=UBrouter scheduled backup export
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/lib/ubrouter/backup-run.sh
EOF

# calendar
cal="*-*-* ${hour}:15:00"
case "$on" in
  hourly) cal="*-*-* *:15:00" ;;
  weekly) cal="Mon *-*-* ${hour}:15:00" ;;
  daily|*) cal="*-*-* ${hour}:15:00" ;;
esac

cat >/etc/systemd/system/ubrouter-backup.timer <<EOF
[Unit]
Description=UBrouter backup timer ($on)

[Timer]
OnCalendar=$cal
Persistent=true
Unit=ubrouter-backup.service

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now ubrouter-backup.timer
info "backup: timer $on hour=$hour target=$target dest=$dest"
if [[ "$target" == "sftp" || "$target" == "smb" ]]; then
  warn "backup: секреты → /etc/ubrouter/backup.env (не в git)"
fi
