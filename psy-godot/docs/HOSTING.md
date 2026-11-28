# Hosting: secret.cesure.xyz

The downloaded game is offered on an invite-only page. Its AI voices and memories come from your computer, through Cloudflare. The API keys never leave your computer, and no one who isn't invited can reach anything.

```
invited player ── browser ──▶ secret.cesure.xyz ── Cloudflare Access (your invite list, email code)
                                 │ Worker "psy-secret"
                                 ├─ /               downloads page (latest Linux / Windows build, bundled with the Worker)
                                 ├─ /downloads/*    the zips
                                 └─ /link           "connect your game" → a signed token for that player
downloaded game ─────────────▶ secret.cesure.xyz/dapi/*  (token checked by the Worker; only the game's endpoints)
                                 │ + Access service token (a secret only the Worker holds)
                                 ▼
               psy-voice.cesure.xyz / psy-memory.cesure.xyz  (Access: that service token only)
                                 │ Cloudflare Tunnel (outgoing connection from your PC; no open ports)
                                 ▼
               your PC: voice director :8766 · memory proxy :8765  ← API keys in .env, never sent anywhere
```

**What protects what:**
- **The page and the downloads:** Cloudflare Access, which emails a one-time code only to addresses on your list. The Worker also checks Access's signed JWT itself, so if Access were ever misconfigured, those routes fail closed with a 404.
- **The game's API (`/dapi`):**
  - a per-player token, signed by the Worker and valid for 30 days, issued only after a signed-in player presses *Allow*;
  - only the game's endpoints are reachable, including the real phone; the session log (player descriptions) and test hooks are not. See `hosting/allowlist.json`.
- **Your computer:** the tunnel only reaches the two services, and only the Worker can open it (Access service token).
- **Your bill:**
  - one game at a time holds the AI voices; another game plays with the offline voices until they are free;
  - daily caps (`tools/hosting/hosting.env`), plus the director's per-session caps;
  - real phone calls (`VOICE_PHONE=bluetooth` in `hosting.env`; `none` turns them off): the spare phone paired with this computer dials out. Invitees enter a valid international number and confirm twice. To restrict destinations, set the optional comma-separated `PHONE_ALLOWED_NUMBERS` in `tools/voice_director/.env` and run `psy-services.sh up`. The default hosted settings allow one call at a time, up to 180 s each (`PHONE_MAX_CALL_SECONDS`), with no hourly cap (`PHONE_MAX_CALLS_PER_HOUR=0`). Your spare phone's number shows as the caller, and the calls use its plan.

Without internet, with your services off, or with the daily cap reached, the game silently uses its own offline voices and memory generator.

---

## One-time setup

You need Cloudflare with `cesure.xyz`, which you have. The commands run from `psy-godot/`. Steps marked ⓒ happen in the Cloudflare dashboard (**Zero Trust**, at one.dash.cloudflare.com).

### 1. Tools and logins on this computer

```sh
sudo pacman -S cloudflared
cloudflared tunnel login                           # browser: pick cesure.xyz → Authorize
(cd hosting/worker && npm ci && npx wrangler login) # browser: Allow
```

Both logins store their credentials in your home folder (`~/.cloudflared/cert.pem`, `~/.config/.wrangler`); they never go into the repo.

### 2. Worker storage and its secret

```sh
tools/hosting/setup.sh worker   # KV namespace (id → wrangler.toml), random LINK_SECRET
```

### 3. ⓒ Access: who may come in

Done for this account on 2026-11-05 (team `flat-tooth-bb3c.cloudflareaccess.com`; allowed: the two owner emails). To redo it by hand:

1. **Zero Trust → Integrations → Identity providers** (older layout: Settings → Authentication → Login methods): add **One-time PIN**.
2. **Zero Trust → Access → Applications → Add an application → Self-hosted**:
   - Name `psy`; Session duration `1 month`.
   - Public hostname: `secret.cesure.xyz` (path empty).
   - Policy: name `invited`, Action **Allow**, Include → **Emails** → your address (add more later here).
   - Identity providers: One-time PIN only. Save.
   - Open the app → **Overview**: copy the **Application Audience (AUD) Tag**.
3. **Add another application → Self-hosted**:
   - Name `psy desktop api`; hostname `secret.cesure.xyz`, **path `dapi`**.
   - Policy: name `game tokens`, Action **Bypass**, Include → **Everyone**. Save.
   - This lets the downloaded game through to `/dapi` only; the Worker checks each player's token there.
4. **Access → Service credentials → Service Tokens → Create**:
   - name `psy-worker`, duration *Non-expiring*.
   - Keep the page open: the Client ID and Secret are shown once.
5. **Add another application → Self-hosted**:
   - Name `psy origin`; hostnames `psy-voice.cesure.xyz` **and** `psy-memory.cesure.xyz`.
   - Policy: Action **Service Auth**, Include → **Service Token** → `psy-worker`. Save.
6. Your team domain is in **Zero Trust → Settings → Team domain** (`<team>.cloudflareaccess.com`).

Then on this computer:

```sh
tools/hosting/setup.sh access <team>.cloudflareaccess.com <AUD tag>
cd hosting/worker
npx wrangler secret put ORIGIN_CLIENT_ID --env=""       # paste the service token's Client ID
npx wrangler secret put ORIGIN_CLIENT_SECRET --env=""   # paste its Client Secret
cd ../..
```

