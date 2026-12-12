import { acquireBudget, releaseBudget } from './budgets';
import { creatorImageReference } from './identity';
import { all, digest, id, now, stmt } from './lib';
import { xRequest, type XUser } from './providers/x';
import { ProviderError } from './remote';
import type { Env } from './types';

/**
 * X profile pictures for People (docs/people.md, "Pictures"). A person's picture comes from their
 * X account when they have one: X first, then their own channel or account picture, then a photo
 * found on the web. Avatars are shared by every account, keyed by handle, and refreshed every two
 * weeks. With the app's X credentials they come from the X API (`users/by`, up to 100 handles a
 * call, $0.01 a profile); without them, from unavatar.io's free tier, one every 90 minutes.
 */

const REFRESH_MS = 14 * 86_400_000;
const RETRY_MS = 86_400_000;
const NOTE_EVERY_MS = 86_400_000;
/** The background queue: one lookup every 90 minutes (16 a day)... */
const PACE_MS = 90 * 60_000;
/** ...and with on-demand lookups, at most 22 a day: inside unavatar.io's 25 free requests. */
const DAILY_CHECKS = 22;
export const X_HANDLE = /^[a-z0-9_]{1,15}$/;
const BATCH = 100;
const SCOPE = 'provider:x:people-avatars';

/**
 * Records the X handles People is showing (new ones, or not seen for a day) and returns the
 * avatars already known, as image references (`xavatar:<handle>:<hash>`).
 */
export async function xAvatars(env: Env, handles: string[]) {
  const wanted = [...new Set(handles.map((handle) => handle.toLowerCase()))].filter((handle) =>
    X_HANDLE.test(handle)
  );
  const result = new Map<string, string>();
  if (!wanted.length) return result;
  const known = new Map<string, { url: string | null; seen_at: string }>();
  for (let start = 0; start < wanted.length; start += 400)
    for (const row of await all<{ handle: string; url: string | null; seen_at: string }>(
      env.DB,
      `SELECT a.handle,a.url,a.seen_at FROM json_each(?) j JOIN people_x_avatars a ON a.handle=j.value`,
      JSON.stringify(wanted.slice(start, start + 400))
    ))
      known.set(row.handle, row);
  // Only new handles, or ones not marked seen for a day, are written.
  const at = now();
  const stale = new Date(Date.now() - NOTE_EVERY_MS).toISOString();
  const writes = wanted
    .filter((handle) => (known.get(handle)?.seen_at ?? '') < stale)
    .map((handle) =>
      stmt(
        env.DB,
        `INSERT INTO people_x_avatars(handle,seen_at,created_at) VALUES(?,?,?)
          ON CONFLICT(handle) DO UPDATE SET seen_at=excluded.seen_at`,
        handle,
        at,
        at
      )
    );
  for (let start = 0; start < writes.length; start += 50)
    await env.DB.batch(writes.slice(start, start + 50));
  for (const [handle, row] of known)
    if (row.url) result.set(handle, `xavatar:${handle}:${(await digest(row.url)).slice(0, 8)}`);
  return result;
}

/** The larger version of an X avatar (`_normal` is 48 pixels). */
export const largerAvatar = (url: string) => url.replace(/_normal(\.[a-z]+)$/i, '_400x400$1');

/** One handle's avatar URL, `null` when the account has none, or a thrown error. */
export type AvatarLookup = (handle: string) => Promise<string | null>;

export class AvatarLimited extends Error {
  constructor() {
    super('rate_limited');
  }
}

/**
 * unavatar.io's free tier: no keys, 25 requests a day per IP, attribution required (a link in the
 * web app, still to add; not in the iOS app). Asked for JSON so we store the avatar's own URL and serve it ourselves, never spending a
 * request per view.
 */
export const unavatarLookup: AvatarLookup = async (handle) => {
  const response = await fetch(
    `https://unavatar.io/x/${encodeURIComponent(handle)}?json&fallback=false`,
    {
      headers: { accept: 'application/json', 'user-agent': 'Zine/1.0 (+https://myzine.app)' },
      redirect: 'follow',
      signal: AbortSignal.timeout(15000),
    }
  );
  if (response.status === 429) {
    await response.body?.cancel();
    throw new AvatarLimited();
  }
  if (response.status === 404) {
    await response.body?.cancel();
    return null;
  }
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error(`unavatar_http_${response.status}`);
  }
  return unavatarUrl(await response.json().catch(() => null));
};

/**
 * Reads unavatar.io's JSON answer: `{status:'success', data:{url}}` (its documented shape), or the
 * older bare `{url}`. `fail` means no avatar; anything else is an error, so it is retried and shows
 * as failing in the People status rather than passing for "no picture".
 */
