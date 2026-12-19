/**
 * Push notifications to the owner's devices through Apple's push service (APNs), for alerts.
 *
 * Token-based auth: a JWT signed with the team's APNs key (ES256), reused for 40 minutes (Apple
 * accepts 20 to 60). Secrets: `APNS_KEY` (the .p8 file's text), `APNS_KEY_ID`; vars:
 * `APNS_TEAM_ID`, `APNS_TOPIC` (the app's bundle id). Without them nothing is sent and the
 * result says so. A device token Apple rejects as gone is deleted. See docs/observability.md.
 */
import { Hono } from 'hono';
import { importPKCS8, SignJWT } from 'jose';
import { z } from 'zod4';
import { all, ApiError, id, now, parseBody, stmt } from './lib';
import type { AppEnv, Env } from './types';

const HOSTS = {
  production: 'https://api.push.apple.com',
  sandbox: 'https://api.sandbox.push.apple.com',
} as const;

let cached: { keyId: string; jwt: string; expires: number } | null = null;

async function providerToken(env: Env) {
  if (!env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return null;
  if (cached && cached.keyId === env.APNS_KEY_ID && cached.expires > Date.now()) return cached.jwt;
  const key = await importPKCS8(env.APNS_KEY.replace(/\\n/g, '\n').trim(), 'ES256');
  const jwt = await new SignJWT({})
    .setProtectedHeader({ alg: 'ES256', kid: env.APNS_KEY_ID })
    .setIssuer(env.APNS_TEAM_ID)
    .setIssuedAt()
    .sign(key);
  cached = { keyId: env.APNS_KEY_ID, jwt, expires: Date.now() + 40 * 60 * 1000 };
  return jwt;
}

export type PushMessage = {
  title: string;
  body: string;
  /** Opens this in the app (`zine://status`). */
  link?: string;
  /** Collapses repeats of one alert into a single notification. */
  collapseId?: string;
};

export type PushResult = { sent: number; failed: number; removed: number; configured: boolean };

/** Sends to every device of the owner. Never throws: an alert must not fail the check that found it. */
export async function pushToOwner(
  env: Env,
  owner: string,
  message: PushMessage
): Promise<PushResult> {
  const result: PushResult = { sent: 0, failed: 0, removed: 0, configured: false };
  try {
    const jwt = await providerToken(env);
    if (!jwt || !env.APNS_TOPIC) return result;
    result.configured = true;
    const devices = await all<{ id: string; token: string; environment: 'sandbox' | 'production' }>(
      env.DB,
      'SELECT id,token,environment FROM devices WHERE owner_id=?',
      owner
    );
    const payload = JSON.stringify({
      aps: {
        alert: { title: message.title.slice(0, 120), body: message.body.slice(0, 400) },
        sound: 'default',
      },
      ...(message.link ? { link: message.link } : {}),
    });
    for (const device of devices) {
      const response = await fetch(`${HOSTS[device.environment]}/3/device/${device.token}`, {
        method: 'POST',
        headers: {
          authorization: `bearer ${jwt}`,
          'apns-topic': env.APNS_TOPIC,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          ...(message.collapseId ? { 'apns-collapse-id': message.collapseId.slice(0, 64) } : {}),
          'content-type': 'application/json',
        },
        body: payload,
      }).catch(() => null);
      if (response?.ok) {
        result.sent++;
        await stmt(
          env.DB,
          'UPDATE devices SET last_push_at=?,last_error=NULL WHERE id=?',
          now(),
          device.id
        ).run();
        continue;
      }
      const reason = response
        ? (((await response.json().catch(() => ({}))) as { reason?: string }).reason ??
          `http_${response.status}`)
        : 'network_error';
      if (response?.status === 410 || reason === 'BadDeviceToken' || reason === 'Unregistered') {
        result.removed++;
        await stmt(env.DB, 'DELETE FROM devices WHERE id=?', device.id).run();
      } else {
        result.failed++;
        await stmt(
          env.DB,
          'UPDATE devices SET last_error=? WHERE id=?',
          reason.slice(0, 80),
          device.id
        ).run();
      }
      console.warn(
        JSON.stringify({ event: 'push_failed', reason, status: response?.status ?? null })
      );
    }
  } catch (error) {
    console.warn(
      JSON.stringify({
        event: 'push_failed',
        reason: error instanceof Error ? error.name : 'unknown',
      })
    );
  }
  return result;
}

function localTimeZoneKnown(timeZone: string) {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone });
    return true;
  } catch {
    return false;
  }
}

export const deviceSchema = z
  .object({
    token: z.string().regex(/^[0-9a-fA-F]{32,200}$/),
    environment: z.enum(['sandbox', 'production']),
    appVersion: z.string().max(40).optional(),
    /** IANA time zone, for pushes meant for the reader's morning. */
    timeZone: z
      .string()
      .regex(/^[A-Za-z][A-Za-z0-9_+\-/]{1,63}$/)
      .optional(),
  })
  .strict();

export const deviceRoutes = new Hono<AppEnv>();
deviceRoutes.post('/devices', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, deviceSchema);
  const timestamp = now();
  const token = input.token.toLowerCase();
  // A token is one device: re-registering it (even after a sign-in as someone else) moves it.
  const row = await stmt(
    c.env.DB,
    `INSERT INTO devices(id,owner_id,token,environment,app_version,created_at,updated_at,time_zone) VALUES(?,?,?,?,?,?,?,?)
    ON CONFLICT(token) DO UPDATE SET owner_id=excluded.owner_id,environment=excluded.environment,
      app_version=excluded.app_version,updated_at=excluded.updated_at,last_error=NULL,
      time_zone=COALESCE(excluded.time_zone,devices.time_zone)
    RETURNING id,environment,created_at AS createdAt,updated_at AS updatedAt`,
    id('dev'),
    owner,
    token,
    input.environment,
    input.appVersion ?? null,
    timestamp,
    timestamp,
    input.timeZone && localTimeZoneKnown(input.timeZone) ? input.timeZone : null
  ).first();
  return c.json(row);
});
deviceRoutes.delete('/devices/:deviceId', async (c) => {
  const result = await stmt(
    c.env.DB,
    'DELETE FROM devices WHERE id=? AND owner_id=?',
    c.req.param('deviceId'),
    c.get('principal').userId
  ).run();
  if (!result.meta.changes) throw new ApiError(404, 'not_found', 'Device not found');
  return c.body(null, 204);
});
deviceRoutes.post('/devices/test', async (c) => {
  const result = await pushToOwner(c.env, c.get('principal').userId, {
    title: 'Zine',
    body: 'Test notification: alerts will arrive like this.',
    link: 'zine://status',
  });
  if (!result.configured)
    throw new ApiError(503, 'push_not_configured', 'Push notifications are not configured');
  return c.json(result);
});
