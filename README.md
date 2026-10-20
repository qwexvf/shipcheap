# shipcheap

A Claude Code skill for getting an app online at $0. Use it for testing, or for production
small enough that free tiers really do cover it.

Running the deploy command is the easy part. Free-tier deploys usually die on a constraint
nobody read: a CPU cap measured per invocation, a database that deletes itself after 30 days, a
terms-of-service ban on commercial use, a region with no capacity left.

So the skill works in this order:

**profile the app → match constraints → present real trade-offs → verify the numbers → deploy**

## What it does

It reads the repo and works out what the app needs at runtime (long-lived connections, a real
container, persistent disk, a specific database dialect, heavy CPU, cron), then checks that
against what free tiers can provide. You get two or three combinations that differ in kind, not
just in detail, each with a cost:

- what runs where (compute / database / assets / cron)
- which quota runs out first, and roughly when
- cost at $0 usage, and cost after the first cliff
- **whether going over the quota throttles or bills.** A tier that throttles is safe to test
  on; a tier that bills is not
- the specific gotcha: idle pause, cold start seconds, capacity errors, data deletion

Then it deploys the one you pick and gives you the teardown commands.

## What it does not do

**It does not ship a table of free-tier quotas.** Quotas go stale faster than anything else in
hosting, and a skill that recites old numbers is worse than one that admits it doesn't know.

`references/providers.md` only holds things that age well: what a runtime *can't* do, which
terms of service rule out a use case, which "free" tiers are traps. Numbers come from a live
lookup every time, first from [free-for.dev](https://github.com/ripienaar/free-for-dev), then
the provider's docs, then your own account. If the lookup fails, the skill marks the numbers as
unverified instead of filling them in from memory.

## Coverage

Cloudflare (Workers, Pages, D1, R2, KV, Durable Objects), Oracle Cloud Always Free, Google
Cloud Run, Render, Fly.io, Vercel, Netlify, Deno Deploy, AWS Lambda, GitHub Pages and Actions,
Neon, Supabase, Turso, Upstash, Hugging Face Spaces, and self-hosting behind a Cloudflare
Tunnel.

It also knows the dead ones and the traps: Heroku free, Glitch, Deta, Fly's withdrawn VM
allowance, Railway's trial-not-tier, Render's self-deleting Postgres, and the difference
between *always free* and *12-month trial credits*. Knowing what not to recommend matters as
much as knowing what to recommend.

## Install

```bash
git clone https://github.com/qwexvf/shipcheap.git ~/src/shipcheap
ln -s ~/src/shipcheap ~/.claude/skills/freetier-deploy
```

The skill is named `freetier-deploy`, and that's the name Claude matches against. Keep the
symlink name even though the repo is called `shipcheap`.

Check that it loaded:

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

`scripts/probe.sh` works on its own, no Claude needed. In one pass it collects the signals that
decide a deploy: entrypoint shape, long-lived connections, database and migration layout,
writes to an ephemeral filesystem, in-memory shared state, heavy CPU dependencies, scheduled
work, build outputs, and secret *names*.

It also checks the two things that break more first deploys than all the quotas put together:

- **does the app read `$PORT`?** Cloud Run, Render, Fly and Railway inject it. A hardcoded port
  fails the health check with an unhelpful "container failed to start" error.
- **does it bind `0.0.0.0`?** Binding `127.0.0.1` inside a container makes it unreachable from
  the platform's router. Same unhelpful error, different cause.

For both, finding nothing is the result, so the probe says so instead of printing an empty
section.

## Guardrails

The skill will not:

- quote a limit it didn't look up during that session
- add a payment method or create a paid resource without asking
- deploy to a card-backed provider without setting a budget alert first
- force a bad fit just to keep the price at $0. If nothing free works, it says so and prices
  the cheapest real option

## Prior art

[free-for.dev](https://github.com/ripienaar/free-for-dev) is the data this skill relies on, and
it doesn't try to replace it. It lists 700+ services, is maintained by the community, and uses
the right rule for inclusion (a free *tier*, not a free *trial*). What it doesn't do is look at
your repo and figure out which of those services can run it. That's what this skill adds.

## License

MIT
