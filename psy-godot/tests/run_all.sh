#!/usr/bin/env bash
# Regression runner: every automated suite, offline (no network, no API charges,
# no telephone calls). Results go to tests/results/<label>/ (gitignored).
#
#   tests/run_all.sh [label]          default label: "latest"
#   GODOT=/path/to/godot tests/run_all.sh baseline
#
# Exit code 0 when every suite passed. A summary is printed and written to
# tests/results/<label>/summary.txt; SCRIPT ERROR / ERROR / WARNING lines of
# each suite are extracted to <suite>.errors.txt for comparison between labels.
set -u
cd "$(dirname "$0")/.."
LABEL="${1:-latest}"
GODOT="${GODOT:-godot}"
PY="${PYTHON:-python3}"
# Keep the suites offline even when the hosted services (tools/hosting/psy-services.sh)
# are running on their default ports: nothing listens on port 1, so the game uses its
# offline voices and memories (no API spend, and it never takes the voices away from a
# player). restart_e2e passes --voice-url to its own mock director.
export PSY_VOICE_DIRECTOR_URL="http://127.0.0.1:1"
export PSY_MEMORY_PROXY_URL="http://127.0.0.1:1"
OUT="tests/results/$LABEL"
mkdir -p "$OUT"
: > "$OUT/summary.txt"
FAILED=0

run() { # name, command...
	local name="$1"; shift
	local t0=$(date +%s)
	"$@" > "$OUT/$name.log" 2>&1
	local code=$?
	local dt=$(( $(date +%s) - t0 ))
	grep -E "SCRIPT ERROR|^ERROR|USER ERROR|WARNING|USER WARNING" "$OUT/$name.log" | sort | uniq -c | sort -rn > "$OUT/$name.errors.txt"
	local nerr=$(grep -cE "SCRIPT ERROR|^ERROR|USER ERROR" "$OUT/$name.log")
	local nwarn=$(grep -cE "WARNING" "$OUT/$name.log")
	local nfail=$(grep -cE "^\s*FAIL " "$OUT/$name.log")
	local status="PASS"
	[ $code -ne 0 ] && status="FAIL" && FAILED=1
	printf "%-18s %s  exit=%d  fails=%d  errors=%d  warnings=%d  %ds\n" "$name" "$status" "$code" "$nfail" "$nerr" "$nwarn" "$dt" | tee -a "$OUT/summary.txt"
}

run import         "$GODOT" --headless --path . --import
for suite in smoke memory voice phone perception narrative council city; do
	if [ "$suite" = narrative ] && ! [ -f tests/narrative_test.gd ]; then continue; fi
	run "$suite" timeout 900 "$GODOT" --headless --path . -- "--$suite-test"
done
run py_memory_proxy  "$PY" -m unittest discover -s tools/memory_proxy -p "test_*.py"
run py_voice_director "$PY" -m unittest discover -s tools/voice_director -p "test_*.py"
if [ -x tests/restart_e2e.sh ]; then
	run restart_e2e tests/restart_e2e.sh
fi
echo "results: $OUT"
exit $FAILED
