#!/usr/bin/env bash
# Every tier log is kept, and every artifact upload goes through
# rust-fs-core's upload-artifact action.
#
# tier.sh writes the whole run to tmp/logs/<tier>.log and prints one line
# naming it. On a CI runner that log dies with the runner unless it is
# uploaded, so a failure names a file nobody can open. Every job in ci.yml
# that runs a tier must upload tmp/logs/ through
# antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest,
# with `if: always()`.
#
# The upload action waits, once, for the artifact service to accept a
# connection before uploading (rust-fs-core#680); a direct
# actions/upload-artifact fails the job on a refused connection. So no step
# in any workflow may call actions/upload-artifact directly, every caller
# keeps an explicit if-no-files-found, and no upload suppresses its own
# failure with continue-on-error.
#
# The check is proven to refuse before it is trusted: it is run against
# workflows that keep no logs, condition the upload on success, upload the
# wrong path, use the direct action, omit if-no-files-found, or set
# continue-on-error, and each must be refused.
#
#   bash tests/scripts/test-upload-artifact.sh
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOWS="$REPO/.github/workflows"
fails=0
ok()   { echo "ok $*"; }
fail() { echo "not ok $*" >&2; fails=$(( fails + 1 )); }

command -v python3 >/dev/null \
    || { echo "not ok python3 is required" >&2; exit 1; }
python3 -c 'import yaml' 2>/dev/null \
    || { echo "not ok python3's yaml module is required (pip install pyyaml)" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/upload-artifact-check.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# check WORKFLOW -> prints one line per problem; exits 1 if there is any,
# 0 if none.
check() {
    python3 - "$1" <<'PY'
import re, sys, yaml

CORE = "antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest"
CORE_PREFIX = "antimatter-studios/rust-fs-core/.github/actions/upload-artifact@"
DIRECT = "actions/upload-artifact@"
runs_a_tier = re.compile(
    r"(^|[\s;&|])chore\s+test(:[a-z]+)?(\s|$)|(^|[\s;&|])[^\n]*\btier\.sh\b", re.M)

jobs = (yaml.safe_load(open(sys.argv[1])) or {}).get("jobs") or {}
problems = []
for name, job in jobs.items():
    steps = (job or {}).get("steps") or []
    for s in steps:
        uses = str(s.get("uses", ""))
        if uses.startswith(DIRECT):
            problems.append(f"job {name}: direct upload {uses}")
        elif uses.startswith(CORE_PREFIX) and uses != CORE:
            problems.append(f"job {name}: upload action is {uses}, not {CORE}")
        if uses.startswith(CORE_PREFIX):
            if s.get("continue-on-error") is True:
                problems.append(f"job {name}: upload sets continue-on-error")
            w = s.get("with") or {}
            if w.get("if-no-files-found") not in ("error", "warn", "ignore"):
                problems.append(f"job {name}: upload does not set if-no-files-found")
    if not any(runs_a_tier.search(str(s.get("run", ""))) for s in steps):
        continue
    kept = False
    for s in steps:
        if str(s.get("uses", "")) != CORE:
            continue
        cond = str(s.get("if", "")).replace("${{", "").replace("}}", "").strip()
        path = str((s.get("with") or {}).get("path", ""))
        if cond == "always()" and "tmp/logs" in [p.rstrip("/") for p in path.split()]:
            kept = True
    if not kept:
        problems.append(f"job {name}: runs a tier and keeps no tmp/logs/ upload")

for p in problems:
    print(p)
sys.exit(1 if problems else 0)
PY
}

# --- The real workflows. ----------------------------------------------------
tier_jobs="$(python3 - "$REPO/.github/workflows/ci.yml" <<'PY'
import re, sys, yaml
jobs = (yaml.safe_load(open(sys.argv[1])) or {}).get("jobs") or {}
pat = re.compile(r"(^|[\s;&|])chore\s+test(:[a-z]+)?(\s|$)|(^|[\s;&|])[^\n]*\btier\.sh\b", re.M)
print(sum(1 for j in jobs.values()
          if any(pat.search(str(s.get("run", ""))) for s in (j or {}).get("steps") or [])))
PY
)"
if [ "${tier_jobs:-0}" -ge 2 ]; then
    ok "ci.yml has $tier_jobs jobs that run a tier"
else
    fail "ci.yml has at least two jobs that run a tier (found ${tier_jobs:-0}) -- the scan finds nothing to check"
fi

real_problems=""
for wf in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
    [ -e "$wf" ] || continue
    if ! out="$(check "$wf")"; then
        real_problems="$real_problems
$(basename "$wf"): $out"
    fi
done
if [ -z "$real_problems" ]; then
    ok "every workflow uploads through rust-fs-core and every tier job keeps its log"
else
    fail "upload-artifact violations:$real_problems"
fi

# --- The check refuses what it exists to refuse. ----------------------------
write() {
    cat > "$work/$1.yml" <<EOF
on: pull_request
jobs:
  test:
    runs-on: ubuntu-24.04
    steps:
      - run: bash ../rust-fs-core/scripts/tier.sh "test (debug)" debug 340 20000 -- cargo test
$2
EOF
}

write none ''
write on-success '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        with:
          path: tmp/logs/
          if-no-files-found: warn'
write expression '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        if: ${{ success() }}
        with:
          path: tmp/logs/
          if-no-files-found: warn'
write wrong-path '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        if: always()
        with:
          path: fixtures.tar.gz
          if-no-files-found: warn'
write direct '      - uses: actions/upload-artifact@v4
        if: always()
        with:
          path: tmp/logs/
          if-no-files-found: warn'
write pinned '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@v0.8.0
        if: always()
        with:
          path: tmp/logs/
          if-no-files-found: warn'
write no-if-no-files '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        if: always()
        with:
          path: tmp/logs/'
write continue-on-error '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        if: always()
        continue-on-error: true
        with:
          path: tmp/logs/
          if-no-files-found: warn'
write good '      - uses: antimatter-studios/rust-fs-core/.github/actions/upload-artifact@latest
        if: ${{ always() }}
        with:
          name: logs-${{ github.job }}
          path: tmp/logs/
          if-no-files-found: warn'

refused=""
for shape in none on-success expression wrong-path direct pinned no-if-no-files continue-on-error; do
    if check "$work/$shape.yml" >/dev/null; then
        fail "a job whose upload is '$shape' is refused"
    else
        ok "a job whose upload is '$shape' is refused"
        refused="$refused $shape"
    fi
done
if check "$work/good.yml" >/dev/null; then
    ok "a job uploading tmp/logs/ through rust-fs-core with if: always() is accepted"
else
    fail "a job uploading tmp/logs/ through rust-fs-core with if: always() is accepted"
fi

# A direct upload in a job that runs no tier is still refused: fuzz.yml's
# reproducer upload has no tier in its job and must go through the action.
cat > "$work/direct-notier.yml" <<'EOF'
on: schedule
jobs:
  fuzz:
    runs-on: ubuntu-latest
    steps:
      - run: ./scripts/fuzz-all.sh
      - uses: actions/upload-artifact@v4
        if: failure()
        with:
          path: fuzz/artifacts/
          if-no-files-found: ignore
EOF
if check "$work/direct-notier.yml" >/dev/null; then
    fail "a direct upload in a job that runs no tier is refused"
else
    ok "a direct upload in a job that runs no tier is refused"
fi

if [ "$fails" -gt 0 ]; then
    echo "FAIL  $fails upload-artifact violation(s)" >&2
    exit 1
fi
echo "PASS  every artifact upload goes through rust-fs-core and every tier job keeps its log"
