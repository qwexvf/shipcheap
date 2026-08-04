# Deploy recipes

Concrete paths per target. Commands are the shape to expect — check `--help` if a flag looks
stale, since CLIs move faster than this file.

Rules that apply to every recipe:

- Long-running or watching commands go through `svc start <name> '<cmd>'`, never foregrounded.
- Secrets are set via the provider CLI, never committed, never echoed back.
- Stage config files individually; no `git add -A`.
- Deploy to a preview/staging target first where the provider has one.
- On card-backed providers, set the billing guardrail (§ Billing alerts) *before* the first
  deploy.

---

## Pre-deploy blockers — fix these first

Two bugs break more first deploys than anything else, and both are trivial to fix once seen.
The probe flags them; fix before deploying anywhere containerized.

**Hardcoded port.** Most container hosts (Cloud Run, Render, Fly, Railway) inject `$PORT` and
route to it. An app listening on a literal 3000 gets no traffic and often fails the health
check with no useful error.

```js
const port = Number(process.env.PORT) || 3000;   // env wins, literal is the local default
```
```go
port := os.Getenv("PORT"); if port == "" { port = "3000" }
```
```python
port = int(os.environ.get("PORT", 8000))
```

**Binding to localhost.** Inside a container, `127.0.0.1` is reachable only from that
container, so the platform's health check and router cannot connect. Bind all interfaces.

```
127.0.0.1:3000   ->   0.0.0.0:3000
localhost:3000   ->   0.0.0.0:3000
```

Cloud Run and Render will report an opaque "container failed to start and listen on the port"
for either of these. Check both before debugging anything else.

---

## Cloudflare Workers (stateless API)

```bash
npm i -D wrangler          # or: bun add -d wrangler
npx wrangler login
npx wrangler deploy --dry-run          # verify bundling before touching the account
npx wrangler deploy
npx wrangler secret put API_KEY
npx wrangler tail                      # live logs
```

`wrangler.toml` essentials:

```toml
name = "my-api"
main = "src/index.ts"
compatibility_date = "2026-01-01"
compatibility_flags = ["nodejs_compat"]   # only if you actually need Node built-ins
```

Watch for: bundle size limits, no filesystem, CPU cap on free. If `--dry-run` shows a native
module or a Node built-in you cannot polyfill, stop — this is the wrong target.

## Cloudflare Pages (static / SPA / game export)

```bash
npx wrangler pages deploy ./dist --project-name my-app
```

For threaded WASM (Godot, Unity, ffmpeg.wasm) add `dist/_headers`:

```
/*
  Cross-Origin-Opener-Policy: same-origin
  Cross-Origin-Embedder-Policy: require-corp
```

Without those two headers a threaded export fails to boot with a `SharedArrayBuffer` error.
Also check per-file size caps against your `.wasm`/`.pck`.

## Cloudflare D1 + R2 bindings

```bash
npx wrangler d1 create my-db
npx wrangler d1 migrations apply my-db --remote
npx wrangler r2 bucket create my-assets
```

```toml
[[d1_databases]]
binding = "DB"
database_name = "my-db"
database_id = "..."

[[r2_buckets]]
binding = "ASSETS"
bucket_name = "my-assets"
```

Apply migrations to `--local` first, then `--remote`. Free-tier row-write caps are per day —
a bulk import can consume the whole allowance in one shot; batch and check usage after.

## Cloudflare Durable Objects (websockets, rooms, shared state)

The free stateful option. Use `webSocketAccept` hibernation APIs so idle connections do not
burn duration.

```toml
[[durable_objects.bindings]]
name = "ROOM"
class_name = "Room"

[[migrations]]
tag = "v1"
new_sqlite_classes = ["Room"]   # SQLite-backed class — required for the free plan
```

One DO instance per room/entity; route by `idFromName(roomId)`. Verify free-plan DO
availability before promising it.

## Cloudflare Cron

```toml
[triggers]
crons = ["0 3 * * *"]
```

Handle it in `scheduled(event, env, ctx)`. Free, and far cheaper than keeping a VM alive.

## Google Cloud Run (container, any language)

```bash
gcloud auth login
gcloud config set project <project>
gcloud run deploy my-svc \
  --source . \
  --region <region> \
  --allow-unauthenticated \
  --min-instances 0 \
  --max-instances 3 \
  --memory 512Mi
gcloud run services update my-svc --set-secrets=API_KEY=api-key:latest
gcloud logging read "resource.type=cloud_run_revision" --limit 50
```

`--min-instances 0` is what keeps it free — anything above zero bills continuously.
`--max-instances` caps the blast radius if something loops. Artifact Registry storage for
built images bills separately; prune old images. Set log retention explicitly.

## Oracle Cloud Always Free VM

Console work, so expect friction. Order:

1. Pick the home region carefully — it is permanent.
2. Create an Ampere A1 instance (Ubuntu LTS). On "Out of host capacity", retry over hours or
   pick a quieter availability domain. This is normal, not a misconfiguration.
