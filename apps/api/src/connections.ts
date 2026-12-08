import { Hono } from 'hono';
import { isDelegated } from './permissions';
import { z } from 'zod4';
import {
  all,
  ApiError,
  atomicOwnerWrite,
  operationGeneration,
  ownerGeneration,
  now,
  parseBody,
  stmt,
} from './lib';
import { ProviderError, providerJson } from './remote';
import type { AppEnv, Env } from './types';

export const googleCredentialSchema = z
  .object({
    clientId: z.string().min(1).max(1000),
    clientSecret: z
      .string()
      .min(1)
      .max(4000)
      .meta({ writeOnly: true, format: 'password' })
      .optional(),
    refreshToken: z.string().min(1).max(16000).meta({ writeOnly: true, format: 'password' }),
  })
  .strict();
export type ConnectionProvider = 'google' | 'spotify' | 'x';
export const CONNECTION_PROVIDERS: readonly ConnectionProvider[] = ['google', 'spotify', 'x'];
type Credentials = z.infer<typeof googleCredentialSchema> & {
  accessToken?: string;
  expiresAt?: number;
};
const encoder = new TextEncoder();
async function key(env: Env) {
  if (!env.CREDENTIAL_KEY)
    throw new ApiError(
      503,
      'credential_storage_unavailable',
      'Provider credential storage is not configured'
    );
  const bytes = Uint8Array.from(atob(env.CREDENTIAL_KEY), (c) => c.charCodeAt(0));
  if (bytes.length !== 32) throw new Error('Invalid credential key configuration');
  return crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
}
const base64 = (bytes: Uint8Array) =>
  btoa(Array.from(bytes, (c) => String.fromCharCode(c)).join(''));
/** Authenticated envelope binds ciphertext to its owner and provider. */
export async function sealCredentials(
  env: Env,
  owner: string,
  credentials: Credentials,
  provider: ConnectionProvider = 'google'
) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: encoder.encode(`zine-api:${provider}:${owner}`) },
    await key(env),
    encoder.encode(JSON.stringify(credentials))
  );
  return `1.${base64(iv)}.${base64(new Uint8Array(encrypted))}`;
}
export async function openCredentials(
  env: Env,
  owner: string,
  envelope: string,
  provider: ConnectionProvider = 'google'
): Promise<Credentials> {
  const [version, iv, data] = envelope.split('.');
  if (version !== '1' || !iv || !data) throw new Error('Invalid credential envelope');
  const decode = (text: string) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  const clear = await crypto.subtle.decrypt(
    {
      name: 'AES-GCM',
      iv: decode(iv),
      additionalData: encoder.encode(`zine-api:${provider}:${owner}`),
    },
    await key(env),
    decode(data)
  );
  return JSON.parse(new TextDecoder().decode(clear)) as Credentials;
}

/** Zine's own OAuth client for a provider, from deployment configuration. */
export function oauthClient(env: Env, provider: ConnectionProvider) {
  const [clientId, clientSecret] =
    provider === 'google'
      ? [env.GOOGLE_CLIENT_ID, env.GOOGLE_CLIENT_SECRET]
      : provider === 'spotify'
        ? [env.SPOTIFY_CLIENT_ID, env.SPOTIFY_CLIENT_SECRET]
        : [env.X_CLIENT_ID, env.X_CLIENT_SECRET];
  return clientId ? { clientId, clientSecret: clientSecret || undefined } : null;
}
export const TOKEN_ENDPOINTS: Record<ConnectionProvider, string> = {
  google: 'https://oauth2.googleapis.com/token',
  spotify: 'https://accounts.spotify.com/api/token',
  x: 'https://api.x.com/2/oauth2/token',
};
/**
 * POSTs a token grant. Google takes the client in the body; Spotify and X take a confidential
 * client as HTTP Basic and a public (PKCE-only) client as `client_id` in the body.
 */