export function unavatarUrl(body: unknown): string | null {
  const value = (body ?? {}) as { status?: unknown; code?: unknown; url?: unknown; data?: unknown };
  const data = value.data as { url?: unknown } | string | undefined;
  const url =
    typeof data === 'string' ? data : typeof data?.url === 'string' ? data.url : value.url;
  if (typeof url === 'string' && url) return url;
  if (value.status === 'fail') return null;
  throw new Error(
    `unavatar_${typeof value.code === 'string' ? value.code.slice(0, 60) : 'unexpected_body'}`
  );
}

/**
 * Fetches one avatar every 90 minutes (inside the free daily allowance): a handle never checked (newest
 * seen first), else one checked two weeks ago, else a failure from over a day ago.
 */
export async function refreshXAvatars(
  env: Env,
  lookup: AvatarLookup = unavatarLookup,
  users: XUserLookup | null = xUsersLookup(env)
) {
  if (users) return refreshFromX(env, users);
  const recent = await stmt(
    env.DB,
    'SELECT 1 AS yes FROM people_x_avatars WHERE checked_at>? LIMIT 1',
    new Date(Date.now() - PACE_MS).toISOString()
  ).first<{ yes: number }>();
  if (recent) return { checked: 0, found: 0 };
  const row = await stmt(
    env.DB,
    `SELECT handle FROM people_x_avatars
      WHERE checked_at IS NULL OR (attempts=0 AND checked_at<?) OR (attempts>0 AND checked_at<?)
      ORDER BY checked_at IS NOT NULL, seen_at DESC LIMIT 1`,
    new Date(Date.now() - REFRESH_MS).toISOString(),
    new Date(Date.now() - RETRY_MS).toISOString()
  ).first<{ handle: string }>();
  if (!row) return { checked: 0, found: 0 };
  return checkHandle(env, row.handle, lookup);
}

/** Looks one handle up and stores the answer, or the failure. */
async function checkHandle(env: Env, handle: string, lookup: AvatarLookup) {
  const at = now();
  try {
    const raw = await lookup(handle);
    const url = raw ? (creatorImageReference(largerAvatar(raw)) ?? null) : null;
    // A handle with no avatar (renamed, suspended) keeps none until its next check.
    await stmt(
      env.DB,
      'UPDATE people_x_avatars SET url=COALESCE(?,url),checked_at=?,attempts=0,error=NULL WHERE handle=?',
      url,
      at,
      handle
    ).run();
    console.log(JSON.stringify({ event: 'people_x_avatar', found: Boolean(url) }));
    return { checked: 1, found: url ? 1 : 0 };
  } catch (error) {
    const code =
      error instanceof AvatarLimited
        ? 'rate_limited'
        : error instanceof Error
          ? error.message.slice(0, 120)
          : 'lookup_failed';
    await stmt(
      env.DB,
      'UPDATE people_x_avatars SET attempts=attempts+1,checked_at=?,error=? WHERE handle=?',
      at,
      code,
      handle
    ).run();
    console.warn(JSON.stringify({ event: 'people_x_avatar_failed', code }));
    return { checked: 0, found: 0 };
  }
}

/**
 * Right away for one person (opening their page for the first time, or "Look again"), outside the
 * hourly pace: only while fewer than `DAILY_CHECKS` handles were checked in the last 24 hours, so
 * the background queue and these together stay inside the free allowance. `force` re-checks a
 * handle already checked (Look again); otherwise only a never-checked handle is looked up.
 */
export async function xAvatarNow(
  env: Env,
  rawHandle: string,
  {
    force = false,
    lookup = unavatarLookup,
    users = xUsersLookup(env),
  }: { force?: boolean; lookup?: AvatarLookup; users?: XUserLookup | null } = {}
) {
  const handle = rawHandle.toLowerCase();
  if (!X_HANDLE.test(handle)) return false;
  const row = await stmt(
    env.DB,
    'SELECT checked_at FROM people_x_avatars WHERE handle=?',
    handle
  ).first<{ checked_at: string | null }>();
  if (!row || (row.checked_at && !force)) return false;
  // On the X API there is no shared daily allowance; each look-up costs a cent.
  if (users) return (await checkWithX(env, [handle], users)).found > 0;
  const used =
    (
      await stmt(
        env.DB,
        'SELECT COUNT(*) AS n FROM people_x_avatars WHERE checked_at>?',
        new Date(Date.now() - 86_400_000).toISOString()
      ).first<{ n: number }>()
    )?.n ?? 0;
  if (used >= DAILY_CHECKS) return false;
  return (await checkHandle(env, handle, lookup)).found > 0;
}

export type XUserLookup = (handles: string[]) => Promise<XUser[]>;