3. Upload an SSH key at create time; there is no easy recovery path without it.
4. Open ports in **both** places, or nothing will connect:
   - OCI VCN security list / NSG: ingress for 80, 443 (and your app port if not proxied).
   - The instance firewall itself — Oracle images ship with restrictive iptables:
     ```bash
     sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
     sudo netfilter-persistent save
     ```
   Forgetting the second step is the classic multi-hour debug.
5. Supervise the process (`systemd` unit or Docker with `--restart=always`).
6. TLS via Caddy (automatic certs) or certbot.
7. Keep it non-idle if you care about reclamation risk; take backups you actually restore-test.

Good target for BEAM apps, game servers, raw TCP/UDP, and self-hosted Postgres.

## Render

```bash
# render.yaml, committed
services:
  - type: web
    name: my-api
    env: docker
    plan: free
    healthCheckPath: /healthz
```

Push to the connected branch to deploy. Accept the ~15min idle spin-down and slow cold start,
or add an external ping (and note that pinging to defeat spin-down burns instance-hours).
**Do not use free Render Postgres for anything you want to keep** — pair with Neon or Supabase.

## Fly.io

Price this as paid unless the account has a verified free allowance.

```bash
fly launch --no-deploy
fly secrets set API_KEY=...
fly deploy
fly logs
fly scale count 1
```

`fly.toml` with `min_machines_running = 0` and auto-stop keeps cost near the floor. Best
technical fit for websocket/BEAM apps if the user will pay ~$5/mo.

## Vercel (non-commercial only)

```bash
npx vercel        # preview
npx vercel --prod
npx vercel env add API_KEY production
```

Confirm the project is genuinely non-commercial first. Check the framework adapter matches
the runtime, and watch function duration limits on Hobby.

## Netlify

```bash
npx netlify deploy            # draft
npx netlify deploy --prod
npx netlify env:set API_KEY ...
```

Build minutes are usually the binding limit. If the build is heavy, build in CI and deploy the
artifact directory with `--dir` to skip Netlify's builders entirely.

## Deno Deploy

```bash
deno install -A jsr:@deno/deployctl
deployctl deploy --project=my-proj main.ts
```

Web APIs only. Great for small TypeScript APIs and webhooks.

## AWS Lambda (near-zero cost path)

Use a Function URL, not API Gateway — API Gateway is where the bill comes from.

```bash
aws lambda create-function-url-config --function-name my-fn --auth-type NONE
aws logs put-retention-policy --log-group-name /aws/lambda/my-fn --retention-in-days 7
```

Set log retention or CloudWatch storage accumulates indefinitely. Avoid VPC-attached
functions on a free budget (NAT gateway is expensive and not free-tier).

## GitHub Pages (static)

Actions workflow with `actions/deploy-pages`, or push to `gh-pages`. Static only; SPA
routing needs a `404.html` fallback.

## GitHub Actions as a free cron runner

```yaml
on:
  schedule:
    - cron: "0 3 * * *"
  workflow_dispatch:
```

Free minutes on public repos. Note scheduled workflows get disabled after ~60 days of repo
inactivity — `workflow_dispatch` gives you a manual kick.

---

## Databases

### Neon

```bash
npx neonctl auth
npx neonctl projects create --name my-app
npx neonctl connection-string main
```

Autosuspend after idle → expect a first-request latency spike, not data loss. Use a pooled
connection string from serverless runtimes; direct connections exhaust quickly. Branch per
preview deploy.

### Supabase

```bash
npx supabase login
npx supabase link --project-ref <ref>
npx supabase db push
```

⚠ Free projects **pause after ~7 days idle** and need a manual resume in the dashboard. If the
app must survive a quiet week, either keep it warm with a scheduled query or choose Neon. Best
value when you also want auth, storage, and realtime from the same free plan.

### Turso

```bash
turso db create my-db
turso db show my-db --url
turso db tokens create my-db
```

Good for per-tenant databases and edge reads. Verify current limits — this pricing has moved.

### Upstash Redis

```bash
# create via dashboard, then use the REST URL/token
UPSTASH_REDIS_REST_URL=... UPSTASH_REDIS_REST_TOKEN=...
```

HTTP-based, so it works from Workers and other isolate runtimes where a TCP Redis client
cannot connect. Per-request billing — a chatty polling loop is what blows the allowance.

---

## Self-hosted via Cloudflare Tunnel

Genuinely $0 with no vendor quota, if the user has a machine that stays on.

```bash
cloudflared tunnel login
cloudflared tunnel create my-app
cloudflared tunnel route dns my-app app.example.com
cloudflared tunnel run --url http://localhost:3000 my-app
```

Run it under `svc` or systemd. No inbound ports opened, TLS handled at the edge. Trade-off is
the user's own uptime and bandwidth — say that plainly before recommending it for prod.

---

## Billing alerts

Do this before the first deploy on anything card-backed. Threshold low enough that the alert
fires while the amount is still trivial.

**GCP** — budget with alert thresholds, then verify scale-to-zero is intact:

