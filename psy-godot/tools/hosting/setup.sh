#!/usr/bin/env bash
# One-time Cloudflare setup for secret.cesure.xyz. Each step is safe to run again.
#
#   tools/hosting/setup.sh worker    KV namespace (id written into wrangler.toml), a random
#                                    LINK_SECRET (sent straight to Cloudflare, never printed)
#   tools/hosting/setup.sh tunnel    tunnel "psy", DNS for psy-voice / psy-memory.cesure.xyz,
#                                    ~/.cloudflared/psy.yml (only the two game services are reachable)
#   tools/hosting/setup.sh access TEAM_DOMAIN AUD_TAG
#                                    write the Access team domain and app audience into wrangler.toml
#                                    (both are public identifiers, not secrets)
#
# Needs `npx wrangler login` (worker) and `cloudflared tunnel login` (tunnel) first:
# each opens your browser once; the credentials stay on this computer.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORKER="$ROOT/hosting/worker"
TOML="$WORKER/wrangler.toml"
wr() { (cd "$WORKER" && npx --no-install wrangler "$@"); }

case "${1:-}" in
	worker)
		[ -d "$WORKER/node_modules" ] || (cd "$WORKER" && npm ci --silent)
		wr whoami | grep -qi "associated with the email\|account" || { echo "Run:  cd hosting/worker && npx wrangler login"; exit 1; }
		if grep -q 'REPLACE_WITH_KV_ID' "$TOML"; then
			id="$(wr kv namespace create LINKS 2>&1 | grep -oE '[0-9a-f]{32}' | head -1)"
			[ -n "$id" ] || { echo "Could not create the KV namespace (does 'psy-secret-LINKS' exist already? list: npx wrangler kv namespace list)"; exit 1; }
			sed -i "s/REPLACE_WITH_KV_ID/$id/" "$TOML"
			echo "KV namespace $id written to wrangler.toml"
		fi
		if ! wr secret list --env="" 2>/dev/null | grep -q LINK_SECRET; then
			# The Worker must exist before it can hold secrets: deploy it once (it fails closed until Access is set).
			mkdir -p "$WORKER/dist"
			wr deploy --env="" >/dev/null
			openssl rand -hex 32 | wr secret put LINK_SECRET --env="" >/dev/null && echo "LINK_SECRET set (random, never shown)"
		fi
		echo "Worker ready. Next: the Access steps in docs/HOSTING.md, then: setup.sh access <team> <aud>"
		;;
	tunnel)
		command -v cloudflared >/dev/null || { echo "Install cloudflared first:  sudo pacman -S cloudflared"; exit 1; }
		[ -f "$HOME/.cloudflared/cert.pem" ] || { echo "Run:  cloudflared tunnel login"; exit 1; }
		cloudflared tunnel list 2>/dev/null | grep -qw psy || cloudflared tunnel create psy
		tid="$(cloudflared tunnel list 2>/dev/null | awk '$2=="psy"{print $1}')"
		[ -n "$tid" ] || { echo "Tunnel 'psy' not found"; exit 1; }
		cloudflared tunnel route dns --overwrite-dns psy psy-voice.cesure.xyz
		cloudflared tunnel route dns --overwrite-dns psy psy-memory.cesure.xyz
		sed -e "s/TUNNEL_ID/$tid/g" -e "s#/home/USER#$HOME#" "$ROOT/tools/hosting/cloudflared.yml.example" | grep -v '^#' > "$HOME/.cloudflared/psy.yml"
		echo "Tunnel $tid -> ~/.cloudflared/psy.yml. Start everything with: tools/hosting/psy-services.sh up"
		;;
	access)
		team="${2:-}"; aud="${3:-}"
		[[ "$team" =~ ^[a-z0-9-]+\.cloudflareaccess\.com$ ]] || { echo "usage: $0 access <team>.cloudflareaccess.com <AUD tag>"; exit 2; }
		[[ "$aud" =~ ^[a-f0-9]{64}$ ]] || { echo "The AUD tag is 64 hex characters (Access app -> Overview)."; exit 2; }
		sed -i -E "s#^ACCESS_TEAM = \"[^\"]*\"#ACCESS_TEAM = \"$team\"#; s#^ACCESS_AUD = \"[^\"]*\"#ACCESS_AUD = \"$aud\"#" "$TOML"
		grep -E '^ACCESS_(TEAM|AUD)' "$TOML"
		echo "Now deploy:  tools/hosting/deploy.sh"
		;;
	*) sed -n '2,14p' "$0"; exit 2 ;;
esac
