#!/usr/bin/env bash
# Start the local Breeze TTS 2 server (official breezeblue-ai/breeze-tts streaming API),
# bound to this machine only. One-time setup: see docs/VOICE_SYSTEM.md "Local voices: Breeze TTS 2".
#
#   BREEZE_HOME     the cloned breeze-tts repo        (default ~/breeze-tts)
#   BREEZE_PYTHON   its Python                        (default $BREEZE_HOME/.venv/bin/python)
#   BREEZE_MODEL    checkpoint dir or Hugging Face id (default BreezeBlue/breeze-tts-2)
#   BREEZE_PORT     port                              (default 7860, matches BREEZE_TTS_URL)
# Extra arguments go to the server, e.g. --revision <commit> to pin the weights.
set -euo pipefail
BREEZE_HOME="${BREEZE_HOME:-$HOME/breeze-tts}"
BREEZE_PYTHON="${BREEZE_PYTHON:-$BREEZE_HOME/.venv/bin/python}"
BREEZE_MODEL="${BREEZE_MODEL:-BreezeBlue/breeze-tts-2}"
if [ ! -d "$BREEZE_HOME/breeze_infer" ]; then
  echo "Breeze TTS code not found in $BREEZE_HOME (git clone https://github.com/breezeblue-ai/breeze-tts.git)" >&2
  exit 2
fi
cd "$BREEZE_HOME"
# Less fragmentation: on an 8 GB GPU the model fits with only a few MB to spare.
export PYTORCH_CUDA_ALLOC_CONF="${PYTORCH_CUDA_ALLOC_CONF:-expandable_segments:True}"
# BREEZE_MAX_SEQ_LEN shrinks the per-request cache (the server's default is 2048
# tokens; a 200-character line needs a few hundred). On an 8 GB GPU that is the
# difference between fitting and running out of memory. Unset = the server default.
if [ -n "${BREEZE_MAX_SEQ_LEN:-}" ]; then
  exec "$BREEZE_PYTHON" -c 'import sys, breeze_infer.api as api
api.MAX_SEQ_LEN = int(sys.argv.pop(1))
sys.argv[0] = "breeze_infer.api"
api.main()' "$BREEZE_MAX_SEQ_LEN" "$BREEZE_MODEL" --host 127.0.0.1 --port "${BREEZE_PORT:-7860}" "$@"
fi
exec "$BREEZE_PYTHON" -m breeze_infer.api "$BREEZE_MODEL" --host 127.0.0.1 --port "${BREEZE_PORT:-7860}" "$@"