```bash
gcloud billing budgets create \
  --billing-account="$(gcloud billing accounts list --format='value(name)' | head -1)" \
  --display-name="freetier-guard" \
  --budget-amount=5USD \
  --threshold-rule=percent=0.5 --threshold-rule=percent=0.9
gcloud run services describe my-svc --region <region> \
  --format='value(spec.template.metadata.annotations["autoscaling.knative.dev/minScale"])'
```
Empty or `0` is what you want. Anything else bills continuously.

**AWS** — zero-spend alert plus log retention (logs are the silent accumulator):

```bash
aws budgets create-budget --account-id "$(aws sts get-caller-identity --query Account --output text)" \
  --budget '{"BudgetName":"freetier-guard","BudgetLimit":{"Amount":"5","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}'
aws logs put-retention-policy --log-group-name /aws/lambda/my-fn --retention-in-days 7
```

**Oracle** — Budgets live under Billing & Cost Management in the console; set one on the root
compartment. Also confirm every instance shows the **Always Free eligible** badge; an instance
one shape-size outside the allowance bills at full rate with no warning.

**Cloudflare / Netlify / Deno Deploy / Vercel** — no card exposure on free plans; these
throttle or block rather than bill. No alert needed, which is exactly why they are the safe
place to experiment.

Tell the user the alert exists, its threshold, and where the spend dashboard is.

---

## Keep-alive (idle pause and spin-down)

Only install this when idle behavior actually breaks the use case, and only after saying what
it costs — on Render, pinging to defeat spin-down consumes the monthly instance-hour allowance
instead. Pick which limit to spend.

GitHub Actions as the free pinger. `workflow_dispatch` matters: scheduled workflows get
disabled after repo inactivity, and this is how you restart one.

```yaml
# .github/workflows/keepalive.yml
name: keepalive
on:
  schedule:
    - cron: "0 */6 * * *"
  workflow_dispatch:
jobs:
  ping:
    runs-on: ubuntu-latest
    steps:
      - run: curl -sSf --max-time 30 --retry 2 "${{ vars.HEALTH_URL }}" -o /dev/null
```

**Supabase** — an HTTP ping to the app does not count; the *database* must see activity. Query
it directly:

```yaml
      - run: |
          curl -sSf "${{ secrets.SUPABASE_URL }}/rest/v1/health_ping?select=id&limit=1" \
            -H "apikey: ${{ secrets.SUPABASE_ANON_KEY }}" -o /dev/null
```
Create a trivial table for this. Verify against current Supabase behavior — pause rules change,
and a wrong assumption here means the demo is down exactly when someone looks at it.

**Neon** — autosuspend costs a latency spike, not availability. Usually not worth pinging;
leave it suspended and accept a slow first request.

**Render** — cold start is the symptom; instance-hours are the currency. If the service must be
warm during business hours only, restrict the cron to those hours rather than every 6h.

---

## Teardown

Free tiers are per-account. An abandoned project keeps consuming the allowance the next one
needs, so teardown is part of delivery, not an afterthought.

Confirm with the user before running any of these — they destroy data.

```bash
# Cloudflare
npx wrangler delete                              # the Worker
npx wrangler pages project delete my-app
npx wrangler d1 delete my-db                     # destroys the database
npx wrangler r2 bucket delete my-assets          # must be emptied first

# Cloud Run
gcloud run services delete my-svc --region <region>
gcloud artifacts docker images list <repo>       # then delete images; storage bills separately

# Render / Fly / Vercel / Netlify
# Render: delete the service in the dashboard (no destroy verb in the CLI)
fly apps destroy my-app
npx vercel remove my-project
npx netlify sites:delete --site-id <id>

# Databases
npx neonctl projects delete <project-id>
turso db destroy my-db
# Supabase: delete the project in the dashboard

# Oracle: terminate the instance AND delete the boot volume — a retained boot volume
# keeps consuming the Always Free block-storage allowance after the VM is gone.
```

Then check the account is actually clean: list remaining resources per provider and confirm the
allowance is released. The Oracle boot volume and Artifact Registry images are the two things
that routinely survive a "deleted" project.

---

## Custom domain

Free tiers generally allow custom domains and issue TLS automatically. Two caveats worth
checking before promising it: wildcard certificates are sometimes paid-only, and apex/root
domains need ALIAS/ANAME or the provider's own nameservers because CNAME at apex is invalid.

```bash
npx wrangler pages deployment list              # then attach the domain in the dashboard
fly certs add app.example.com                   # after pointing DNS
gcloud run domain-mappings create --service my-svc --domain app.example.com --region <region>
dig +short app.example.com                      # verify propagation before debugging TLS
```

Wait for propagation before concluding TLS is broken — issuance usually blocks on DNS.

---

## Post-deploy verification (every target)

```bash
curl -sS -o /dev/null -w '%{http_code} %{time_total}s\n' https://<url>/healthz
```

Then check, in order:

1. Health endpoint returns 200 with sane latency.
2. A request that touches the database succeeds (not just the static route).
3. Cold start: wait past the idle threshold, hit it again, measure. Report the real number.
4. Secrets resolved — no placeholder or `undefined` in responses or logs.
5. Custom domain and TLS if configured.
6. The provider's usage dashboard, so the user knows where to watch the binding quota.

Report the measured numbers, not the expected ones.
