#!/usr/bin/env bash
# A release is created as a draft with its crate, and published by release-cli
# only once every tool is attached (rust-fs-core#674, #675).
#
# release-cli's attach job is the last writer: it expects a caller that attaches
# its .crate to create the release with `gh release create --draft` and pass
# `crate: true`, so the release stays a draft until core has verified every
# asset and only then becomes public/latest. A caller that publishes its own
# release re-opens the window this change closes.
#
# The publish job's own step is run against a stand-in `gh`, not only scanned:
# it must create a draft when no release exists, reuse the release on a re-run,
# and upload the packaged crate.
#
#   bash tests/scripts/test-release-is-created-as-a-draft.sh
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORKFLOW="$REPO/.github/workflows/release.yml"
fails=0
ok()   { echo "ok   $*"; }
fail() { echo "not ok $*" >&2; fails=$(( fails + 1 )); }

command -v python3 >/dev/null 2>&1 || fail "python3 is required; run 'chore tools'"
python3 -c 'import yaml' 2>/dev/null ||
    fail "the python3 yaml module is required (pip install pyyaml)"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT HUP INT TERM
mkdir -p "$SANDBOX/bin" "$SANDBOX/target/package"
: > "$SANDBOX/target/package/rust-lzo1x-1.2.3.crate"

cat > "$SANDBOX/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case "$1 $2" in
    "release view") exit "${GH_VIEW_STATUS:-0}" ;;
    "release edit"|"release create"|"release upload") exit 0 ;;
    *) echo "stand-in gh: unknown command: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$SANDBOX/bin/gh"

if ! python3 - "$WORKFLOW" "$SANDBOX" <<'PY'
import re, sys, yaml

workflow, out = sys.argv[1:]
doc = yaml.safe_load(open(workflow)) or {}
jobs = doc.get("jobs") or {}
fails = 0

def need(condition, good, bad):
    global fails
    if condition:
        print(f"ok   {good}")
    else:
        print(f"not ok {bad}", file=sys.stderr)
        fails += 1

CORE_RELEASE_CLI = "antimatter-studios/rust-fs-core/.github/workflows/release-cli.yml@"

cli = jobs.get("cli") or {}
with_inputs = cli.get("with") or {}
need(with_inputs.get("crate") is True,
     "release jobs.cli passes boolean `crate: true`",
     "release jobs.cli must pass `crate: true`: release-cli must refuse to publish without the .crate")

needs = cli.get("needs")
if isinstance(needs, str):
    needs = [needs]
needs = needs or []
need("publish" in needs,
     "release jobs.cli waits for publish",
     "release jobs.cli must wait for publish, so the draft and its .crate exist before release-cli runs")

uses = str(cli.get("uses", ""))
match = re.fullmatch(re.escape(CORE_RELEASE_CLI) + r"([0-9a-f]{40})", uses)
need(match is not None,
     "release jobs.cli pins release-cli to a full commit SHA",
     "release jobs.cli must call release-cli.yml pinned to a full commit SHA")
tag_match = re.search(
    r"^\s*uses:\s*" + re.escape(uses) + r"\s+#\s+v(\d+)\.(\d+)\.(\d+)\s*$",
    open(workflow).read(), re.M)
need(tag_match is not None,
     "release jobs.cli names its release-cli tag in the pin comment",
     "release jobs.cli must name its release-cli tag as `uses: ... # vX.Y.Z`")
if tag_match:
    version = tuple(int(x) for x in tag_match.groups())
    need(version >= (0, 8, 0),
         f"release jobs.cli pins release-cli at v{'.'.join(map(str, version))}, which carries `crate`",
         f"release jobs.cli pins release-cli at v{'.'.join(map(str, version))}, older than v0.8.0 that carries the `crate` input")

publish = jobs.get("publish") or {}
perms = publish.get("permissions") or {}
need(perms.get("contents") == "write",
     "release jobs.publish holds contents: write",
     "release jobs.publish must hold `contents: write` to create the draft and upload the .crate")

