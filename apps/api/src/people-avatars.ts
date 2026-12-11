import { acquireBudget, releaseBudget } from './budgets';
import { creatorImageReference } from './identity';
import { all, digest, id, now, stmt } from './lib';
import { xRequest, type XUser } from './providers/x';
import { ProviderError } from './remote';
import type { Env } from './types';

/**
 * X profile pictures for People (docs/people.md, "Pictures"). A person's picture comes from their
 * X account when they have one: X first, then their own channel or account picture, then a photo
 * found on the web. Avatars are shared by every account, keyed by handle, fetched with the app's
 * X credentials in batches of 100 and refreshed every two weeks.
 */

const REFRESH_MS = 14 * 86_400_000;
const RETRY_MS = 86_400_000;
const NOTE_EVERY_MS = 86_400_000;
const BATCH = 100;
const SCOPE = 'provider:x:people-avatars';
export const X_HANDLE = /^[a-z0-9_]{1,15}$/;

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

export type XUserLookup = (handles: string[]) => Promise<XUser[]>;
const apiLookup =
  (env: Env): XUserLookup =>
  async (handles) =>
    (
      await xRequest<{ data?: XUser[] }>(env, 'users/by', {
        usernames: handles.join(','),
        'user.fields': 'profile_image_url',
      })
    ).data ?? [];

/**
 * Fetches avatars for handles never checked (newest seen first), then those checked two weeks
 * ago, one X API call of up to 100 per cron run. Only with the app's X credentials.
 */
export async function refreshXAvatars(env: Env, lookup?: XUserLookup) {
  const fetchUsers =
    lookup ??
    (env.X_BEARER_TOKEN || (env.X_CLIENT_ID && env.X_CLIENT_SECRET) ? apiLookup(env) : null);
  if (!fetchUsers) return { checked: 0, found: 0 };
  const rows = await all<{ handle: string }>(
    env.DB,
    `SELECT handle FROM people_x_avatars
      WHERE checked_at IS NULL OR checked_at<? OR (attempts>0 AND checked_at<?)
      ORDER BY checked_at IS NOT NULL, seen_at DESC LIMIT ?`,
    new Date(Date.now() - REFRESH_MS).toISOString(),
    new Date(Date.now() - RETRY_MS).toISOString(),
    BATCH
  );
  if (!rows.length) return { checked: 0, found: 0 };
  const token = id('xav');
  const budget = await acquireBudget(env, SCOPE, token);
  if (!budget.acquired) return { checked: 0, found: 0 };
  const at = now();
  try {
    const users = await fetchUsers(rows.map((row) => row.handle));
    const byHandle = new Map(users.map((user) => [user.username.toLowerCase(), user]));
    let found = 0;
    await env.DB.batch(
      rows.map((row) => {
        const raw = byHandle.get(row.handle)?.profile_image_url;
        const url = raw ? (creatorImageReference(largerAvatar(raw)) ?? null) : null;
        if (url) found++;
        // A handle X does not know (renamed, suspended) keeps no picture until it is seen again.
        return stmt(
          env.DB,
          'UPDATE people_x_avatars SET url=?,checked_at=?,attempts=0,error=NULL WHERE handle=?',
          url,
          at,
          row.handle
        );
      })
    );
    await releaseBudget(env, SCOPE, token);
    console.log(JSON.stringify({ event: 'people_x_avatars', checked: rows.length, found }));
    return { checked: rows.length, found };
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
      rows.map((row) =>
        stmt(
          env.DB,
          'UPDATE people_x_avatars SET attempts=attempts+1,checked_at=?,error=? WHERE handle=?',
          at,
          code,
          row.handle
        )
      )
    );
    console.warn(JSON.stringify({ event: 'people_x_avatars_failed', code }));
    return { checked: 0, found: 0 };
  }
}

/** Forgets handles no People list has shown for 180 days. */
export async function collectXAvatars(env: Env) {
  const cutoff = new Date(Date.now() - 180 * 86_400_000).toISOString();
  await stmt(env.DB, 'DELETE FROM people_x_avatars WHERE seen_at<?', cutoff).run();
}
