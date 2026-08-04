# Provider knowledge

**This file deliberately contains almost no quota numbers.**

Quotas are the fastest-decaying fact in hosting — they get cut, renamed, and retired with no
notice, and a skill that recites stale numbers is worse than one that admits it does not know.
What *does* age well is structural: what a runtime can and cannot do, which terms of service
disqualify a use case, and which "free" tiers are traps. That is what lives here.

**Numbers come from a live lookup, every time. See § Verification protocol.**

---

## Verification protocol

Do this before quoting any limit to the user. Stop at the first source that answers.

1. **free-for.dev** — one fetch, covers most providers, community-maintained, and its
   inclusion rule is exactly the distinction that matters here: a free *tier*, not a free
   *trial*, and time-boxed offers must last at least a year.

   ```
   WebFetch https://raw.githubusercontent.com/ripienaar/free-for-dev/master/README.md
   ```
   The README is large. Fetch it with a prompt naming the specific providers you shortlisted
   so the answer comes back scoped, e.g. "list the current free tier limits stated for
   Cloudflare Workers, Neon, and Oracle Cloud."

2. **The provider's own limits page** — authoritative, but often client-rendered, so WebFetch
   may return an empty shell. Prefer docs subdomains over marketing pages; docs are usually
   static markdown-rendered and fetch cleanly. `developers.cloudflare.com/*/platform/limits`
   works; a `/pricing` page frequently does not.

3. **The user's own dashboard or CLI** — the only source that reflects *their* account, which
   is what actually matters when grandfathered allowances or existing usage are in play.
   ```bash
   npx wrangler whoami          # Cloudflare: account + plan
   gcloud billing accounts list # GCP: is billing enabled, which account
   fly orgs list                # Fly: does this org have a legacy allowance
   ```

**If all three fail:** say so plainly. "I could not verify current limits for X; the shape is
Y but the numbers may have moved" is an acceptable answer. Inventing a number is not. Never
present a remembered quota as a verified one — if asked where a number came from, be able to
name the source and when you fetched it.

---

## Route by constraint, not by language

This table is the core of the skill and it decays slowly, because it is about what runtimes
*are*, not what they cost.

| Need | Works on free tiers | Ruled out |
|---|---|---|
| Static assets | Cloudflare Pages, Netlify, GitHub Pages, Vercel Hobby (non-commercial) | — |
| Stateless HTTP, small CPU | Cloudflare Workers, Deno Deploy, Vercel/Netlify functions, Lambda, Cloud Run | — |
| Long CPU or long request | Cloud Run, Oracle VM, Render | Workers, edge functions |
| Websockets / SSE | Durable Objects, Render, Oracle VM, Cloud Run (streaming) | Workers `fetch` alone, Lambda |
| Stateful rooms / actors | Durable Objects, Oracle VM, Render | any purely stateless runtime |
| BEAM (Gleam/Elixir/Erlang) | Oracle VM, Render, Fly (paid) | isolate runtimes |
| Arbitrary binaries / container | Cloud Run, Oracle VM, Render | Workers, Pages, Deno Deploy |
| Raw TCP / UDP | Oracle VM (or any VM) | every serverless tier, no exceptions |
| Postgres | Neon, Supabase | — |
| SQLite-shaped | Cloudflare D1, Turso | — |
| Redis-shaped from an isolate | Upstash (HTTP-based) | TCP Redis clients on Workers |
| Media / object storage | Cloudflare R2 | S3-class egress pricing |
| Cron | Workers Cron Triggers, GitHub Actions schedule, Cloud Scheduler | — |
| GPU inference | nothing free for production | all of them |

Two questions decide most deploys: **does it hold long-lived connections?** and **does it need
a real container or VM?** Either "yes" eliminates the entire isolate category, which is
otherwise the most generous free compute available.

---

## Cloudflare

Best default when the app fits the isolate model. One CLI (`wrangler`) for everything, and the
paid upgrade is cheap — which matters more than the free quota, because it means being wrong
costs a few dollars rather than a migration.

- **Workers** — the binding constraint is **CPU time per invocation**, not wall-clock and not
  bandwidth. An app that awaits a slow upstream is fine; an app that does real computation is
  not. Paid lifts the CPU cap substantially.
- **Pages** — static hosting with no meaningful request cap. Build count and per-file size are
  the limits worth checking. Ideal for SPAs and WASM/game exports.
