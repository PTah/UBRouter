#!/usr/bin/env bash
# Module: hardening / verify
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/answers.sh"
ans_require

if ans_true services.fail2ban; then
  systemctl is-active fail2ban >/dev/null 2>&1 || die "hardening: fail2ban not active"
  shopt -s nullglob
  files=(/etc/fail2ban/jail.d/ubrouter-*.local)
  shopt -u nullglob
  [[ ${#files[@]} -gt 0 ]] || die "hardening: no ubrouter-*.local jails"
fi
if ans_true services.unattended_upgrades; then
  systemctl is-enabled unattended-upgrades >/dev/null 2>&1 \
    || warn "hardening: unattended-upgrades not enabled"
fi
info "hardening: verify OK"
exit 0
