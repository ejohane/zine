# MCP sign-in with Clerk OAuth

`/mcp` accepts three credentials: Zine API tokens (`zine2_…`), Clerk session tokens, and
Clerk OAuth access tokens. The third is how Claude, ChatGPT and other MCP clients connect
with the user's own sign-in instead of a pasted token. Source: `src/oauth.ts`.

## Flow

1. The client calls `/mcp` without a token and gets `401` with
   `WWW-Authenticate: Bearer resource_metadata="…/.well-known/oauth-protected-resource/mcp"`.
2. That metadata names the resource (`MCP_RESOURCE`) and Clerk (`AUTH_ISSUER`) as its
   authorization server, with scopes `bookmarks:read` and `bookmarks:write`.
3. The client reads Clerk's `/.well-known/oauth-authorization-server`, registers itself
   (DCR), and signs the user in with PKCE, sending `resource=<MCP_RESOURCE>`.
4. It calls `/mcp` with the Clerk access token. Zine requires the token's audience to be
   exactly `MCP_RESOURCE`, a `user_…` subject and a client ID, then grants:

   | OAuth scope       | REST capabilities                      |
   | ----------------- | -------------------------------------- |
   | `bookmarks:read`  | `library:read`, `subscriptions:read`   |
   | `bookmarks:write` | `library:write`, `subscriptions:write` |

   OAuth grants are delegated credentials like API tokens: they cannot manage tokens,
   provider connections, legacy export or account erasure.

## Configuration

- `MCP_RESOURCE` (var): `https://<host>/mcp`. Unset turns OAuth off: no metadata (404), no
  challenge and OAuth tokens are refused. Production, staging and branch previews set it.
- Clerk (Dashboard → Configure → Developers → OAuth applications → Settings): DCR on,
  PKCE required, **Include audience** on, consent screen on, custom scopes
  `bookmarks:read` and `bookmarks:write`.
- Token format:
  - **JWT access tokens**: verified against Clerk's JWKS. No secret needed. A revoked
    grant stays usable until its token expires.
  - **Opaque access tokens** (`oat_…`): verified with Clerk's API, which needs the
    `CLERK_SECRET_KEY` Worker secret (`bunx wrangler@4.158.0 secret put CLERK_SECRET_KEY`).
    Without it these tokens get `503 auth_not_configured`. Results are cached for up to
    60 seconds per isolate, so a revocation takes effect within a minute.
