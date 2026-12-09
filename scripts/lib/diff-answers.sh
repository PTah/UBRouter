#!/usr/bin/env bash
# Show YAML diff between two answers files (default: live vs candidate) + module plan hint.
# Usage: diff-answers.sh [NEW_ANSWERS] [OLD_ANSWERS]
set -euo pipefail
ROOT="${UBROUTER_ROOT:?}"
# shellcheck source=/dev/null
source "$ROOT/scripts/lib/common.sh"

NEW="${1:-}"
OLD="${2:-/etc/ubrouter/answers.yaml}"
if [[ -z "$NEW" ]]; then
  die "usage: ubrouter diff-answers NEW.yaml [OLD.yaml=/etc/ubrouter/answers.yaml]"
fi
[[ -f "$NEW" ]] || die "not found: $NEW"
[[ -f "$OLD" ]] || die "not found: $OLD (нет предыдущего apply?)"

info "diff: $OLD  →  $NEW"
python3 - "$OLD" "$NEW" <<'PY'
import sys
from pathlib import Path
import yaml

def flatten(obj, prefix=""):
    out = {}
    if isinstance(obj, dict):
        if not obj and prefix:
            out[prefix] = {}
        for k, v in obj.items():
            key = f"{prefix}.{k}" if prefix else str(k)
            out.update(flatten(v, key))
    elif isinstance(obj, list):
        out[prefix] = obj
    else:
        out[prefix] = obj
    return out

old = yaml.safe_load(Path(sys.argv[1]).read_text(encoding="utf-8")) or {}
new = yaml.safe_load(Path(sys.argv[2]).read_text(encoding="utf-8")) or {}
fo, fn = flatten(old), flatten(new)
keys = sorted(set(fo) | set(fn))
added = changed = removed = 0
for k in keys:
    # skip huge noisy blobs optionally — still show vpn lists as whole
    if k not in fo:
        print(f"+ {k}: {fn[k]!r}")
        added += 1
    elif k not in fn:
        print(f"- {k}: {fo[k]!r}")
        removed += 1
    elif fo[k] != fn[k]:
        print(f"~ {k}:")
        print(f"    - {fo[k]!r}")
        print(f"    + {fn[k]!r}")
        changed += 1
print(f"--- summary: +{added} ~{changed} -{removed} ---")
if added + changed + removed == 0:
    print("(no differences)")
PY

echo
info "plan (модули по NEW answers):"
export UBROUTER_ANSWERS="$NEW"
bash "$ROOT/scripts/lib/apply.sh" plan 2>&1 | tail -n 40 || true
