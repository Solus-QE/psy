#!/usr/bin/env bash
# Build the desktop game and publish it at secret.cesure.xyz.
#
#   tools/hosting/deploy.sh                  tests, Linux + Windows + macOS exports, upload, Worker deploy
#   tools/hosting/deploy.sh --skip-tests     (the GitHub workflow runs the tests itself)
#   tools/hosting/deploy.sh --worker-only    only redeploy the Worker (keeps the last local build)
#
# Needs `npx wrangler login` (or CLOUDFLARE_API_TOKEN + CLOUDFLARE_ACCOUNT_ID in CI)
# and the Godot 4.7.2 export templates (Linux, Windows, macOS).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
GODOT="${GODOT:-godot}"
WORKER="$ROOT/hosting/worker"
wr() { (cd "$WORKER" && npx --no-install wrangler "$@"); }
SKIP_TESTS=0; WORKER_ONLY=0
for a in "$@"; do
	case "$a" in
		--skip-tests) SKIP_TESTS=1 ;;
		--worker-only) WORKER_ONLY=1 ;;
		*) echo "unknown option $a"; exit 2 ;;
	esac
done
[ -d "$WORKER/node_modules" ] || (cd "$WORKER" && npm ci --silent)
if grep -q 'REPLACE_WITH' "$WORKER/wrangler.toml"; then
	echo "wrangler.toml still has placeholders: run tools/hosting/setup.sh worker / access first (docs/HOSTING.md)."
	exit 1
fi
(cd "$WORKER" && npm test --silent)

if [ $WORKER_ONLY -eq 0 ]; then
	if [ $SKIP_TESTS -eq 0 ]; then
		tests/run_all.sh deploy || { echo "Tests failed: not deploying (tests/results/deploy/)."; exit 1; }
	fi
	VERSION="$(date -u +%Y.%m.%d)-$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- . 2>/dev/null || echo "-dirty")"
	OUT="$ROOT/build/release"
	rm -rf "$OUT" build/macos && mkdir -p "$OUT" build/linux build/windows build/macos
	"$GODOT" --headless --path . --export-release "Linux" build/linux/psy.x86_64
	"$GODOT" --headless --path . --export-release "Windows" build/windows/psy.exe
	# macOS: Godot writes a zip holding psy-godot.app (universal, ad-hoc signed: free, no Apple account).
	"$GODOT" --headless --path . --export-release "macOS" build/macos/psy.zip
	python3 -c "import sys,zipfile; n=zipfile.ZipFile(sys.argv[1]).namelist(); sys.exit(0 if any('.app/Contents/MacOS/' in x for x in n) else 'macOS export has no .app bundle')" build/macos/psy.zip
	pack() { # zip one file, keeping it executable (no `zip` binary needed)
		python3 -c "import sys,zipfile,os
z=zipfile.ZipFile(sys.argv[1],'w',zipfile.ZIP_DEFLATED,compresslevel=9)
i=zipfile.ZipInfo(os.path.basename(sys.argv[2])); i.external_attr=0o755<<16; i.compress_type=zipfile.ZIP_DEFLATED
z.writestr(i,open(sys.argv[2],'rb').read()); z.close()" "$1" "$2"
	}
	pack "$OUT/psy-linux-$VERSION.zip" build/linux/psy.x86_64
	pack "$OUT/psy-windows-$VERSION.zip" build/windows/psy.exe
	cp build/macos/psy.zip "$OUT/psy-macos-$VERSION.zip"
	# The zips become the Worker's own static files: parts of at most 20 MiB
	# (Cloudflare's static-file limit is 25 MiB) and a manifest the Worker reads.
	rm -rf "$WORKER/dist" && mkdir -p "$WORKER/dist/downloads"
	python3 - "$OUT" "$WORKER/dist/downloads" "$VERSION" <<'EOF2'
import json, os, sys, time
out, dist, version = sys.argv[1], sys.argv[2], sys.argv[3]
PART = 20 * 1024 * 1024
files = []
for name in sorted(os.listdir(out)):
    if not name.endswith(".zip"):
        continue
    data = open(os.path.join(out, name), "rb").read()
    parts = []
    for i in range(0, len(data), PART):
        part = "%s.part%02d" % (name, len(parts))
        open(os.path.join(dist, part), "wb").write(data[i:i + PART])
        parts.append(part)
    files.append({"name": name, "label": {"linux": "Linux (x86_64)", "windows": "Windows (64-bit)", "macos": "macOS (Apple Silicon and Intel)"}[name.split("-")[1]],
                  "bytes": len(data), "size_mb": round(len(data) / 1048576, 1), "parts": parts})
json.dump({"version": version, "date": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()), "files": files},
          open(os.path.join(dist, "manifest.json"), "w"))
EOF2
	echo "Built $VERSION: $(ls "$OUT" | grep zip | tr '\n' ' ')"
elif [ ! -f "$WORKER/dist/downloads/manifest.json" ]; then
	# The builds are part of the Worker: deploying without them would remove the downloads.
	echo "No local build in hosting/worker/dist: run a full deploy (without --worker-only) first."
	exit 1
fi
wr deploy --env=""
echo "Live at https://secret.cesure.xyz"
