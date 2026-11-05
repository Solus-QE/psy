#!/usr/bin/env bash
# Milestone 5 end-to-end: the game is really closed and started again between
# phases (tests/restart_e2e.gd). The voices run through the voice director in
# mock mode: scripted lines, in-memory relay, no TTS, no LLM, no network, no
# telephone, no API charges (--env-file /dev/null: no keys are loaded).
#
#   tests/restart_e2e.sh                 (GODOT=/path/to/godot to override)
#   E2E_NO_DIRECTOR=1 tests/restart_e2e.sh   offline voices only
set -u
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
PY="${PYTHON:-python3}"
PORT="${E2E_PORT:-8797}"
TMP="$(mktemp -d)"
STORE="--store=user://restart_e2e.json"
ARGS=("$STORE" "--narrative-reference=1")
DIRECTOR_PID=""

cleanup() {
	[ -n "$DIRECTOR_PID" ] && kill "$DIRECTOR_PID" 2>/dev/null
	rm -rf "$TMP"
}
trap cleanup EXIT

if [ -z "${E2E_NO_DIRECTOR:-}" ]; then
	"$PY" tools/voice_director/voice_director.py --mock --port "$PORT" --env-file /dev/null --log-dir "$TMP/sessions" --seed 5 \
		> "$TMP/director.log" 2>&1 &
	DIRECTOR_PID=$!
	for i in $(seq 1 50); do
		curl -sf "http://127.0.0.1:$PORT/health" > /dev/null 2>&1 && break
		sleep 0.2
	done
	if ! curl -sf "http://127.0.0.1:$PORT/health" > /dev/null 2>&1; then
		echo "voice director (mock) did not start:"; cat "$TMP/director.log"; exit 2
	fi
	ARGS+=("--voice-url=http://127.0.0.1:$PORT")
	echo "mock voice director on port $PORT (pid $DIRECTOR_PID)"
fi

FAILED=0
phase() {
	echo "=== $1"
	timeout 300 "$GODOT" --headless --path . -- "--restart-e2e=$1" "${ARGS[@]}" 2>&1 | grep -E "^\s+(ok|FAIL|info)|RestartE2E|SCRIPT ERROR"
	local code=${PIPESTATUS[0]}
	[ "$code" -ne 0 ] && echo "phase $1 exited $code" && FAILED=1
	return 0
}

phase wipe
phase first
phase second
phase third

echo "=== hammer (killed with SIGKILL while writing)"
"$GODOT" --headless --path . -- --restart-e2e=hammer "${ARGS[@]}" > "$TMP/hammer.log" 2>&1 &
HPID=$!
sleep 6
kill -9 "$HPID" 2>/dev/null
wait "$HPID" 2>/dev/null
grep -E "RestartE2E|info" "$TMP/hammer.log"

phase after_kill

if [ -n "$DIRECTOR_PID" ]; then
	echo "=== the director's own logs are erased on request (POST /v1/forget)"
	n_before=$(ls "$TMP/sessions"/*.jsonl 2>/dev/null | wc -l)
	r=$(curl -sf -X POST -H 'Content-Type: application/json' -d '{}' "http://127.0.0.1:$PORT/v1/forget")
	n_after=$(ls "$TMP/sessions"/*.jsonl 2>/dev/null | wc -l)
	echo "  info logs before $n_before, after $n_after, reply $r"
	if [ "$n_before" -gt 0 ] && [ "$n_after" -le 1 ]; then echo "  ok   director logs deleted"; else echo "  FAIL director logs not deleted"; FAILED=1; fi
fi

phase wipe
[ $FAILED -eq 0 ] && echo "RESTART E2E: PASS" || echo "RESTART E2E: FAIL"
exit $FAILED
