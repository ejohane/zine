/**
 * Admin: usage across every account, for the people named in ADMIN_OWNERS (Erik). Everyone else
 * gets 404 from these routes and from the per-account stats and status (`/v1/stats`,
 * `/v1/status`), which moved out of the app for normal readers. The web view is `/admin`
 * (src/admin-page.ts). Counts and ids only, plus each account's Clerk name and email when the
 * Worker has CLERK_SECRET_KEY. See docs/admin.md.
 */
import { Hono, type MiddlewareHandler } from 'hono';
import { z } from 'zod4';
import { all, ApiError } from './lib';
import { ownerStatus, statsQuerySchema, usageStats } from './stats';
import { adminContent } from './admin-content';
import { adminTimeline } from './timeline';
import type { AppEnv, Env } from './types';

export function adminOwners(env: Env): string[] {
  return (env.ADMIN_OWNERS ?? '')
    .split(',')
    .map((value) => value.trim())
    .filter(Boolean);
}

export function isAdmin(env: Env, owner: string): boolean {
  return adminOwners(env).includes(owner);
}

/** Not found, not forbidden: a reader who isn't an admin can't tell these routes exist. */
export const requireAdmin: MiddlewareHandler<AppEnv> = async (c, next) => {
  if (!isAdmin(c.env, c.get('principal').userId))
    throw new ApiError(404, 'not_found', 'Route not found');
  await next();
};

type Profile = {
  name: string | null;
  email: string | null;
  createdAt: string | null;
  lastSignInAt: string | null;
};

/** Names and emails from Clerk's backend API, 100 accounts a call. Best-effort: null on failure. */
export async function clerkProfiles(
  env: Env,
  owners: string[]
): Promise<Map<string, Profile> | null> {
  if (!env.CLERK_SECRET_KEY) return null;
  const profiles = new Map<string, Profile>();
  try {
    for (let i = 0; i < owners.length; i += 100) {
      const url = new URL('https://api.clerk.com/v1/users');
      url.searchParams.set('limit', '100');
      for (const owner of owners.slice(i, i + 100)) url.searchParams.append('user_id', owner);
      const response = await fetch(url, {
        headers: { authorization: `Bearer ${env.CLERK_SECRET_KEY}` },
        signal: AbortSignal.timeout(5000),
      });
      if (!response.ok) return null;
      const users = (await response.json()) as {
        id: string;
        first_name?: string | null;
        last_name?: string | null;
        username?: string | null;
        primary_email_address_id?: string | null;
        email_addresses?: { id: string; email_address: string }[];
        created_at?: number | null;
        last_sign_in_at?: number | null;
      }[];
      for (const user of users) {
        const name =
          [user.first_name, user.last_name].filter(Boolean).join(' ').trim() ||
          user.username ||
          null;
        const email =
          user.email_addresses?.find((entry) => entry.id === user.primary_email_address_id)
            ?.email_address ??
          user.email_addresses?.[0]?.email_address ??
          null;
        const time = (value?: number | null) => (value ? new Date(value).toISOString() : null);
        profiles.set(user.id, {
          name,
          email,
          createdAt: time(user.created_at),
          lastSignInAt: time(user.last_sign_in_at),
        });
      }
    }
    return profiles;
  } catch {
    return null;
  }
}

function periodStart(days: number) {
  const now = new Date();
  const from = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  from.setUTCDate(from.getUTCDate() - (days - 1));
  return from.toISOString();
}

/** The app version and device from a `session_started`'s props; null for none or an older app. */
function appFromProps(text?: string) {
  if (!text) return null;
  try {
    const props = JSON.parse(text) as Record<string, unknown>;
    const pick = (key: string) =>
      typeof props[key] === 'string' && props[key] ? (props[key] as string) : null;
    const app = {
      version: pick('appVersion'),
      build: pick('build'),
      os: pick('os'),
      device: pick('device'),
    };
    return Object.values(app).some(Boolean) ? app : null;
  } catch {
    return null;
  }
}

