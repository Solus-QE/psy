#!/usr/bin/env bash
# The AI services on this computer, for the downloaded game (secret.cesure.xyz).
#
#   tools/hosting/psy-services.sh install   write the systemd user units (once; again after moving the repo)
#   tools/hosting/psy-services.sh up        (re)start the voices and the memory generator, start the tunnel
#   tools/hosting/psy-services.sh down      stop them: every player gets the offline voices
#   tools/hosting/psy-services.sh status    what is running, today's usage
#   tools/hosting/psy-services.sh logs      follow the logs (Ctrl+C to stop)
#
# Keys stay in env files that are never committed: the OpenRouter key in
# ~/.config/psy/memory_proxy.env (or tools/memory_proxy/.env; PSY_MEMORY_ENV overrides),
# the TTS key in tools/voice_director/.env. The services log key names, never values.
# Limits and the real-phone switch (VOICE_PHONE) are in tools/hosting/hosting.env.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SERVICES=(psy-memory psy-voice psy-tunnel)
VOICE_ENV="$ROOT/tools/voice_director/.env"
memory_env() { # first env file that holds an OpenRouter key
	for f in "${PSY_MEMORY_ENV:-}" "$HOME/.config/psy/memory_proxy.env" "$ROOT/tools/memory_proxy/.env"; do
		[ -n "$f" ] && grep -qs '^OPENROUTER_API_KEY=.\+' "$f" && { echo "$f"; return; }
	done
}

py() {
	if [ -x "$ROOT/tools/voice_director/.venv/bin/python" ]; then echo "$ROOT/tools/voice_director/.venv/bin/python"; else command -v python3; fi
}

install_units() {
	mkdir -p "$UNITS"
	local python mem mock="" phone; python="$(py)"; mem="$(memory_env)"
	phone="$(sed -n 's/^VOICE_PHONE=//p' "$ROOT/tools/hosting/hosting.env" | tail -1)"; phone="${phone:-none}"
	case "$phone" in
		none) ;;
		bluetooth)
			if ! grep -qs '^PHONE_ALLOWED_NUMBERS=.\+' "$VOICE_ENV"; then
				echo "VOICE_PHONE=bluetooth needs PHONE_ALLOWED_NUMBERS in tools/voice_director/.env (who may be called); phone left off."
				phone=none
			fi ;;
		*) echo "VOICE_PHONE must be none or bluetooth (got '$phone'); phone left off."; phone=none ;;
	esac
	[ -n "$mem" ] || { mem="$ROOT/tools/memory_proxy/.env"; mock=" --mock"; }  # no key: scripted memories
	chmod 600 "$mem" "$VOICE_ENV" 2>/dev/null || true
	cat > "$UNITS/psy-memory.service" <<EOF
[Unit]
Description=psy memory generator (LLM proxy, 127.0.0.1:8765)
After=network-online.target

[Service]
EnvironmentFile=$ROOT/tools/hosting/hosting.env
Environment=MEMORY_STATE_DIR=$ROOT/tools/memory_proxy/.state
ExecStart=$python $ROOT/tools/memory_proxy/memory_proxy.py --host 127.0.0.1 --port 8765 --env-file $mem$mock
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
	cat > "$UNITS/psy-voice.service" <<EOF
[Unit]
Description=psy voice director (127.0.0.1:8766)
After=psy-memory.service
Wants=psy-memory.service

[Service]
EnvironmentFile=$ROOT/tools/hosting/hosting.env
ExecStart=$python $ROOT/tools/voice_director/voice_director.py --host 127.0.0.1 --port 8766 --phone $phone --state-dir $ROOT/tools/voice_director/.state --env-file $VOICE_ENV --env-file $mem
WorkingDirectory=$ROOT
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
	cat > "$UNITS/psy-tunnel.service" <<EOF
[Unit]
Description=psy Cloudflare tunnel (psy-voice / psy-memory.cesure.xyz -> this computer)
After=network-online.target psy-voice.service

[Service]
ExecStart=$(command -v cloudflared || echo /usr/bin/cloudflared) tunnel --no-autoupdate --config $HOME/.cloudflared/psy.yml run
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
EOF
	systemctl --user daemon-reload
	systemctl --user enable "${SERVICES[@]}" >/dev/null
	echo "Installed ${SERVICES[*]} (they start with your user session)."
	if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" != "yes" ]; then
		echo "To keep them running when you are logged out, run once:  loginctl enable-linger $USER"
	fi
}

check_keys() {
	local mem; mem="$(memory_env)"
	if [ -z "$mem" ]; then
		echo "note: no OPENROUTER_API_KEY in ~/.config/psy/memory_proxy.env or tools/memory_proxy/.env:"
		echo "      memories and voices use their scripted fallbacks."
	else
		echo "keys: OpenRouter from ${mem/#$HOME/\~} (value not shown)"
	fi
}

case "${1:-status}" in
	install) install_units ;;
	up)
		install_units  # always: picks up a moved repo or a new key file
		[ -f "$HOME/.cloudflared/psy.yml" ] || echo "note: no ~/.cloudflared/psy.yml yet (tools/hosting/setup.sh tunnel); the tunnel will not start."
		check_keys
		systemctl --user reset-failed psy-memory psy-voice 2>/dev/null || true
		systemctl --user restart psy-memory psy-voice   # reload keys and limits
		systemctl --user start psy-tunnel
		sleep 2
		# Safety net: through the tunnel the services must only answer the Worker
		# (Access "psy origin" app, service token). A plain request must be refused.
		if [ -f "$HOME/.cloudflared/psy.yml" ]; then
			code=""
			for _ in $(seq 1 15); do
				code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 https://psy-voice.cesure.xyz/health || true)"
				[ "$code" != "530" ] && [ "$code" != "000" ] && [ "$code" != "502" ] && break
				sleep 2
			done
			if [ "$code" = "200" ]; then
				systemctl --user stop psy-tunnel
				echo "STOPPED the tunnel: psy-voice.cesure.xyz answered without Access protection."
				echo "Create the 'psy origin' Access app (docs/HOSTING.md, step 3.5) before starting it again."
				exit 1
			fi
			echo "tunnel: origin protected (plain request -> HTTP $code)"
		fi
		"$0" status
		;;
	down)
		systemctl --user stop psy-tunnel psy-voice psy-memory
		echo "Stopped. Players now hear the offline voices."
		;;
	status)
		for s in "${SERVICES[@]}"; do printf "%-11s %s\n" "$s" "$(systemctl --user is-active "$s" 2>/dev/null || true)"; done
		for p in 8765 8766; do
			if curl -sf "http://127.0.0.1:$p/health" > /dev/null; then echo "127.0.0.1:$p  answering"; else echo "127.0.0.1:$p  not answering"; fi
		done
		for f in "$ROOT/tools/voice_director/.state/usage.json" "$ROOT/tools/memory_proxy/.state/usage.json"; do
			[ -f "$f" ] && echo "usage $(basename "$(dirname "$(dirname "$f")")"): $(cat "$f")"
		done
		echo "limits: $(grep -v '^#' "$ROOT/tools/hosting/hosting.env" | grep . | tr '\n' ' ')"
		;;
	logs) journalctl --user -f -u psy-voice -u psy-memory -u psy-tunnel ;;
	*) echo "usage: $0 install|up|down|status|logs"; exit 2 ;;
esac
