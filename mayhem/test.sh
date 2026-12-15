#!/usr/bin/env bash
#
# mayhem/test.sh — run the known-answer self-test (mayhem/harnesses/selftest.cpp, built by build.sh).
# Upstream ships no tests; these check TextProcessor shaping output and lsqlite3 queries + authorizer.
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

SELFTEST="$SRC/cet_selftest"
if [ ! -x "$SELFTEST" ]; then
  echo "FATAL: $SELFTEST missing — mayhem/build.sh should have built it" >&2
  emit_ctrf "cet-selftest" 0 1 0
  exit 1
fi
CHECKS="text_ascii_unchanged text_ascii_copy text_arabic_shaped text_imgui_id_kept
sql_rows sql_bind sql_auth_attach_denied sql_auth_attach_memory_allowed sql_auth_pragma_denied sql_auth_load_extension_denied"
tmpdir="$(mktemp -d)"; trap 'rm -rf "$tmpdir"' EXIT
log="$(cd "$tmpdir" && "$SELFTEST" 2>&1)"; rc=$?
echo "$log"
passed=0; failed=0
for c in $CHECKS; do
  if grep -qx "ok $c" <<<"$log"; then passed=$((passed+1)); else echo "FAIL: $c"; failed=$((failed+1)); fi
done
[ "$rc" -eq 0 ] || { echo "FAIL: cet_selftest exited $rc"; failed=$((failed+1)); }
emit_ctrf "cet-selftest" "$passed" "$failed" 0