export async function adminUsage(env: Env, days: number) {
  const from = periodStart(days);
  const [owners, period, lifetime, apps, library, editions, daily] = await Promise.all([
    all<{ owner: string; firstSeenAt: string | null }>(
      env.DB,
      `SELECT owner_id AS owner,MIN(at) AS firstSeenAt FROM (
        SELECT owner_id,MIN(created_at) AS at FROM personal_items GROUP BY owner_id
        UNION ALL SELECT owner_id,MIN(occurred_at) FROM activity GROUP BY owner_id
        UNION ALL SELECT owner_id,MIN(created_at) FROM subscriptions GROUP BY owner_id)
      GROUP BY owner_id`
    ),
    all<{
      owner: string;
      daysActive: number;
      sessions: number;
      shown: number;
      opened: number;
      finished: number;
      saved: number;
      triaged: number;
      searches: number;
      fromApp: number;
      fromWeb: number;
      fromMcp: number;
      errors: number;
      crashes: number;
      hangs: number;
    }>(
      env.DB,
      `SELECT owner_id AS owner,
        COUNT(DISTINCT CASE WHEN type!='app_diagnostic' THEN substr(occurred_at,1,10) END) AS daysActive,
        COALESCE(SUM(type='session_started'),0) AS sessions,
        COALESCE(SUM(type='item_shown'),0) AS shown,
        COALESCE(SUM(type='item_opened'),0) AS opened,
        COALESCE(SUM(type='item_finished'),0) AS finished,
        COALESCE(SUM(type='item_saved'),0) AS saved,
        COALESCE(SUM(type='inbox_triaged'),0) AS triaged,
        COALESCE(SUM(type='search_run'),0) AS searches,
        COALESCE(SUM(source='app'),0) AS fromApp,
        COALESCE(SUM(source='web'),0) AS fromWeb,
        COALESCE(SUM(source IN ('mcp','token')),0) AS fromMcp,
        COALESCE(SUM(type='app_error'),0) AS errors,
        COALESCE(SUM(type='app_diagnostic' AND json_extract(props_json,'$.kind')='crash'),0) AS crashes,
        COALESCE(SUM(type='app_diagnostic' AND json_extract(props_json,'$.kind')='hang'),0) AS hangs
      FROM activity WHERE occurred_at>=? AND source!='legacy' GROUP BY owner_id`,
      from
    ),
    all<{ owner: string; lastActiveAt: string | null }>(
      env.DB,
      `SELECT owner_id AS owner,MAX(occurred_at) AS lastActiveAt FROM activity
      WHERE source!='legacy' AND type!='app_diagnostic' GROUP BY owner_id`
    ),
    all<{ owner: string; props: string }>(
      env.DB,
      `SELECT owner_id AS owner,props_json AS props FROM activity a
      WHERE type='session_started' AND json_extract(props_json,'$.appVersion') IS NOT NULL
        AND occurred_at=(SELECT MAX(occurred_at) FROM activity b WHERE b.owner_id=a.owner_id
          AND b.type='session_started' AND json_extract(b.props_json,'$.appVersion') IS NOT NULL)`
    ),
    all<{ owner: string; saved: number; inbox: number; subscriptions: number }>(
      env.DB,
      `SELECT owner_id AS owner,SUM(saved) AS saved,SUM(inbox) AS inbox,SUM(subs) AS subscriptions FROM (
        SELECT owner_id,SUM(status='saved') AS saved,SUM(status='received' AND starter=0) AS inbox,0 AS subs
          FROM personal_items GROUP BY owner_id
        UNION ALL SELECT owner_id,0,0,COUNT(*) FROM subscriptions WHERE status='active' GROUP BY owner_id)
      GROUP BY owner_id`
    ),
    all<{ owner: string; generatedAt: string | null }>(
      env.DB,
      'SELECT owner_id AS owner,generated_at AS generatedAt FROM home_editions'
    ),
    all<{
      date: string;
      activeUsers: number;
      opened: number;
      finished: number;
      saved: number;
    }>(
      env.DB,
      `SELECT substr(occurred_at,1,10) AS date,COUNT(DISTINCT owner_id) AS activeUsers,
        COALESCE(SUM(type='item_opened'),0) AS opened,
        COALESCE(SUM(type='item_finished'),0) AS finished,
        COALESCE(SUM(type='item_saved'),0) AS saved
      FROM activity WHERE occurred_at>=? AND source!='legacy' AND type!='app_diagnostic'
      GROUP BY date ORDER BY date`,
      from
    ),
  ]);
  const byOwner = <T extends { owner: string }>(rows: T[]) =>
    new Map(rows.map((row) => [row.owner, row]));
  const periods = byOwner(period);
  const lasts = byOwner(lifetime);
  const latestApps = byOwner(apps);
  const libraries = byOwner(library);
  const homes = byOwner(editions);
  const profiles = await clerkProfiles(
    env,
    owners.map((row) => row.owner)
  );
  const users = owners
    .map(({ owner, firstSeenAt }) => {
      const p = periods.get(owner);
      const l = libraries.get(owner);
      const profile = profiles?.get(owner);
      const app = appFromProps(latestApps.get(owner)?.props);
      return {
        id: owner,
        admin: isAdmin(env, owner),
        name: profile?.name ?? null,
        email: profile?.email ?? null,
        signedUpAt: profile?.createdAt ?? null,
        lastSignInAt: profile?.lastSignInAt ?? null,
        firstSeenAt,
        lastActiveAt: lasts.get(owner)?.lastActiveAt ?? null,
        period: {
          daysActive: p?.daysActive ?? 0,
          sessions: p?.sessions ?? 0,
          shown: p?.shown ?? 0,
          opened: p?.opened ?? 0,
          finished: p?.finished ?? 0,
          saved: p?.saved ?? 0,
          triaged: p?.triaged ?? 0,
          searches: p?.searches ?? 0,
          bySource: { app: p?.fromApp ?? 0, web: p?.fromWeb ?? 0, mcp: p?.fromMcp ?? 0 },
          errors: p?.errors ?? 0,
          crashes: p?.crashes ?? 0,
          hangs: p?.hangs ?? 0,
        },
        app,
        library: {
          saved: l?.saved ?? 0,
          inbox: l?.inbox ?? 0,
          subscriptions: l?.subscriptions ?? 0,
        },
        homeEditionAt: homes.get(owner)?.generatedAt ?? null,
      };
    })
    .sort(
      (a, b) =>
        (b.lastActiveAt ?? '').localeCompare(a.lastActiveAt ?? '') || a.id.localeCompare(b.id)
    );
  const sum = (pick: (user: (typeof users)[number]) => number) =>
    users.reduce((total, user) => total + pick(user), 0);
  return {
    period: { days, from, to: new Date().toISOString() },
    profiles: profiles ? 'clerk' : 'unavailable',
    totals: {
      users: users.length,
      activeUsers: users.filter((user) => user.period.daysActive > 0).length,
      newUsers: users.filter((user) => (user.signedUpAt ?? user.firstSeenAt ?? '') >= from).length,
      opened: sum((user) => user.period.opened),
      finished: sum((user) => user.period.finished),
      saved: sum((user) => user.period.saved),
      searches: sum((user) => user.period.searches),
    },
    daily,
    users,
  };
}

const ownerParam = z.string().min(1).max(128);

export const adminRoutes = new Hono<AppEnv>();
adminRoutes.use('/admin/*', requireAdmin);
adminRoutes.get('/admin/usage', async (c) => {
  const { days } = statsQuerySchema.parse(c.req.query());
  return c.json(await adminUsage(c.env, days));
});
adminRoutes.get('/admin/users/:owner/stats', async (c) => {
  const { days } = statsQuerySchema.parse(c.req.query());
  return c.json(await usageStats(c.env, ownerParam.parse(c.req.param('owner')), days));
});
adminRoutes.get('/admin/users/:owner/timeline', async (c) => {
  const { days } = statsQuerySchema.parse(c.req.query());
  return c.json(await adminTimeline(c.env, ownerParam.parse(c.req.param('owner')), days));
});
adminRoutes.get('/admin/users/:owner/content', async (c) => {
  const { days } = statsQuerySchema.parse(c.req.query());
  return c.json(await adminContent(c.env, ownerParam.parse(c.req.param('owner')), days));
});
adminRoutes.get('/admin/users/:owner/status', async (c) =>
  c.json(await ownerStatus(c.env, ownerParam.parse(c.req.param('owner'))))
);
