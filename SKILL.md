---
name: freetier-deploy
description: "Deploy an app on free tiers for testing or small production use. Reads the repo, infers what the app actually needs at runtime (stateless HTTP, websockets, always-on process, Postgres, object storage, cron, GPU), matches that against current free-tier offerings across Cloudflare, Oracle Cloud, Google Cloud Run, Render, Fly, Vercel, Netlify, Deno Deploy, Supabase, Neon, Turso, Upstash and others, presents 2-3 costed combinations, then executes the chosen deploy. Use when the user asks to deploy/host/ship something cheaply or for free, to put a prototype online, to find where an app can run at $0, to escape a hosting bill, or to pick between hosting providers."
version: 1.0.0
---

# Free-tier deployer

Get an app online for $0 (or near it), with the failure modes named up front.

The hard part is not running the deploy command. It is that free tiers are shaped very
differently from each other, most of them are *not* free in the way people assume, and the
thing that kills a free-tier deploy is almost always a constraint nobody read: a 10ms CPU
cap, a database that deletes itself after 30 days, a terms-of-service ban on commercial use,
a region with no capacity.

So the order is: **profile the app → match constraints → present real trade-offs → verify
the numbers → deploy.**

## Non-negotiables

1. **Never quote a limit you did not look up this session.** `references/providers.md`
   deliberately holds almost no quota numbers, because free tiers change faster than any file
   can track. Follow its § Verification protocol to fetch current numbers, and if the lookup
   fails, say the numbers are unverified rather than filling them in from memory. Several
   famous free tiers are dead — check § Dead or trap tiers before naming any provider.
2. **Never sign the user up for anything, add a payment method, or create a paid resource
   without explicit approval.** Several "free" tiers require a card on file, and some
   (Oracle, AWS, GCP) will happily bill for a resource one click outside the free allowance.
   Name the card requirement before the user starts.
3. **Set a billing guardrail before the first deploy on any card-backed provider.** Budget
   alert at a low threshold, explicit max-instance caps, scale-to-zero defaults. See
   `references/recipes.md` § Billing alerts. After the bill is not the time.
4. **Say the cliff out loud, including its failure mode.** Every recommendation states what
   happens at 10× expected traffic, what the first paid dollar buys, and — most importantly —
   whether exceeding the quota throttles or *bills*. A tier that throttles is safe to test on;
   a tier that bills is not.
5. **Commercial use.** If the user says "small prod usage", check the license terms.
   Vercel Hobby prohibits commercial use. That disqualifies it for anything revenue-adjacent
   regardless of how well it fits technically.
6. **Ask before spending the user's quota on a real deploy** if the target account already
   hosts something — free tiers are per-account, and a second project can starve the first.

## Step 1 — Profile the app

Run the probe to collect repo signals in one shot:

```bash
bash ~/.claude/skills/freetier-deploy/scripts/probe.sh <repo-path>
```

Then read `references/detection.md` and fill in this profile. Read code where the probe is
ambiguous — the profile is the whole basis of the recommendation, so guessing here poisons
everything downstream.

| Dimension | Values to decide between |
|---|---|
| Shape | static assets / stateless HTTP / long-lived process / scheduled job / desktop-or-mobile client only |
| Connections | plain request-response / websockets / SSE / raw TCP / WebRTC |
| State | none / KV / SQL / object storage / in-memory shared across requests |
| CPU per request | trivial (<10ms) / moderate / heavy or long-running (>30s) |
| Cold start tolerance | fine / annoying / unacceptable |
| Runtime constraint | runs on a JS/WASM isolate / needs a real container / needs a real VM / needs GPU |
| Egress | negligible / media-heavy |
| Regions | one is fine / needs multi-region |
| Secrets | count and whether any are per-user |

Two dimensions decide most of it: **long-lived connections** and **needs a real
container/VM**. Either one rules out the whole serverless-isolate category, which is
otherwise the most generous free tier available.

## Step 2 — Match

Read `references/providers.md`. Build candidate *combinations*, not single providers — a
typical free stack is compute + database + assets from three different vendors, because that
is where the free allowances are.

Aim for 2-3 candidates that differ in kind, not in detail:

- **The generous one** — most headroom, usually most constrained runtime (Cloudflare-shaped).
- **The unconstrained one** — a real VM or container, runs anything, less headroom and more
  ops (Oracle Always Free, Cloud Run).
- **The zero-effort one** — least setup, tightest ceiling (Pages/Netlify/Deno Deploy).

Reject candidates explicitly. "Not Workers, because the Gleam server holds websockets per
match and needs a BEAM process" is more useful than a silent omission.

### When nothing free fits

Some profiles have no free answer: GPU inference, sustained high egress, raw UDP at scale,
anything needing multi-GB RAM always-on. Do not stretch a bad fit to keep the $0 headline.

Say so directly, then give:

- **the cheapest real option**, priced monthly, and what it buys
- **the closest free thing that is not the same product** — a scaled-down demo, CPU inference,
  a self-hosted box behind a Cloudflare Tunnel, batch instead of realtime
- **what would have to change about the app** to make a free tier viable, if anything would

A clear "this costs $7/mo minimum and here is why" is a better outcome than a free deploy that
falls over in a week.

## Step 3 — Present

Use AskUserQuestion with one option per candidate. For each, in the description:

- what runs where (compute / DB / assets / cron)
- the binding limit, i.e. which quota runs out first and at roughly what usage
- cost at $0 usage, and cost after the first cliff
- setup cost: card required?, CLI to install, DNS work, expected minutes
- the specific gotcha (idle pause, cold start seconds, capacity errors, data deletion)

Do not pre-pick silently. If one candidate is clearly right, put it first and say why in one
line, but still show the alternatives — the user's constraints (existing accounts, region,
commercial use, patience for ops) are not fully visible from the repo.

## Step 4 — Verify before executing

Once the user picks:

1. Run the § Verification protocol in `references/providers.md` for that provider. Report which
   source answered and what it said. If nothing answered, say the numbers are unverified — do
   not backfill from this skill's prose.
2. Check what the user already has: CLI installed? logged in? existing project on the same
   account eating the same quota? Grandfathered allowance (`fly orgs list`)?
3. Confirm the card-on-file requirement is acceptable if there is one, and set the billing
   guardrail (`recipes.md` § Billing alerts) before creating anything.
4. State the plan in 3-5 lines and get a go-ahead before creating remote resources.

## Step 5 — Deploy

Follow the matching recipe in `references/recipes.md`. Rules while deploying:

- Long-running deploy/build commands go through `svc` (never foreground a watcher or a
  `compose up`), per the user's global instructions.
- Secrets go into the provider's secret store via CLI, never into a committed file. Never
  echo a secret value back into the transcript.
- Commit config files (`wrangler.toml`, `fly.toml`, `render.yaml`, `Dockerfile`) so the
  deploy is reproducible — but only stage the specific files, never `git add -A`.
- Deploy to a throwaway/preview target first where the provider supports it.

## Step 6 — Hand off

End with a short block the user can keep:

- live URL, and how to check health
- the quota that will run out first, plus where its usage dashboard is
- what to do when it runs out — the concrete upgrade or migration, priced
- how to roll back, and the **teardown commands** (`recipes.md` § Teardown) — free tiers still
  cost attention, and an abandoned project keeps eating a per-account allowance
- anything that will break on a timer (trial expiry, DB deletion date, idle pause) with the
  actual date, and the keep-alive if one was installed (`recipes.md` § Keep-alive)
- the billing alert you set, and where the spend dashboard is

## Sanity checks that catch most mistakes

- Did you verify limits this session, or recite them from the reference file? Say which.
- Does the DB pause or expire on inactivity? A weekend-idle demo that 500s on Monday is a
  failed deploy.
- Is the free compute in the same region as the free DB? Cross-region adds latency and
  sometimes egress cost.
- Does the framework's adapter actually exist for the chosen runtime? (Node APIs on
  Workers, native modules in an isolate, filesystem writes on read-only serverless.)
- Is anything writing to local disk expecting it to persist? Most free tiers have
  ephemeral filesystems.
- Free tier + custom domain: usually fine, but TLS/wildcards sometimes are not.