/** The X API's `users/by`, on the app's X credentials; null without them. */
export function xUsersLookup(env: Env): XUserLookup | null {
  if (!env.X_BEARER_TOKEN && !(env.X_CLIENT_ID && env.X_CLIENT_SECRET)) return null;
  return async (handles) =>
    (
      await xRequest<{ data?: XUser[] }>(env, 'users/by', {
        usernames: handles.join(','),
        'user.fields': 'profile_image_url',
      })
    ).data ?? [];
}

/**
 * Up to 100 due handles in one X API call per cron run: never checked (newest seen first), then
 * those checked two weeks ago, then failures from over a day ago.
 */
async function refreshFromX(env: Env, users: XUserLookup) {
  const rows = await all<{ handle: string }>(
    env.DB,
    `SELECT handle FROM people_x_avatars
      WHERE checked_at IS NULL OR (attempts=0 AND checked_at<?) OR (attempts>0 AND checked_at<?)
      ORDER BY checked_at IS NOT NULL, seen_at DESC LIMIT ?`,
    new Date(Date.now() - REFRESH_MS).toISOString(),
    new Date(Date.now() - RETRY_MS).toISOString(),
    BATCH
  );
  if (!rows.length) return { checked: 0, found: 0 };
  return checkWithX(
    env,
    rows.map((row) => row.handle),
    users
  );
}

/** Looks handles up on the X API under their own budget, and stores the answers or the failure. */
async function checkWithX(env: Env, handles: string[], users: XUserLookup) {
  const token = id('xav');
  const budget = await acquireBudget(env, SCOPE, token);
  if (!budget.acquired) return { checked: 0, found: 0 };
  const at = now();
  try {
    const byHandle = new Map(
      (await users(handles)).map((user) => [user.username.toLowerCase(), user])
    );
    let found = 0;
    await env.DB.batch(
      handles.map((handle) => {
        const raw = byHandle.get(handle)?.profile_image_url;
        const url = raw ? (creatorImageReference(largerAvatar(raw)) ?? null) : null;
        if (url) found++;
        // A handle X doesn't know (renamed, suspended) keeps no picture until its next check.
        return stmt(
          env.DB,
          'UPDATE people_x_avatars SET url=?,checked_at=?,attempts=0,error=NULL WHERE handle=?',
          url,
          at,
          handle
        );
      })
    );
    await releaseBudget(env, SCOPE, token);
    console.log(JSON.stringify({ event: 'people_x_avatars', checked: handles.length, found }));
    return { checked: handles.length, found };
  } catch (error) {
    const code = error instanceof ProviderError ? error.code : 'processing_error';
    await releaseBudget(
      env,
      SCOPE,
      token,
      error instanceof ProviderError && error.code === 'rate_limited'
        ? error.retryAfterSeconds
        : 900
    );
    await env.DB.batch(
      handles.map((handle) =>
        stmt(
          env.DB,
          'UPDATE people_x_avatars SET attempts=attempts+1,checked_at=?,error=? WHERE handle=?',
          at,
          code,
          handle
        )
      )
    );
    console.warn(JSON.stringify({ event: 'people_x_avatars_failed', code }));
    return { checked: 0, found: 0 };
  }
}

/** How the shared X-picture lookups are going: counts and error codes only, never handles. */
export async function xAvatarHealth(env: Env) {
  const day = new Date(Date.now() - 86_400_000).toISOString();
  const totals = await stmt(
    env.DB,
    `SELECT COUNT(*) AS handles,
       SUM(CASE WHEN checked_at IS NULL THEN 1 ELSE 0 END) AS never,
       SUM(CASE WHEN url IS NOT NULL THEN 1 ELSE 0 END) AS found,
       SUM(CASE WHEN attempts>0 THEN 1 ELSE 0 END) AS failing,
       SUM(CASE WHEN checked_at IS NOT NULL AND url IS NULL AND attempts=0 THEN 1 ELSE 0 END) AS none,
       SUM(CASE WHEN checked_at>? THEN 1 ELSE 0 END) AS checked24h,
       MAX(checked_at) AS lastCheckedAt
     FROM people_x_avatars`,
    day
  ).first<Record<string, number | string | null>>();
  const errors = await all<{ error: string; n: number }>(
    env.DB,
    `SELECT error, COUNT(*) AS n FROM people_x_avatars WHERE error IS NOT NULL
      GROUP BY error ORDER BY n DESC LIMIT 10`
  );
  return {
    ...totals,
    source: xUsersLookup(env) ? 'x_api' : 'unavatar',
    dailyCap: DAILY_CHECKS,
    errors,
  };
}

/** Forgets handles no People list has shown for 180 days. */
export async function collectXAvatars(env: Env) {
  const cutoff = new Date(Date.now() - 180 * 86_400_000).toISOString();
  await stmt(env.DB, 'DELETE FROM people_x_avatars WHERE seen_at<?', cutoff).run();
}
