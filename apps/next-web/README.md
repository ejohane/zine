# Zine Next — connected web experiment channel

Open **https://myzine.app/** and sign in with your existing Zine
account. Safari → Share → Add to Home Screen installs this as a PWA. The Mac and
Tailscale are no longer required for the connected experience.

The clean bento feed is the web experiment channel; native iOS remains the
production client direction. This app now uses the independent production `/v1`
API. Old bundled examples and local mock edits are not imported or used as a
fallback when the API fails.

## Connected behavior

- Real Clerk browser sign-in; `/v1/me` confirms the session subject before opening
  the library. No shared PAT, password or private API key is embedded in the app.
- Real saved items, source artwork, format queries and opaque cursor pagination.
- Durable save with context/tags/collection; a persisted idempotency key survives
  interrupted acknowledgement and reload. Deliberate later saves use a new key.
- Item detail, notes, position, completion, archive and collection membership use
  real API operations. UI success follows server confirmation/readback.
- Retained article/transcript/thread text is fetched on request and rendered as
  text with its coverage/provenance. Originals and playback remain at the source.
- IndexedDB stores recently loaded sections, opened details and retained text per
  account. Offline writes are disabled. Sign-out clears private data; account
  changes clear the previous account's cache. Shell caching never includes API or
  authentication responses. Source artwork/media may need a connection.
- Source processing is asynchronous. A durable save is not a promise of extraction
  or AI success. Pending, processing, failed and unavailable states remain explicit.

## Hosting boundary

Since 19 Dec 2026 this is the app signed-in people get at **myzine.app**. The `myzine.app`
Worker (`apps/web`, `public-worker.ts`) keeps the public pages (About, Privacy, Terms), shared
zine and bookmark links and the iOS app association, and hands every other path to the
**separate `zine-next-web` asset Worker** through its `NEXT_WEB` service binding. There the app
is served at the root; its build files stay under `/next/`. The app calls the production API at
`api-next.myzine.app` across origins, so `https://myzine.app` is one of the API's authorized
parties and allowed origins. Pages at the old address, `api-next.myzine.app/next/`, redirect to
myzine.app (files there are still served, so installed copies can update). Branch previews still
serve the app at `<preview host>/next/` next to their own API. On myzine.app the service worker's
scope is `/`, but it leaves the public pages and links to the network; `/sw.js` there retires the
old app's service worker.

Using the API's existing production origin keeps Clerk session authorization and
CORS unchanged. The public shell contains no library snapshot. The old Tailscale
preview now offers a link to the connected app rather than attempting production
sign-in from an unconfigured domain.

## Development and deployment

From the repo root:

```sh
bun install
bun run --cwd apps/next-web test
bun run --cwd apps/next-web lint
bun run --cwd apps/next-web build
```

Merging to `main` publishes the app: `.github/workflows/next-web-release.yml` runs when the app,
`packages/next-ui`, `packages/next-design` or `bun.lock` change. It checks and builds, deploys the
`zine-next-web` Worker, then confirms production serves that build's `sw.js`. Run the workflow by
hand to republish. To deploy from a checkout instead (needs `CLOUDFLARE_API_TOKEN`):

```sh
bunx wrangler@4.158.0 deploy --config apps/next-web/wrangler.jsonc
```

Local development runs the real connected app against a cleaned local copy of
production data, never against production:

```sh
bun run --cwd apps/api local:pull   # once, and whenever you want fresher data
bun run --cwd apps/api local:dev    # local API on :8890
bun run --cwd apps/next-web dev     # app at http://localhost:5194/next/
```

The Vite dev server forwards `/v1` to the local API and signs each request in with
the local API token, so the browser needs no Clerk sign-in. That code exists only in
the dev server and `import.meta.env.DEV` branches; production builds keep Clerk and
the production origin. Production Clerk sign-in stays limited to the production origin.
Never bypass auth to make verification pass. Details, phone access over Tailscale and branch
previews: [../api/docs/environments.md](../api/docs/environments.md). Transport tests inject responses only in
isolated tests.

Reference-only native fixtures/artwork remain in source for design comparison;
`sync:native` refreshes those explicitly. They do not supply connected runtime data
and bundled reference artwork is removed from the production shell.

See [CONNECTED_VERIFICATION.md](CONNECTED_VERIFICATION.md) for current production
acceptance and the distinction between browser evidence and physical-phone proof.
