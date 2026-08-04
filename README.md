# shipcheap

A Claude Code skill for getting an app online at $0 — for testing, or for production small
enough that free tiers genuinely cover it.

Running the deploy command is the easy part. What actually kills a free-tier deploy is a
constraint nobody read: a CPU cap measured per invocation, a database that deletes itself
after 30 days, a terms-of-service ban on commercial use, a region with no capacity left.

So the skill works in this order:

**profile the app → match constraints → present real trade-offs → verify the numbers → deploy**

## What it does

Reads the repo and works out what the app actually needs at runtime — long-lived connections,
a real container, persistent disk, a specific database dialect, heavy CPU, cron — then matches
that against what free tiers can actually provide. It comes back with two or three combinations
that differ in kind rather than in detail, each costed:

- what runs where (compute / database / assets / cron)
- which quota runs out first, and roughly when
- cost at $0 usage, and cost after the first cliff
- **whether exceeding the quota throttles or bills** — a tier that throttles is safe to test
  on, a tier that bills is not
- the specific gotcha: idle pause, cold start seconds, capacity errors, data deletion

Then it deploys the one you pick, and hands back the teardown commands.

## What it deliberately does not do

**It does not ship a table of free-tier quotas.** Quotas are the fastest-decaying fact in
hosting, and a skill that recites stale numbers is worse than one that admits it doesn't know.

`references/providers.md` holds only knowledge that ages well — what a runtime *can't* do,
which terms of service disqualify a use case, which "free" tiers are traps. Numbers come from a
live lookup every time, sourced first from
[free-for.dev](https://github.com/ripienaar/free-for-dev), then the provider's docs, then your
own account. If the lookup fails, the skill says the numbers are unverified rather than filling
them in from memory.

## Coverage

Cloudflare (Workers, Pages, D1, R2, KV, Durable Objects), Oracle Cloud Always Free, Google
Cloud Run, Render, Fly.io, Vercel, Netlify, Deno Deploy, AWS Lambda, GitHub Pages and Actions,
Neon, Supabase, Turso, Upstash, Hugging Face Spaces, and self-hosting behind a Cloudflare
Tunnel.

Including the ones that are dead or traps — Heroku free, Glitch, Deta, Fly's withdrawn VM
allowance, Railway's trial-not-tier, Render's self-deleting Postgres, and the difference
between *always free* and *12-month trial credits*. Not recommending something is as useful as
recommending it.

## Install

```bash
git clone https://github.com/qwexvf/shipcheap.git ~/src/shipcheap
ln -s ~/src/shipcheap ~/.claude/skills/freetier-deploy
```

The skill is named `freetier-deploy` — that's what Claude matches against, so keep the symlink
name even though the repo is `shipcheap`.

Verify it loaded:

```bash
bash ~/.claude/skills/freetier-deploy/scripts/probe.sh /path/to/your/repo
```

## Layout

```
SKILL.md                 workflow, and the rules that don't bend
references/
  providers.md           durable provider knowledge + verification protocol + trap list
  detection.md           repo signal -> runtime conclusion
  recipes.md             per-target deploy, billing alerts, keep-alive, teardown
scripts/probe.sh         one-shot repo signal dump (ripgrep, with a grep fallback)
```

## The probe

`scripts/probe.sh` is standalone — useful on its own, no Claude required. It collects the
signals that decide a deploy in one pass: entrypoint shape, long-lived connections, database
and migration layout, ephemeral-filesystem writes, in-memory shared state, heavy CPU
dependencies, scheduled work, build outputs, and secret *names*.

It also checks the two things that break more first deploys than every quota combined:

- **does the app read `$PORT`?** Cloud Run, Render, Fly and Railway inject it. A hardcoded port
  fails the health check with an opaque "container failed to start" error.
- **does it bind `0.0.0.0`?** Binding `127.0.0.1` inside a container makes it unreachable from
  the platform's router — same opaque error, different cause.

For both, finding nothing is the finding, so the probe says so explicitly rather than printing
an empty section.

## Guardrails

The skill will not:

- quote a limit it didn't look up during that session
- add a payment method or create a paid resource without asking
- deploy to a card-backed provider without setting a budget alert first
- stretch a bad fit to keep the $0 headline — if nothing free works, it says so and prices the
  cheapest real option

## Prior art

[free-for.dev](https://github.com/ripienaar/free-for-dev) is the data layer this leans on and
does not try to replace — 700+ services, community-maintained, with the right inclusion rule
(a free *tier*, not a free *trial*). What it doesn't do is look at your specific repo and work
out which of those services can actually run it. That's the gap here.

## License

MIT
