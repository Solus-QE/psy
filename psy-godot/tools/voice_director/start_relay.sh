#!/usr/bin/env bash
# Start the existing self-hosted Relaycast (AgentRelay) engine for psy-godot,
# with a database of its own so other projects' workspaces are untouched.
#   tools/voice_director/start_relay.sh            # port 8787 (listens on all interfaces)
#   RELAY_PORT=8790 tools/voice_director/start_relay.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RELAYCAST_HOME="${RELAYCAST_HOME:-$HOME/relaycast}"
NODE="${RELAYCAST_NODE:-$RELAYCAST_HOME/node22/bin/node}"
ENGINE="$RELAYCAST_HOME/node_modules/.bin/relaycast-engine"
PORT="${RELAY_PORT:-8787}"
DB="${RELAY_DB:-$HERE/.relay/psy.db}"
if [[ ! -x "$NODE" ]]; then NODE="$(command -v node)"; fi
if [[ ! -e "$ENGINE" ]]; then
  echo "relaycast engine not found at $ENGINE (set RELAYCAST_HOME)" >&2
  exit 1
fi
mkdir -p "$(dirname "$DB")"
chmod 700 "$(dirname "$DB")"
echo "relaycast: $ENGINE  db=$DB  port=$PORT"
exec "$NODE" "$ENGINE" --db "$DB" --port "$PORT"