- **D1** (SQLite) — write throughput bites before storage does. Read-heavy apps fit well;
  bulk imports do not.
- **KV** — high read, low write, and **eventually consistent**. Never use it where a
  read-after-write must be correct.
- **R2** — **zero egress fees.** This is a pricing *model*, not a quota, so it is durable and
  it frequently decides the whole stack for media-heavy apps.
- **Durable Objects** — the only free path to stateful websocket coordination without renting
  a VM. Free-plan availability is limited to SQLite-backed classes and changed relatively
  recently: **verify before promising it.** Use hibernation APIs so idle sockets do not burn
  duration.
- **Queues, Containers, Hyperdrive** — assume paid unless verified otherwise.

Hard limits of the runtime: no filesystem, no native modules, no long CPU, Node built-ins only
via `nodejs_compat` and not all of them. Some npm packages simply will not run — find out with
`wrangler deploy --dry-run` before committing to this target.

## Oracle Cloud — Always Free

The only mainstream free tier that hands over real always-on VMs, with an Arm allowance large
enough to run serious workloads. The correct answer for BEAM apps, game servers, raw TCP/UDP,
and self-hosted databases. Also the highest-friction option here by a wide margin.

Costs that are not money:

- **Arm capacity is often unavailable.** "Out of host capacity" on instance create is normal
  in popular regions, sometimes for days. Plan retries or pick a quieter region.
- **Home region is chosen at signup and is permanent.**
- **Card verification is required** even for Always Free.
- **Idle Always Free compute can be reclaimed.**
- **Two separate firewalls.** OCI security lists *and* the instance's own iptables. Missing
  the second is the classic multi-hour debug.
- You now own a VM: patching, TLS, process supervision, backups, monitoring.

## Google Cloud Run

Underrated for free-tier work. Real containers, any language, scale-to-zero, handles streaming
and long requests that Workers cannot, cold starts in seconds rather than tens of seconds.

The risk is not the quota, it is the configuration. `--min-instances` above zero bills
continuously and silently. Artifact Registry storage for built images bills separately. Set
`--max-instances` to cap blast radius, and set billing alerts (§ Billing safety).

## Render

Pleasant to use, with two structural disqualifiers:

- Free services **spin down after idle** and cold-start slowly — tens of seconds. Unacceptable
  for user-facing traffic without a warm ping, and pinging to defeat spin-down burns the
  monthly instance-hour allowance instead. Pick your poison deliberately.
- **Free Postgres self-deletes** after a fixed window. This is a trap, not a tier. Pair Render
  compute with Neon or Supabase.

Good for: internal tools, cron-ish workers, demos where a cold start is acceptable.

## Fly.io

**The old free VM allowance was withdrawn for new organizations.** New accounts get trial
credit, then pay-as-you-go with a monthly floor. Some older orgs are grandfathered — check
with `fly orgs list` rather than assuming either way.

Do not present Fly as a free option unless verified for that specific account. Still the best
*technical* fit for websocket and BEAM apps; just price it as a few dollars a month.

## Vercel — Hobby

Excellent DX, and **Hobby prohibits commercial use.** That is a contractual limit, not a
technical one, so it does not show up in any quota check. If the app has revenue, clients, or
a business purpose, Vercel Hobby is disqualified regardless of fit — say this before the user
invests setup time.

Fine for personal projects, portfolios, prototypes. Check the framework adapter and function
duration cap.

## Netlify

**Build minutes are usually the binding limit,** not bandwidth — a heavy frontend build during
active development can consume the month in a week. Escape hatch: build in CI and deploy the
output directory, skipping Netlify's builders entirely. Function timeout is short.

## Deno Deploy

Near-zero setup, edge-deployed, generous request allowance. Constrained to Deno and web APIs.
Strong choice for small TypeScript APIs and webhook handlers.

## AWS Lambda

The compute allowance is one of the oldest and most stable in the industry. The compute is not
what generates surprise bills — the surroundings do:

- Use a **Function URL, not API Gateway.** API Gateway is the usual source of unexpected cost.
- **Set CloudWatch log retention explicitly** or logs accumulate and bill forever.
- **Avoid VPC-attached functions** on a free budget; NAT gateway is expensive and not free-tier.

## GitHub

- **Pages** — static only, zero-config for anything already on GitHub. SPA routing needs a
  `404.html` fallback.