export async function tokenGrant(
  provider: ConnectionProvider,
  client: { clientId: string; clientSecret?: string },
  grant: Record<string, string>
) {
  const form = new URLSearchParams(grant);
  const headers: Record<string, string> = {
    'content-type': 'application/x-www-form-urlencoded',
  };
  if (provider === 'google' || !client.clientSecret) {
    form.set('client_id', client.clientId);
    if (client.clientSecret) form.set('client_secret', client.clientSecret);
  } else
    headers.authorization = `Basic ${btoa(`${encodeURIComponent(client.clientId)}:${encodeURIComponent(client.clientSecret)}`)}`;
  const result = await providerJson<{
    access_token: string;
    expires_in: number;
    refresh_token?: string;
    scope?: string;
  }>(new URL(TOKEN_ENDPOINTS[provider]), undefined, {
    method: 'POST',
    headers,
    body: form.toString(),
  });
  if (!result.access_token || !result.expires_in)
    throw new ProviderError(`${provider}_invalid_token_response`, false);
  return result;
}
async function refresh(
  env: Env,
  provider: ConnectionProvider,
  credentials: Credentials
): Promise<Credentials> {
  // Connections made through Zine's own client store no secret; it stays in configuration.
  const configured = oauthClient(env, provider);
  const clientSecret =
    credentials.clientSecret ??
    (configured?.clientId === credentials.clientId ? configured.clientSecret : undefined);
  const result = await tokenGrant(
    provider,
    { clientId: credentials.clientId, clientSecret },
    { grant_type: 'refresh_token', refresh_token: credentials.refreshToken }
  );
  return {
    ...credentials,
    // X rotates refresh tokens; Google and Spotify usually do not. Keep the newest one.
    refreshToken: result.refresh_token ?? credentials.refreshToken,
    accessToken: result.access_token,
    expiresAt: Date.now() + result.expires_in * 1000,
  };
}
/** A fresh access token for the owner's connection, or null when there is none. */
export async function providerToken(
  env: Env,
  owner: string,
  provider: ConnectionProvider,
  force = false
): Promise<string | null> {
  const epoch = await operationGeneration(env, owner);
  if ((await ownerGeneration(env, owner)) !== epoch)
    throw new ApiError(409, 'account_data_erased', 'The account was erased during this request');
  const row = await stmt(
    env.DB,
    'SELECT credentials,revision,status FROM connections WHERE owner_id=? AND provider=?',
    owner,
    provider
  ).first<{ credentials: string; revision: number; status: string }>();
  if (!row) return null;
  if (row.status !== 'active')
    throw new ProviderError(`${provider}_reauthorization_required`, false);
  const credentials = await openCredentials(env, owner, row.credentials, provider);
  if (!force && credentials.accessToken && credentials.expiresAt! > Date.now() + 60000)
    return credentials.accessToken;
  try {
    const updated = await refresh(env, provider, credentials);
    const [written] = await atomicOwnerWrite(
      env,
      owner,
      [
        stmt(
          env.DB,
          'UPDATE connections SET credentials=?,revision=revision+1,updated_at=? WHERE owner_id=? AND provider=? AND revision=? AND credentials=?',
          await sealCredentials(env, owner, updated, provider),
          now(),
          owner,
          provider,
          row.revision,
          row.credentials
        ),
      ],
      epoch
    );
    if (!written.meta.changes) return providerToken(env, owner, provider);
    return updated.accessToken!;
  } catch (error) {
    if (
      error instanceof ProviderError &&
      ['provider_http_400', 'provider_credentials_expired'].includes(error.code)
    ) {
      const [changed] = await atomicOwnerWrite(
        env,
        owner,
        [
          stmt(
            env.DB,
            "UPDATE connections SET status='reauthorization_required',updated_at=? WHERE owner_id=? AND provider=? AND revision=? AND credentials=?",
            now(),
            owner,
            provider,
            row.revision,
            row.credentials
          ),
          stmt(
            env.DB,
            "UPDATE library_imports SET status='reauthorization_required',updated_at=? WHERE owner_id=? AND provider=? AND status='active'",
            now(),
            owner,
            provider === 'google' ? 'youtube' : provider
          ),
        ],
        epoch
      );
      if (!changed.meta.changes) return providerToken(env, owner, provider);
      throw new ProviderError(`${provider}_reauthorization_required`, false);
    }
    throw error;
  }
}
export function googleToken(env: Env, owner: string, force = false): Promise<string | null> {
  return providerToken(env, owner, 'google', force);
}
/** Stores (or replaces) a connection and reactivates its paused import. */
export async function storeConnection(
  env: Env,
  owner: string,
  provider: ConnectionProvider,
  credentials: Credentials,
  details: { providerUserId?: string | null; scopes?: string | null } = {}
) {
  const timestamp = now();
  await atomicOwnerWrite(env, owner, [
    stmt(
      env.DB,
      `INSERT INTO connections(owner_id,provider,credentials,status,created_at,updated_at,provider_user_id,scopes) VALUES(?,?,?,'active',?,?,?,?)
      ON CONFLICT(owner_id,provider) DO UPDATE SET credentials=excluded.credentials,status='active',revision=connections.revision+1,updated_at=excluded.updated_at,
      provider_user_id=COALESCE(excluded.provider_user_id,connections.provider_user_id),scopes=COALESCE(excluded.scopes,connections.scopes)`,
      owner,
      provider,
      await sealCredentials(env, owner, credentials, provider),
      timestamp,
      timestamp,
      details.providerUserId ?? null,
      details.scopes ?? null
    ),
    stmt(
      env.DB,
      "UPDATE library_imports SET status='active',next_poll_at=?,revision=revision+1,updated_at=? WHERE owner_id=? AND provider=? AND status='reauthorization_required'",
      timestamp,
      timestamp,
      owner,
      provider === 'google' ? 'youtube' : provider
    ),
  ]);
}
export const connectionRoutes = new Hono<AppEnv>();
connectionRoutes.use('/connections/*', async (c, next) => {
  if (c.req.method !== 'GET' && isDelegated(c.get('principal')))
    throw new ApiError(
      403,
      'interactive_login_required',
      'Manage provider credentials through interactive sign-in'
    );
  await next();
});
connectionRoutes.get('/connections', async (c) =>
  c.json({
    connections: await all(
      c.env.DB,
      'SELECT provider,status,scopes,created_at AS createdAt,updated_at AS updatedAt FROM connections WHERE owner_id=?',
      c.get('principal').userId
    ),
  })
);
connectionRoutes.put('/connections/google', async (c) => {
  const input = await parseBody(c.req.raw, googleCredentialSchema);
  const credentials = await refresh(c.env, 'google', input);
  await storeConnection(c.env, c.get('principal').userId, 'google', credentials);
  return c.json({ provider: 'google', status: 'active' });
});

