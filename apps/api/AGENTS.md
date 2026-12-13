# Zine API agent guide

`apps/api` owns Zine's primary `/v1` backend. Use it for new service and supported
native product work. Keep handoffs, verification evidence, and reproducible
commands in the repository.

## Starting a session

1. Read `docs/STATUS.md` for the last reviewed handoff and outstanding work.
2. Run `git status --short` and inspect the current checkout. Preserve existing edits.
3. From `apps/api`, run `bun run doctor` for bounded local and public HTTP checks.
   Verify authentication, provider behavior, and releases with the applicable checks below.
4. Read `docs/blueprint.md` and the source relevant to the task. For usage, read
   `docs/usage.md`; for proof, read `docs/verification.md` and artifact timestamps.
5. Continue the user's requested work. Check current code and deployed state before
   treating a handoff, historical test count or old artifact as current evidence.

## Boundaries

- `/v1` uses its own schema and Cloudflare resources. Preserve compatibility
  for remaining `/api/v1` callers and migrate them only within an explicit task.
  Keep legacy and primary runtime code, databases, queues, and buckets isolated.
  Existing accounts and credentials may be reused within authorization. Reserve
  the read-only `LEGACY_DB` binding for `src/legacy-sync.ts`; see [legacy sync](docs/legacy-sync.md).
- Platforms host original media. Zine owns references, private context, metadata,
  accessible retained text and derived understanding with provenance.
- Preserve the implemented privacy, idempotency, lifecycle, alias, subscription and
  generation-fencing invariants in the blueprint. Do not make tests pass by
  weakening auth, bypassing owner checks, overriding provider cooldowns or inventing
  inaccessible source material.
- Google authorization remains a distinct live acceptance item; public YouTube
  success or fixture API responses do not establish authorized pagination.
- Private snapshots/logs/exports live in ignored `.local-data/` and may not exist in
  another checkout. Public evidence belongs in `evidence/`, with scope and hashes,
  never raw credentials or private library content.
- Local development and agent experiments run against `bun run local:pull` data with
  `bun run local:dev`, and `bun run local:reset` between attempts. Never point local
  work, scripts or tests at production resources to get realistic data. To try a branch
  deployed, use a branch preview and a token from `bun run preview token <branch>`, never production. Full guide,
  including known pitfalls: `docs/environments.md`.
- Use the shared `agent-secrets` skill for credentials. Profile metadata and key
  names are safe to inspect; secret values do not belong in chat, logs, arguments
  or repo files. Do not assume an inherited legacy token authenticates this API.

## Working and verifying

Use Bun 1.3.4 and Node 22. `bun run test`, `typecheck`, `lint` and `build` are package
commands. The build is a Wrangler dry run. Focus checks on the changed behavior;
run required broader gates before release. Root instructions and applicable skills
still apply. No mobile verification is required for API-only work unless the user
explicitly includes mobile integration.

Use [API operations](docs/operations.md#deployments) for staging, production,
migrations, and recovery. `wrangler.jsonc` defines the production resources.
Matching pushes to main stage and promote the same source. Check both
environments' serving release SHA and deployment ID, and verify the affected
behavior with the applicable authenticated checks.

Useful existing commands, run from `apps/api`:

- `bun run doctor`: bounded startup check; no credentials needed.
- `bun run scripts/verify-deployment.ts`: inspect active Cloudflare version/bindings
  with the configured Cloudflare credential; writes a sanitized local artifact.
- `bun run cli help`: save/get/list/search and generic REST request syntax.
- `secretsctl run zine.test -- bun run cli list --limit 5`: authenticated live read
  after checking the approved profile; creates/closes a real Clerk session.
- `bun run scripts/write-architecture.ts`: regenerate the standalone guide from
  its renderer. Verify hosted/standalone equivalence when publishing it.

Some historical verification scripts require private input files or deliberately
mutate test data. Read them before use. Do not run every script as a generic check.

## Ending a session

Update `docs/STATUS.md` when decisions, release state, blockers or next actions
change. Link evidence instead of copying large logs. Record what changed, checks
actually completed, live vs fixture coverage, exact deployed version when relevant,
and any process that remains running. Leave a specific next action. Do not claim
production readiness or goal completion from stale artifacts or intent.
