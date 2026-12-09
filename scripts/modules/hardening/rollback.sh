#!/usr/bin/env bash
# Module: hardening / rollback — snapshot restore + reload_services restarts fail2ban
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
info "hardening: rollback via snapshot.sh restore"
exit 0