steps = publish.get("steps") or []
attest = [i for i, s in enumerate(steps)
          if str(s.get("uses", "")).startswith("actions/attest-build-provenance@")]
creates = [i for i, s in enumerate(steps)
           if "gh release create" in str(s.get("run", ""))]
need(len(creates) == 1,
     "release jobs.publish has one step that creates the release",
     f"release jobs.publish must have one step that creates the release, found {len(creates)}")
if len(creates) == 1:
    need(bool(attest) and min(attest) < creates[0],
         "release jobs.publish attests the crate before attaching it to the release",
         "release jobs.publish must attest the crate before attaching it to the release")
    run = steps[creates[0]]["run"]
    need("--draft" in run,
         "release jobs.publish creates the GitHub release with --draft",
         "release jobs.publish must create the GitHub release with `--draft`")
    need("gh release upload" in run and "target/package/*.crate" in run,
         "release jobs.publish uploads target/package/*.crate to the release",
         "release jobs.publish must upload `target/package/*.crate` to the release")
    notes = [((s.get("with") or {}).get("output-file")) for s in steps
             if str(s.get("uses", "")).startswith(
                 "antimatter-studios/agent-skills/.github/actions/changelog-notes@")]
    need("${{ runner.temp }}/release-notes.md" in notes,
         "release jobs.publish writes release notes to runner.temp",
         "release jobs.publish must write the release notes to ${{ runner.temp }}/release-notes.md")
    open(out + "/step.sh", "w").write(run)

if fails:
    sys.exit(1)
PY
then
    fail "release.yml does not create its release as a draft with its crate"
fi
if [ "$fails" -gt 0 ]; then
    echo "FAIL  $fails release draft violation(s)" >&2
    exit 1
fi

run_step() {
    local expected="$1" log="$2"
    : > "$log"
    (
        cd "$SANDBOX" &&
        PATH="$SANDBOX/bin:$PATH" \
        GH_LOG="$log" \
        GH_VIEW_STATUS="$expected" \
        GH_TOKEN=stand-in \
        GH_REPO=antimatter-studios/rust-lzo1x \
        GITHUB_REF_NAME=v1.2.3 \
        GITHUB_REPOSITORY=antimatter-studios/rust-lzo1x \
        RUNNER_TEMP="$SANDBOX" \
        bash --noprofile --norc -eo pipefail "$SANDBOX/step.sh"
    ) > "$SANDBOX/step.log" 2>&1
    local status=$?
    [ "$status" -eq 0 ] || fail "the publish release step failed (status $status):"$'\n'"$(cat "$SANDBOX/step.log")"
}

run_step 1 "$SANDBOX/fresh.log"
grep -qE '^release create v1\.2\.3 .*--draft( |$)' "$SANDBOX/fresh.log" ||
    fail "a fresh release was not created with --draft:"$'\n'"$(cat "$SANDBOX/fresh.log")"
grep -qE '^release upload v1\.2\.3 target/package/rust-lzo1x-1\.2\.3\.crate --clobber$' "$SANDBOX/fresh.log" ||
    fail "the packaged .crate was not uploaded to the release:"$'\n'"$(cat "$SANDBOX/fresh.log")"

run_step 0 "$SANDBOX/existing.log"
! grep -q '^release create ' "$SANDBOX/existing.log" ||
    fail "an existing release was created a second time:"$'\n'"$(cat "$SANDBOX/existing.log")"
grep -q '^release edit v1\.2\.3 ' "$SANDBOX/existing.log" ||
    fail "an existing release was not updated in place:"$'\n'"$(cat "$SANDBOX/existing.log")"
grep -qE '^release upload v1\.2\.3 target/package/rust-lzo1x-1\.2\.3\.crate --clobber$' "$SANDBOX/existing.log" ||
    fail "the packaged .crate was not uploaded on a re-run:"$'\n'"$(cat "$SANDBOX/existing.log")"

if [ "$fails" -gt 0 ]; then
    echo "FAIL  $fails release draft violation(s)" >&2
    exit 1
fi
echo "PASS  the release is created as a draft, the crate uploaded, and release-cli publishes it last"