### 4. The tunnel and the services

```sh
tools/hosting/setup.sh tunnel        # tunnel "psy", DNS for psy-voice / psy-memory, ~/.cloudflared/psy.yml
tools/hosting/psy-services.sh up     # installs and (re)starts psy-memory, psy-voice, psy-tunnel (systemd --user)
loginctl enable-linger $USER         # keep them running when you are logged out (once)
```

`up` exits after starting them: no terminal needs to stay open. Keys are read from
`~/.config/psy/memory_proxy.env` (OpenRouter; falls back to `tools/memory_proxy/.env`, or set
`PSY_MEMORY_ENV`) and `tools/voice_director/.env` (TTS). Both are kept at mode 600, never committed
or bundled into a build, and the services log key names only. Without an OpenRouter key the
memories and voices use their scripted fallbacks.

### 5. First release

```sh
tools/hosting/deploy.sh              # tests, Linux + Windows + macOS builds, upload, Worker deploy
```

Open https://secret.cesure.xyz in a private window. You should get Cloudflare's login, then a code by email, then the downloads page.

### 6. Automatic releases (optional)

1. Create a token: **My Profile → API Tokens → Create Token → Custom**.
   - Permissions: *Account · Workers Scripts · Edit*, *Account · Workers KV Storage · Edit*.
   - Account resources: your account.
2. Store it in GitHub without it ever being shown here:
   ```sh
   ! gh secret set CLOUDFLARE_API_TOKEN --repo Solus-QE/psy      # paste when asked
   ! gh secret set CLOUDFLARE_ACCOUNT_ID --repo Solus-QE/psy     # Account ID: dashboard → Workers & Pages (right side)
   ```

**Branch flow** (`.github/workflows/deploy.yml`):
- Work goes to the `test` branch. Every push there runs all the tests (no publish).
- When it's ready: `gh pr create --base main --head test`, check that the PR shows a green tick, and merge it on GitHub.
- The merge into `main` runs the tests again, then builds Linux, Windows and macOS and publishes them. Without the secrets it only runs the tests.
- Direct pushes to `main` are blocked by `.githooks/pre-push` once enabled (`git config core.hooksPath .githooks`, once per clone). GitHub can't enforce this itself on a free private repo.
- GitHub Actions on a private repo: 2,000 free minutes a month (a change costs roughly 20–25). If they run out, the workflow pauses until next month; nothing is billed unless you raise the spending limit.

---

## Day to day

| I want to… | do |
|---|---|
| invite someone | ⓒ Access → Applications → `psy` → Policies → `invited` → add their email. They open the site, get a code by email, download, and press *Connect to the voices* in the game (Esc). |
| remove someone | Remove their email from the policy (the page stops working for them at once). Then also: `cd hosting/worker && npx wrangler kv key put "revoked:<their email>" 1 --binding LINKS --remote`, which cuts their game off within a minute. |
| turn the AI off / on | `tools/hosting/psy-services.sh down` / `up`. Everyone keeps playing with the offline voices meanwhile. |
| see usage | `tools/hosting/psy-services.sh status` (today's model calls, TTS characters, memories) |
| change the limits | edit `tools/hosting/hosting.env`, then `psy-services.sh down && psy-services.sh up` |
| publish now | `tools/hosting/deploy.sh` (or merge a PR from `test` into `main` once step 6 is done) |
| redeploy only the site code | `tools/hosting/deploy.sh --worker-only` |
| test the Worker locally | `cd hosting/worker && npm test` (unit), `npm run dev` (local Worker on :8790 that signs you in as `dev@localhost`, against services on :8798 / :8799) |
| test an exported build locally | `PSY_SITE=http://127.0.0.1:8790 build/linux/psy.x86_64 -- --store=user://export_test.json`. Exported builds share the editor's save folder, so without `--store` they write to your real save. |

**macOS players:** the Mac build is a universal app (Apple Silicon and Intel) with a free
ad-hoc signature, not notarized (that needs a paid Apple Developer account). macOS refuses the
first launch; the player opens it once, then clicks **Open Anyway** in System Settings → Privacy &
Security. The downloads page says this. Needs macOS 11+ on Apple Silicon, 10.15+ on Intel.

**Playing yourself on this computer:**
- The editor and an unconnected game use your local services directly, as before.
- They share the "one game at a time" rule with remote players.
- `VOICE_LEASE_SECONDS=0` in `hosting.env` turns that rule off.

**Costs:**
- Cloudflare: everything runs on free plans with no payment method: Access (free up to 50 users), Workers and KV.
  - The builds are the Worker's own static files: each zip is split into parts of at most 20 MiB, and the Worker streams them back as one download. Each deploy replaces the previous build.
  - Past the free limits (100,000 Worker requests a day; a connected game uses about 240 an hour), requests fail until the next day. Nothing is ever billed.
  - Downloads can't resume if interrupted: a broken download starts again from zero.
- The model and TTS costs are yours, bounded by the daily caps.

**Privacy:**
- Descriptions players give on the in-game phone reach your computer (the memory generator and the voices). They are kept in each player's own game, and in your director's session logs (`tools/voice_director/.sessions/`) until someone uses *Forget everything* (`/v1/forget`), which clears all of those logs.
- Tell invitees this.
- Nothing is stored on Cloudflare except link codes for 5 minutes, and revocations.
