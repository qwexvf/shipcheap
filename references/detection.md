# Profiling an app

Goal: produce the profile table in SKILL.md Step 1. The probe script collects signals; this
file says how to read them and where the probe is not enough.

Bias: when a signal is ambiguous, **read the code**. A wrong profile produces a confidently
wrong recommendation, and the user only finds out mid-deploy.

## Read the entrypoint, not just the manifest

Manifests tell you the language. The entrypoint tells you the shape. Find where the process
starts and answer: does it listen forever, or does it handle one request and exit?

```bash
rg -n --max-count 2 'listen\(|ListenAndServe|serve\(|Deno\.serve|app\.run|uvicorn|fastapi|actix_web::HttpServer|axum::serve|Bandit|Plug\.Cowboy|mist\.new|wisp' <repo>
```

## Platform contract — check before anything else

Two mismatches break more first deploys than every quota combined, and both are one-line
fixes. The probe reports them under `PORT env` and `bind address`.

- **Does the app read `$PORT`?** Cloud Run, Render, Fly, and Railway inject it and route to it.
  A hardcoded literal port fails the health check with an opaque "container failed to start"
  error. If the probe prints the BLOCKER line, fix it before choosing a target — or choose a
  target that does not care (Workers, Pages, Deno Deploy have no port concept).
- **Does it bind `0.0.0.0`?** Binding `127.0.0.1` inside a container makes it unreachable from
  the platform router. Note the probe reports *every* localhost hit including docs, test
  scripts, and client-side code — only the server's own bind call matters. A client hardcoding
  `ws://127.0.0.1:3000` is a separate (real) problem: it needs the deployed URL injected at
  build time.

Fixes are in `recipes.md` § Pre-deploy blockers.

## Signal → conclusion

### Runtime constraint

| Signal | Conclusion |
|---|---|
| `wrangler.toml` / `wrangler.jsonc` | already targeting Workers; check compat flags and bindings |
| `Dockerfile` with a compiled binary | needs container or VM: Cloud Run, Oracle, Render |
| `mix.exs`, `rebar.config`, `gleam.toml` | BEAM — needs a long-lived process, no isolate runtime |
| `Cargo.toml` without `wasm32` target | native binary — container or VM |
| `go.mod` | container or VM by default; Cloud Run is the natural fit |
| native npm deps (`node-gyp`, `sharp`, `better-sqlite3`, `canvas`) | not an isolate runtime |
| `requirements.txt` / `pyproject.toml` with numpy/torch/pandas | container; torch means the image is huge, check registry storage |
| `.csproj`, `pom.xml`, `build.gradle` | container or VM; JVM/.NET memory floors matter on micro instances |

### Connections — the most important dimension

```bash
rg -n 'WebSocket|websocket|socket\.io|ws://|wss://|EventSource|text/event-stream|SSE|webtransport|RTCPeerConnection|net\.Listen|UdpSocket' <repo>
```

- Websockets or SSE with **few, coordinated** clients (rooms, matches, docs) → Durable
  Objects is the only free stateful option, otherwise a VM.
- Websockets that are just push notifications with no shared state → a hosted pub/sub (e.g.
  Supabase realtime) may remove the need for stateful compute entirely.
- Raw TCP or UDP (game netcode, custom protocol, MQTT) → **VM only**. No serverless tier
  offers this. Oracle Always Free is the realistic free answer.
- WebRTC → needs signalling (cheap, fits Workers/DO) and possibly a TURN relay
  (bandwidth-heavy, not free). Say so.

### State

```bash
rg -n 'DATABASE_URL|POSTGRES|MYSQL|MONGO|REDIS_URL|sqlite|libsql|createClient\(|new Pool\(|prisma|drizzle|sqlx|ecto' <repo>
rg -n 'fs\.writeFile|os\.MkdirAll|open\(.*[\"'\'']w|multer|upload|S3Client|PutObject' <repo>
```

- Migrations directory present → a real DB is required, not KV. Check the dialect; Postgres
  and MySQL are not interchangeable free tiers.
- Any write to local disk expecting persistence → flag it. Most free tiers are ephemeral.
  Either move it to object storage or the app needs a VM with a volume.
- In-memory maps/caches shared across requests (rate limiters, session stores, game state) →
  **breaks on any scale-to-zero or multi-instance runtime.** This is the most commonly missed
  incompatibility. Either move the state out or pick a single-instance VM / Durable Object.
- File uploads or user media → size and egress matter; R2's zero egress usually wins.

### CPU and duration

```bash
rg -n 'sharp|ffmpeg|puppeteer|playwright|chromium|pdfkit|libvips|tesseract|onnxruntime|transformers|torch|sentence-transformers' <repo>
```

Any of these means heavy CPU, a large image, or a headless browser — none fit isolate
runtimes, and headless Chromium usually does not fit micro VMs either (memory). Cloud Run
is normally the free-tier answer for image/PDF/scraping work.

Also look for long-running request handlers: report generation, batch import, LLM streaming
with slow upstreams. Compare against the target's request timeout.

### Scheduled work

```bash
rg -n 'cron|node-cron|schedule|APScheduler|celery|sidekiq|@daily|setInterval\(' <repo>
rg -n 'schedule:' <repo>/.github/workflows 2>/dev/null
```

Cron does not need always-on compute. Workers Cron Triggers or a GitHub Actions schedule is
free and reliable; do not size a VM for a nightly job.

### Frontend and build

- SPA build output (`dist/`, `build/`, `.output/public`) → static host.
- SSR framework (Next, Nuxt, SvelteKit, Remix, Astro SSR) → check for an adapter matching the
  target runtime *before* recommending it. A missing adapter is a hard blocker.
- `expo`/`react-native` in `package.json` → client ships through app stores or EAS; the
  deploy question is really about its backend. Confirm which one the user means.
- Godot/Unity web export (`.pck`, `.wasm`, `index.html` with an engine loader) → static host
  plus COOP/COEP headers.

### Traffic and secrets

Ask, do not guess: expected requests/day, concurrent users, whether traffic is bursty, and
whether this is a demo, an internal tool, or revenue-facing. The answer moves the
recommendation more than anything in the repo. Also confirm whether "small prod usage" means
commercial — that decides Vercel Hobby eligibility.

```bash
rg -n --no-heading '^[A-Z_]+=' <repo>/.env.example 2>/dev/null
```

Count the secrets and note any that are per-user or rotated — some free tiers cap secret
count or size.

## Existing deploy config

Check for prior attempts before proposing anything new — matching what is already there is
usually cheaper than a fresh stack.

```bash
ls -a <repo> | rg 'wrangler|fly\.toml|render\.yaml|vercel\.json|netlify\.toml|app\.yaml|Procfile|railway|docker-compose|k8s|helm|\.github'
```

## Multi-service repos

A monorepo often needs a *combination*: static frontend on Pages, API on Workers or Cloud
Run, DB on Neon. Profile each service separately, then look for shared constraints — if two
services must share in-memory state, they are one deployable, not two.

Enumerate services from `docker-compose.yml`, workspace globs, `turbo.json`, or top-level
directories with their own manifests. Say explicitly which service goes where; a table beats
prose here.