/** The redirect URIs the native app registers; a code is only accepted for these. */
export function nativeRedirectUris(provider: ConnectionProvider, clientId: string) {
  if (provider !== 'google') return ['zine://oauth/callback'];
  const suffix = '.apps.googleusercontent.com';
  return clientId.endsWith(suffix) && clientId.length > suffix.length
    ? [`com.googleusercontent.apps.${clientId.slice(0, -suffix.length)}:/oauth2redirect`]
    : [];
}
export const authorizationCodeSchema = z
  .object({
    code: z.string().min(1).max(4000),
    codeVerifier: z.string().min(43).max(128),
    redirectUri: z.string().min(1).max(500),
    clientId: z.string().min(1).max(1000).optional(),
  })
  .strict();
const providerParam = (value: string): ConnectionProvider => {
  if (!(CONNECTION_PROVIDERS as readonly string[]).includes(value))
    throw new ApiError(404, 'not_found', 'Unknown provider');
  return value as ConnectionProvider;
};
/**
 * The native app runs the provider's PKCE authorization (it owns the redirect) and hands the
 * code here. The token is stored for this owner only; Zine's client secret, when it has one for
 * that client, never leaves the server.
 */
connectionRoutes.post('/connections/:provider/authorization-code', async (c) => {
  const provider = providerParam(c.req.param('provider'));
  const input = await parseBody(c.req.raw, authorizationCodeSchema);
  const configured = oauthClient(c.env, provider);
  const clientId = input.clientId ?? configured?.clientId;
  if (!clientId)
    throw new ApiError(
      503,
      'provider_oauth_unconfigured',
      `No ${provider} OAuth client is configured`
    );
  if (!nativeRedirectUris(provider, clientId).includes(input.redirectUri))
    throw new ApiError(422, 'redirect_uri_not_allowed', 'Redirect URI is not registered for Zine');
  const clientSecret = configured?.clientId === clientId ? configured.clientSecret : undefined;
  const result = await tokenGrant(
    provider,
    { clientId, clientSecret },
    {
      grant_type: 'authorization_code',
      code: input.code,
      code_verifier: input.codeVerifier,
      redirect_uri: input.redirectUri,
    }
  );
  if (!result.refresh_token)
    throw new ApiError(
      422,
      'offline_access_not_granted',
      'The provider returned no refresh token; request offline access'
    );
  let providerUserId: string | null = null;
  if (provider === 'x') {
    // Bookmarks are read by user id. One user read, once per connection.
    const me = await providerJson<{ data?: { id?: string } }>(
      new URL('https://api.x.com/2/users/me'),
      `Bearer ${result.access_token}`
    );
    providerUserId = me.data?.id ?? null;
    if (!providerUserId) throw new ProviderError('x_user_unavailable', true);
  }
  await storeConnection(
    c.env,
    c.get('principal').userId,
    provider,
    {
      clientId,
      refreshToken: result.refresh_token,
      accessToken: result.access_token,
      expiresAt: Date.now() + result.expires_in * 1000,
    },
    { providerUserId, scopes: result.scope ?? null }
  );
  return c.json({ provider, status: 'active', scopes: result.scope?.split(/[ ,]+/) ?? [] });
});
connectionRoutes.delete('/connections/:provider', async (c) => {
  const provider = providerParam(c.req.param('provider'));
  const owner = c.get('principal').userId;
  // Local disconnect deliberately does not revoke a grant shared with another
  // application installation. No other Zine installation is modified. Imports stop;
  // what they already saved stays in the library.
  const [removed] = await atomicOwnerWrite(c.env, owner, [
    stmt(c.env.DB, 'DELETE FROM connections WHERE owner_id=? AND provider=?', owner, provider),
    stmt(
      c.env.DB,
      "UPDATE library_imports SET status='paused',sync_lease_token=NULL,sync_lease_until=NULL,revision=revision+1,updated_at=? WHERE owner_id=? AND provider=?",
      now(),
      owner,
      provider === 'google' ? 'youtube' : provider
    ),
  ]);
  if (!removed.meta.changes) throw new ApiError(404, 'not_found', 'Connection not found');
  return c.body(null, 204);
});
