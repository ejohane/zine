# Zine Tech Stack

## Supported applications

| Application                    | Implementation                                    | Entry point                          |
| ------------------------------ | ------------------------------------------------- | ------------------------------------ |
| Native iOS and share extension | SwiftUI, ClerkKit, URLSession                     | `apps/ios/ZineNative.xcodeproj`      |
| Primary REST API               | Hono, Cloudflare Workers, D1, R2, Queues          | `apps/api`                           |
| Legacy web                     | React, Vite, Clerk, tRPC                          | `apps/web`                           |
| Legacy Worker                  | Hono, Cloudflare Workers, Drizzle, D1, R2, Queues | `apps/worker`                        |
| Editorial tooling              | Bun / TypeScript CLI                              | `apps/editorial`                     |
| X archive and collector        | Worker API and local collection tooling           | `apps/x-archive`, `apps/x-collector` |
| Browser capture                | Chrome extension                                  | `apps/chrome-extension`              |

The supported native app uses the primary [`/v1` REST API](../apps/api/README.md)
for new product work and retains `/api/v1` for remaining legacy features. The
legacy web app uses its existing tRPC boundary. The standalone prototypes and
experiments have their own [iOS](../apps/next-ios/AGENTS.md) and
[web](../apps/next-web/AGENTS.md) guides.

## Workspace tooling

- Bun 1.3.4 manages the workspace and hoisted dependency installation.
- Node 22 is pinned in `.nvmrc`.
- Turborepo runs package builds, development servers, lint, and typechecks.
- TypeScript uses the shared strict configuration in `tsconfig.base.json`.
- ESLint and Prettier provide JavaScript/TypeScript lint and formatting checks.
- `bun.lock` and the application manifests are the dependency version authority.

## Shared code

- `packages/shared`: domain types, schemas, and reusable utilities.
- `packages/design-system`: web foundations, recipes, and theme adapter.
- `packages/editorial-schema`: editorial contracts.
- `packages/x-archive-schema`: collection and archive contracts.

Native UI uses `apps/ios/ZineNative/Core/ZineTheme.swift` and the
[native design system](../apps/ios/DESIGN_SYSTEM.md). Web UI uses the
[web design system](web/design-system.md).

## Development and verification

`bun run dev:worktree` starts the primary API and legacy services and builds,
installs, and launches the native app in Simulator. See the
[local development guide](local-development.md) for the local API targets.

`bun run test` runs Worker and web tests. Native XCTest is run through the
`ZineNative` Xcode scheme. Web browser checks, editorial tests, and archive tests
have separate root commands. See [AGENTS.md](../AGENTS.md) for the current gates.

## Production

The [primary API release workflow](../apps/api/docs/operations.md#deployments)
stages and promotes matching changes to main. Separate workflows deploy the
legacy Worker and web app, the Next web experiment, previews, and the X archive.
The [shipping guide](../.codex/skills/zine-ship/SKILL.md) covers merge verification
and native delivery. For legacy provider connections and diagnostics see the
[provider connection guide](zine-provider-connections.md) and
[diagnostics guide](observability/agent-diagnostics.md).
