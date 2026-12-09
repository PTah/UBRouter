#!/usr/bin/env bash
# Module: qos / rollback — snapshot restore covers conf; clear live qdisc best-effort
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"
info "qos: rollback via snapshot.sh restore (qdisc cleared on next apply/cleanup)"
exit 0
