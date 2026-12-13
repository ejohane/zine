# Zine Agent Guide

## Ownership and working lanes

Erik owns product direction. In Erik’s designated Zine PM thread, use that thread for product decisions, priorities, and triage. Delegate implementation, verification, CI monitoring, and release execution to GPT-6.2 Sol subtasks. Bring back outcomes and decisions Erik needs to make. Other threads follow their own instructions.

- **Primary backend** is [`apps/api`](apps/api/AGENTS.md). Build new service capabilities on its `/v1` REST contract. Fresh API sessions read the [handoff](apps/api/docs/STATUS.md) and run `bun run doctor` from `apps/api`.
- **Supported iOS app** is [`apps/ios`](apps/ios/AGENTS.md), project `ZineNative.xcodeproj`, scheme `ZineNative`, bundle `app.zine.native`. Build new native features on `/v1` and extend that API when needed. Maintain remaining `/api/v1` callers until a migration is explicitly in scope.
- **Legacy maintenance** covers `apps/worker`, its `/api/v1` contract, and `apps/web`. Follow the [legacy local setup](docs/local-development.md), [web design system](docs/web/design-system.md), and [web test guide](docs/web/testing.md) for those paths. Use the [Next iOS prototype](apps/next-ios/AGENTS.md) and [Next web experiment](apps/next-web/AGENTS.md) only for explicit work on those surfaces.

## Develop and verify

Use Bun 1.3.4 with the repo's hoisted linker and Node 22 from `.nvmrc`. Run `bun install` from the Turborepo root. Preserve existing worktree changes and match verification to the changed behavior.

| Lane                  | Checks and references                                                                                                                                                                                                                                                                                                              |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Primary API           | From `apps/api`, run focused tests and the package's lint, typecheck, test, and dry-run build gates as applicable. Follow the [environment guide](apps/api/docs/environments.md) for cleaned local and preview data.                                                                                                               |
| Native                | Start with `bun run test:native:core` and `bun run native:agent scenario run all` for headless logic. Use the `ZineNative` scheme for platform tests. Read the [native design system](apps/ios/DESIGN_SYSTEM.md) before UI work. Verify UI, navigation, lifecycle, and integration in Apple Simulator through direct computer use. |
| Legacy Worker and web | Use `bun run test:worker:ci`, `bun run test:web`, or the [web CI lanes](docs/web/testing.md) relevant to the change. The root `bun run test` covers the legacy Worker and web unit suites.                                                                                                                                         |
| Repository            | Honor [pre-commit](.husky/pre-commit), [pre-push](.husky/pre-push), and [GitHub CI](.github/workflows/ci.yml). Use `git diff --check` and report what actually ran.                                                                                                                                                                |

Use [zine-local-development](.codex/skills/zine-local-development/SKILL.md) for local runtime work. The default live native entry point is `bun run dev:worktree`. The [worktree guide](docs/local-development.md) covers local URLs, cleaned data, authenticated verification, Simulator ownership, and shutdown. Report automated checks, build, install, launch, direct interaction, and observed UI as separate results.

## Ship and operate

Use [zine-ship](.codex/skills/zine-ship/SKILL.md) to merge a ready PR and verify the exact merge commit's workflows and any applicable deployment. For merged native product changes, use [zine-testflight](.agents/skills/zine-testflight/SKILL.md) to deliver the merged source to Erik Internal by default. Build and install locally on Erik's physical iPhone only on explicit request. Check the [internal release guide](docs/testflight-release.md) for the command, approval scope, and exact-build recovery.

Use [API operations](apps/api/docs/operations.md) for `/v1` releases and incidents, and [zine-observability](.codex/skills/zine-observability/SKILL.md) for legacy Worker, native, queue, and release diagnostics. Follow the repository skills for [daily editorial](.codex/skills/zine-daily-editorial/SKILL.md), [editorial experiments](.codex/skills/zine-editorial-experiment/SKILL.md), and [X timeline collection](.codex/skills/zine-x-timeline-collector/SKILL.md). Use the shared `agent-secrets` skill for credentials and keep values out of chat, logs, and repo files.
