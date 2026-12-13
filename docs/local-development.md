# Authenticated local development

This is the startup, sign-in, and troubleshooting guide for the supported native
app (`apps/ios/ZineNative.xcodeproj`, scheme `ZineNative`, bundle `app.zine.native`).
The app signs in with Clerk and sends requests to the two backends in this
worktree. Rebuilt paths call `apps/api` at `/v1`, including the share extension.
Existing paths such as standalone Search call `apps/worker` at `/api/v1`.

## Choose a development mode

- **Headless business logic:** run `bun run test:native:core` and
  `bun run native:agent scenario run all`. These use isolated fixtures and need
  no Simulator, Worker, login, or production data.
- **Native integration and UI:** start the stack below and use computer use
  directly in Apple Simulator. This is the normal manual verification flow.
- **Optional Debug command bridge:** follow [the native CLI quickstart](native-cli-development.md#switch-to-the-running-app).
  It requires explicit activation and a localhost Worker. It does not enter
  credentials or replace manual gesture/rendering verification.

## Start the native development stack

From the repository root, with Bun 1.3.4, Node 22, macOS, and Xcode available:

```sh
bun install
ZINE_DEV_HOST=localhost bun run dev:worktree
```

Startup builds, installs, and launches the Debug app and opens Apple Simulator.
Each backend uses its own local state:

- **New API.** Startup starts `apps/api local:dev` with a cleaned copy of the
  nightly backup. If the local token is absent and `CLOUDFLARE_API_TOKEN` is
  available, it attempts `bun run --cwd apps/api local:pull`. If startup reports
  the copy is missing, provision it according to the
  [API environment guide](../apps/api/docs/environments.md#local-development).
  Existing local changes are kept. `ZINE_NEXT_API_PORT` sets the preferred
  loopback port.
- **Legacy Worker.** Startup provisions sanitized production D1 and referenced
  article bodies if local state is absent. First provisioning requires
  Cloudflare access and can take several minutes. It keeps compatible existing
  data and applies local migrations. See [refresh and cleanup](#refresh-and-cleanup)
  for incompatible state. `ZINE_WORKER_PORT` overrides the Worker port.

The default device is `iPhone 17 — Zine`. It must already exist in
`xcrun simctl list devices available`. Use `ZINE_SIMULATOR_UDID` or
`ZINE_SIMULATOR_NAME` for a dedicated alternate when another task owns it.
`localhost` is the simplest Simulator setup and is required for the optional
Debug bridge. Without the host override, startup prefers Tailscale when available
and starts a proxy for **legacy Worker** access from a physical device.
`ZINE_API_PORT` overrides that proxy port. The new API remains on Simulator
loopback. Use the [physical-device delivery skill](../.codex/skills/zine-mobile-preview-deploy/SKILL.md)
for explicit iPhone delivery.

Before making verification writes, confirm the launch script reports both
installed app URLs and the installed share extension's `/v1` URL match the
local targets printed by startup. The script sets the host-scoped HTTP allowance.
The checked-in native Clerk configuration works for this flow without a
`Local.xcconfig`. Rebuilt flows use the scoped local bearer in the loopback
Debug build after app sign-in. The bearer represents the owner of the cleaned
copy, which is independent of the app's Clerk subject. Keep it out of output.

To reuse the installed build, set `ZINE_SKIP_IOS_BUILD=1`. Startup checks the
same three installed URLs. To build against an already running stack, run
`bun run ios:simulator` with `ZINE_LOCAL_API_URL` and `ZINE_NEXT_LOCAL_API_URL`
set to the printed URLs and `ZINE_NEXT_API_LOCAL_TOKEN` supplied from the
worktree's `apps/api/.local-data/dev/token` file through the command environment.
That command builds, installs, and launches against the given URLs.
It leaves startup and data provisioning to `dev:worktree`.

## Sign in directly in Apple Simulator

1. Read the shared `agent-secrets` skill. Run `secretsctl current`,
   `secretsctl metadata zine.test`, and `secretsctl check zine.test` to confirm the
   allowlisted Bitwarden profile and credential names without retrieving values.
2. Select the Apple Simulator app with the native computer-use tool and read its
   current documentation. Confirm the correct device window and foreground Zine
   app. Dismiss any first-run keyboard introduction and focus the email field.
3. Inspect the fresh native accessibility tree. Clerk's focused email field is
   exposed as a `(settable)` text field. Use its current element index with the
   native `setValue` action. Generic `typeText` left the field empty and `paste`
   timed out in the verified direct Simulator run; an attempted action is not
   proof that input reached iOS.
4. Retrieve the email with
   `secretsctl copy zine.test ZINE_TEST_USER_EMAIL --ttl 20`. In the same protected
   computer-use operation, read the clipboard into a temporary variable, clear
   the clipboard immediately, pass that value to `setValue`, and discard it.
   Do not split copying and reading across tool calls where the TTL can expire.
5. Inspect the resulting field state privately and report only whether entry
   matched and Continue is enabled. Click Continue, then refresh the native
   accessibility tree to locate the `(settable)` secure password field.
6. Repeat the protected transfer using
   `secretsctl copy zine.test ZINE_TEST_USER_PASSWORD --ttl 20` and the secure
   field's fresh index. Confirm Continue is enabled and submit. The same native
   `setValue` procedure was verified for both fields on 2026-09-27.
7. Confirm Zine leaves the Clerk screen and displays the authenticated app.
   Then confirm Home or Library loads local content. Authentication success and
   successful local API access are separate observations.

Keep credential values out of tool output, screenshots, files, and logs. Native
accessibility output can contain the email: inspect credential-bearing state with
output disabled and return only boolean checks or filtered control metadata.
Capture screenshots only after login. Never inject login credentials into the
whole development stack. Report MFA, provider rejection, or unavailable native
field controls without substituting fixtures or authentication bypass.

The legacy Worker export preserves the primary account's Clerk subject by default, matching
the allowlisted login. For an actual alternate account, set
`ZINE_LOCAL_USER_ID=user_...` consistently for refresh and startup. Obtain that
subject from the authenticated account. The Worker verifies JWTs and uses the
actual subject for ownership; it never aliases arbitrary users. Imported provider
connections have redacted credentials and remain expired, so account login does
not establish live provider-sync readiness.

## Verify and debug the running app

Use direct Simulator computer use for the relevant user journey and inspect the
visible result after each material interaction. Check the two preview switches
listed in the [iOS guide](../apps/ios/AGENTS.md) and exercise the path that uses
the intended backend. For adaptive navigation or reader changes, verify the
affected compact and wide layouts and the relevant Duo posture when available. For reader changes, exercise
populated Library → bookmark detail → article reader. Headless assertions,
remote commands, builds, installation, launch, and static screenshots are
separate evidence; they do not establish that gestures or rendering work.

| Symptom                                                                                              | Check or next action                                                                                                                                                       |
| ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Input action succeeds but a login field remains empty                                                | Reinspect the native field and use `setValue` with a fresh index. Keep credential-bearing output private.                                                                  |
| Clerk reports invalid credentials or requests MFA                                                    | Record the authentication response and resolve sign-in.                                                                                                                    |
| Home or Library cannot connect                                                                       | Confirm the preview switch, the relevant backend process, and the installed URL. For `/v1`, also check that startup loaded the cleaned copy and supplied its local bearer. |
| Library is empty                                                                                     | For the rebuilt Library, check the cleaned `/v1` copy and its token owner. For legacy Library, match actual Clerk subject to local D1 `users` and `user_items`.            |
| Legacy snapshot state is incompatible or missing                                                     | Stop this worktree's stack and use the explicit legacy refresh below. It backs up existing state.                                                                          |
| Legacy snapshot import reports `duplicate column name: last_opened_at` or another migration conflict | Preserve staged state and logs, inspect the actual schema and migration ledger, and reconcile only verified applied changes locally. The failure occurs before login.      |
| Debug bridge identity is missing                                                                     | Check signed-in state, Debug Simulator build, explicit bridge activation, localhost Worker, and session expiry using the CLI quickstart.                                   |

Use [API operations](../apps/api/docs/operations.md) for `/v1` incidents and the
[observability skill](../.codex/skills/zine-observability/SKILL.md) for legacy
Worker failures. Report authentication, local data,
API target, automated checks, build, install, launch, computer-use interactions,
and visible final state separately.

## Refresh and cleanup

Stop this worktree's stack before replacing local data. For the cleaned `/v1`
copy, `bun run --cwd apps/api local:pull` fetches the latest backup and
`bun run --cwd apps/api local:reset` restores the pristine local copy. Use the
[API environment guide](../apps/api/docs/environments.md) for details. For the
legacy D1/R2 snapshot, explicitly refresh with:

```sh
bun run data:prod:local -- --yes --include-article-bodies
ZINE_DEV_HOST=localhost bun run dev:worktree
```

The script stages sanitized D1 and referenced v2/legacy article bodies, backs up
previous local Wrangler state under `.local-data/local-d1-backups`, then installs
it. It refuses to replace state while this worktree's Worker runs. Production
exports/downloads are read-only. Raw exports and temporary article downloads are
deleted after success or failure unless `--keep-raw` was explicitly requested;
remove retained raw artifacts after short-lived debugging. Sanitized SQL remains
under gitignored `.local-data/`. Use `--skip-restore` to inspect the sanitized
SQL without replacing local Wrangler state.

The normal stack requires a compatible snapshot with article bodies. Imports
without `--include-article-bodies`, old `dev-user-001` snapshots, wrong subjects,
and unrecognized state need explicit refresh. `dev:reset` backs up existing local
state after checking the Worker is stopped; the next start provisions anew.
Startup never unconditionally refreshes or copies another worktree's state.

Keep the stack alive for an ongoing development session. Otherwise stop its
orchestrator and confirm its new API, Worker, web, archive, and API-proxy ports
are released. SIGINT, SIGTERM, and SIGHUP stop only this invocation's tracked
service subtrees, native build, and API proxy, including non-TTY sessions. Do not use
blanket process-name kills. Apple Simulator and its signed-in app session can
remain open; local network access requires restarting the stack.

## Web authentication is a separate setup

For `apps/next-web`, follow the [API environment guide](../apps/api/docs/environments.md).
Its local Vite server forwards `/v1` requests using the cleaned local copy token.
The following Clerk setup is for the legacy `apps/web` app.

The production native Clerk key works in the native app but rejects localhost
browser origins. Web manual verification needs an approved local-origin Clerk
instance: configure `VITE_CLERK_PUBLISHABLE_KEY` in this worktree's
`apps/web/.env.local`, its matching `CLERK_JWKS_URL` for the local Worker, and a
snapshot owned by that instance's actual subject via `ZINE_LOCAL_USER_ID`.
The native app must use a matching `ZINE_CLERK_PUBLISHABLE_KEY` in
`apps/ios/Configuration/Local.xcconfig` if it shares that differently configured
Worker. Missing web configuration blocks web login; it does not establish a
native login failure.

Worker secrets are never copied from another worktree. Inject allowlisted
integration credentials only for the integration under test. Auth bypass remains
restricted to isolated automated tests (`ENVIRONMENT=test`,
`TEST_AUTH_BYPASS=true`, or mocked localhost web smoke tests with
`VITE_TEST_AUTH_BYPASS=true`), never manual native or web verification.
