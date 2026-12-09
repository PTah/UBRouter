#!/usr/bin/env bash
# Run doctor, summarize, optionally Telegram.
set -euo pipefail
ROOT="${UBROUTER_ROOT:-/usr/local/lib/ubrouter}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"

export UBROUTER_ANSWERS="${UBROUTER_ANSWERS:-/etc/ubrouter/answers.yaml}"
out="$(mktemp /tmp/ubrouter-doctor.XXXXXX)"
set +e
bash "$ROOT/scripts/lib/doctor.sh" >"$out" 2>&1
rc=$?
set -e

summary="$(awk '
  /^── summary ──/ {p=1; next}
  p {print}
' "$out" | head -n 5)"
[[ -n "$summary" ]] || summary="doctor exit=$rc (see journal)"

host="$(hostname -s 2>/dev/null || echo ubrouter)"
msg="doctor digest on ${host} (exit ${rc}): ${summary}"
# Truncate for Telegram
msg="${msg:0:3500}"

logger -t ubrouter-doctor-digest "$msg"
SEND="${UBROUTER_TG_SEND:-/usr/local/sbin/ubrouter-telegram-send.sh}"
if [[ -x "$SEND" ]]; then
  UBROUTER_TG_FORCE=1 "$SEND" "$msg" 2>/dev/null || true
fi

# Keep last report
ensure_dir /var/lib/ubrouter 0750
cp -a "$out" /var/lib/ubrouter/doctor-last.txt
rm -f "$out"
exit 0
