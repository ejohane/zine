# Zine

Zine brings saved content and subscriptions into a native iOS reader and a web app.

## Repository structure

- `apps/ios`: supported SwiftUI iOS app and share extension (`app.zine.native`)
- `apps/api`: primary Cloudflare backend and `/v1` REST contract for new product work
- `apps/worker` and `apps/web`: legacy `/api/v1` services and web app
- `apps/next-ios` and `apps/next-web`: standalone prototype and web experiment
- `apps/editorial`: editorial generation and publishing CLI
- `apps/x-archive` and `apps/x-collector`: source archive and collection tooling
- `apps/chrome-extension`: browser bookmark capture
- `packages/*`: shared schemas, types, and web design system
- `docs/*`: architecture, product, and operational documentation

## Local development

Use Bun 1.3.4 and the Node 22 version pinned in `.nvmrc`:

```bash
bun install
ZINE_DEV_HOST=localhost bun run dev:worktree
```

The native worktree command selects ports, provisions compatible local data
when missing, and builds and launches the supported app in Apple Simulator.
It requires macOS and Xcode. See [local development](docs/local-development.md)
for the primary API and legacy services, data refresh, protected Clerk sign-in,
and cleanup. For API-only work and web experiment previews, follow the
[primary API environment guide](apps/api/docs/environments.md).

## Validation

- **Primary API:** From `apps/api`, run `bun run doctor` at startup, then the
  applicable `lint`, `typecheck`, `test`, and dry-run `build` scripts.
- **iOS:** Use `bun run test:native:core` and `bun run native:agent scenario run all`
  for headless checks, and the [native guide](apps/ios/README.md) for platform tests
  and direct Simulator verification.
- **Legacy Worker and web:** The root `bun run test` runs the Worker and web
  unit suites. See [web testing](docs/web/testing.md) for browser workflows.
- **Repository:** See the [agent guide](AGENTS.md) for checks by lane, Git hooks,
  and release verification. Use `bun run editorial:test` and
  `bun run x:archive:test` for those tools.

## Further guidance

- [Agent guide](AGENTS.md)
- [Native iOS](apps/ios/README.md)
- [Primary API](apps/api/README.md)
- [Tech stack](docs/zine-tech-stack.md)
- [Legacy domain and architecture](docs/zine-architecture.md)
- [Web testing](docs/web/testing.md)