- **Actions** — free minutes on public repos, and a genuinely reliable free **cron runner**.
  Scheduled workflows get disabled after a period of repo inactivity, so always add
  `workflow_dispatch` as a manual kick. Also the right tool for keep-alive pings.

## Databases

- **Neon** (Postgres) — **autosuspends when idle**, so expect a first-request latency spike.
  No data loss. Branching is genuinely useful for preview deploys. Use pooled connection
  strings from serverless runtimes; direct connections exhaust fast.
- **Supabase** (Postgres + auth + storage + realtime) — **free projects pause after roughly a
  week of inactivity and need a manual resume.** This is the single most common cause of "my
  free demo is broken on Monday." Mitigate with a scheduled query, or choose Neon. Unbeatable
  value when you also want auth and realtime from the same free plan.
- **Turso** (SQLite/libSQL) — many-databases model suits per-tenant designs and edge reads.
  Pricing has been reworked more than once; verify.
- **Upstash** — HTTP-based, so it works from isolate runtimes where a TCP client cannot.
  Per-request billing means a chatty polling loop is what blows the allowance, not data size.
- **PlanetScale** — killed its free tier and has changed direction since. Verify current state
  before mentioning it at all.

## Mobile / game clients

- **Expo EAS** — free tier gives limited build credits and a capped OTA-update audience. Local
  builds (`eas build --local`, `expo run:*`) sidestep build credits entirely and are usually
  the right free path. The app's *backend* is still a separate deploy question — clarify which
  one the user means.
- **Godot / Unity web exports** — static files, so Pages or GitHub Pages. Threaded builds
  **require** `Cross-Origin-Opener-Policy: same-origin` and
  `Cross-Origin-Embedder-Policy: require-corp` or the export will not boot. Wasm bundles are
  large: check per-file size caps and serve compressed. The multiplayer server is a separate
  problem — see the websockets and raw-socket rows above.

## Other worth knowing

- **Cloudflare Tunnel to a machine the user already owns** — genuinely $0, no vendor quota, no
  cold start, no open inbound ports, TLS at the edge. If the user has a homelab or an
  always-on desktop, this beats every hosted free tier for test and small-prod use. The
  trade-off is their own uptime and bandwidth; say that plainly.
- **Tailscale Funnel** — same idea, good for private and internal tools.
- **Hugging Face Spaces** — free CPU tier that sleeps when idle. Demos, not production.
- **Scaleway, Koyeb, Zeabur, Clever Cloud, Alwaysdata** — small free tiers that come and go.
  Only mention after verifying.

---

## Dead or trap tiers — check before ever recommending

- **Heroku free** — gone since 2022.
- **Glitch** — hosting shut down.
- **Deta** — shut down.
- **Fly.io free VM allowance** — withdrawn for new orgs.
- **Railway** — no perpetual free tier; one-time trial credit, then paid. Price it as paid.
- **PlanetScale free** — killed; current state unclear.
- **Render free Postgres** — exists but self-deletes. A trap, not a tier.
- **Vercel Hobby for commercial use** — technically works, contractually prohibited.
- **AWS / GCP / Azure "free trial credits"** — a 12-month clock, not a free tier. Distinguish
  *always free* from *trial* every single time. Conflating them is how a user gets a bill in
  month 13.

---

## Billing safety

Any provider that can bill real money needs a guardrail before the first deploy, not after the
first invoice. Applies to Oracle, GCP, AWS, Azure — anywhere a card is on file and a
misconfiguration can exceed the free allowance.

- Set a budget alert at a low threshold (a couple of dollars) so the alert fires long before
  the amount matters.
- Cap horizontal scale explicitly (`--max-instances`, instance count limits).
- Prefer scale-to-zero defaults; never leave a minimum-instance setting above zero unless the
  user chose it knowing the cost.
- Tell the user where the spend dashboard is and that the alert exists.

See `recipes.md` § Billing alerts for commands.

---

## Costing a recommendation

Always give three things. Two of them are not numbers.

1. **The $0 case** — what the user pays at expected usage. If it is not actually zero, say so.
2. **The first cliff** — which quota runs out first, roughly when, and what the next step
   costs. A few dollars (Cloudflare, Railway, Fly) is mild. An Oracle instance nudged out of
   Always Free, or Lambda plus API Gateway plus NAT, is not.
3. **The failure mode at the cliff** — throttle, hard error, silent degradation, or a bill.
   **A tier that throttles is safe to test on. A tier that bills is not.** This distinction
   matters more than the quota size and it is the one users never think about.
