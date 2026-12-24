/**
 * Activity: the owner's usage history, for stats and feed preferences.
 *
 * Two writers. Apps send what only they can see (`POST /v1/activity`: a session starting, a card
 * shown, a progress milestone, a search, a first-run step, a failed request, a crash report) in
 * batches with their own event ids, so a retry after a dropped connection never counts twice. The API adds what it decides itself (saves, Inbox triage,
 * archives, finishes, opens, edition publishes) in the same D1 batch as the change, through
 * `activityStatement`.
 *
 * Rows hold ids, short labels and numbers only, never saved text, URLs or search queries. Deleting
 * an item deletes its rows (items.ts); erasing the account deletes all of them (portability.ts).
 * See docs/activity.md.
 */
import { Hono } from 'hono';
import { z } from 'zod4';
import { nativeAppContributor } from './auth';
import { now, parseBody, stmt } from './lib';
import type { AppEnv, Env } from './types';

/** Where a change came from, by the caller's credential. */
/** `legacy` marks history copied from the previous app (legacy-sync.ts). */
export type ActivitySource = 'app' | 'web' | 'mcp' | 'token' | 'legacy' | 'server';

export function activitySource(contributor: string): ActivitySource {
  if (contributor === nativeAppContributor) return 'app';
  if (contributor.startsWith('oauth:')) return 'mcp';
  if (contributor.startsWith('api-token:')) return 'token';
  return 'web';
}

type PropValue = string | number | boolean | null;
export type ActivityProps = Record<string, PropValue>;

/** The events apps send. Everything else is written by the API itself. */
export const clientActivityTypes = [
  'session_started',
  'screen_viewed',
  'item_shown',
  'item_progressed',
  'search_run',
  // Visibility for admins (docs/admin.md, Timeline): leaving the app, first-run steps, failed
  // requests and MetricKit's crash and hang reports. Labels and numbers only, like the rest.
  'app_backgrounded',
  'onboarding_step',
  'app_error',
  'app_diagnostic',
  // The reader opened the app from a push (props: kind), so pushes can be judged by their opens.
  'push_opened',
] as const;
const itemTypes = new Set<string>(['item_shown', 'item_progressed']);

const label = z.string().regex(/^[a-z][a-z0-9_]{0,31}$/);
const props = z
  .record(
    z.string().regex(/^[a-zA-Z][a-zA-Z0-9_]{0,39}$/),
    z.union([z.string().max(80), z.number().finite(), z.boolean(), z.null()])
  )
  .refine((value) => Object.keys(value).length <= 12, 'At most 12 properties');

export const activityBatchSchema = z
  .object({
    events: z
      .array(
        z
          .object({
            id: z.string().regex(/^[A-Za-z0-9_-]{8,64}$/),
            type: z.enum(clientActivityTypes),
            at: z.iso.datetime({ offset: true }),
            itemId: z.string().min(1).max(100).optional(),
            surface: label.optional(),
            props: props.default({}),
          })
          .strict()
          .refine((event) => !itemTypes.has(event.type) || event.itemId, {
            message: 'This event type needs an itemId',
            path: ['itemId'],
          })
      )
      .min(1)
      .max(100),
  })
  .strict();

/** Options an app may send with `POST /v1/items/{itemId}/opened`. */
export const openContextSchema = z
  .object({
    surface: label.optional(),
    section: z.string().max(80).optional(),
    position: z.number().int().min(0).max(10000).optional(),
    editionId: z.string().max(100).optional(),
    destination: label.optional(),
    // An open the app could not send as it happened (a Home Screen widget tap): when it was, and
    // an id of the app's own so that sending it twice counts once.
    openedAt: z.iso.datetime({ offset: true }).optional(),
    openId: z
      .string()
      .regex(/^[A-Za-z0-9_-]{8,64}$/)
      .optional(),
  })
  .strict();
export type OpenContext = z.infer<typeof openContextSchema>;

export type ActivityInput = {
  owner: string;
  type: string;
  source: ActivitySource;
  itemId?: string | null;
  surface?: string | null;
  props?: ActivityProps;
  at?: string;
  id?: string;
};

function withoutUndefined(value: Record<string, PropValue | undefined>): ActivityProps {
  return Object.fromEntries(
    Object.entries(value).filter((entry): entry is [string, PropValue] => entry[1] !== undefined)
  );
}

/** One activity row, for the same D1 batch as the change it records. */
export function activityStatement(env: Env, input: ActivityInput) {
  const timestamp = now();
  return stmt(
    env.DB,
    `INSERT OR IGNORE INTO activity(id,owner_id,type,item_id,surface,source,props_json,occurred_at,recorded_at)
      VALUES(?,?,?,?,?,?,?,?,?)`,
    input.id ?? 'act_' + crypto.randomUUID().replaceAll('-', ''),
    input.owner,
    input.type,
    input.itemId ?? null,
    input.surface ?? null,
    input.source,
    JSON.stringify(withoutUndefined(input.props ?? {})),
    input.at ?? timestamp,
    timestamp
  );
}

export async function openActivityStatement(
  env: Env,
  owner: string,
  itemId: string,
  source: ActivitySource,
  context: OpenContext,
  at: string
) {
  return activityStatement(env, {
    owner,
    type: 'item_opened',
    id: context.openId && (await scopedId(owner, context.openId)),
    itemId,
    source,
    surface: context.surface,
    props: withoutUndefined({
      section: context.section,
      position: context.position,
      editionId: context.editionId,
      destination: context.destination,
    }),
    at,
  });
}

/** An app's event id, scoped to the owner so two accounts can never collide. */
async function scopedId(owner: string, clientId: string) {
  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(owner + '\u0000' + clientId)
  );
  return (
    'act_' +
    [...new Uint8Array(digest).slice(0, 16)]
      .map((byte) => byte.toString(16).padStart(2, '0'))
      .join('')
  );
}

/** A clock a few minutes fast is the app's; one further ahead is not believed. */
const FUTURE_SKEW_MS = 5 * 60 * 1000;

/** The app's time for something it reports later, or now when its clock can't be believed. */
export function reportedAt(at: string) {
  const time = Date.parse(at);
  return time > Date.now() + FUTURE_SKEW_MS ? now() : new Date(time).toISOString();
}

export async function recordClientActivity(
  env: Env,
  owner: string,
  source: ActivitySource,
  input: z.infer<typeof activityBatchSchema>
) {
  const recordedAt = now();
  const statements = await Promise.all(
    input.events.map(async (event) => {
      const at = reportedAt(event.at);
      const values = [
        await scopedId(owner, event.id),
        owner,
        event.type,
        event.itemId ?? null,
        event.surface ?? null,
        source,
        JSON.stringify(event.props),
        at,
        recordedAt,
      ] as const;
      // An item event counts only for an item the owner has; an unknown id is dropped quietly,
      // since an app may report a card for an item deleted elsewhere a moment before.
      return event.itemId
        ? stmt(
            env.DB,
            `INSERT OR IGNORE INTO activity(id,owner_id,type,item_id,surface,source,props_json,occurred_at,recorded_at)
              SELECT ?,?,?,?,?,?,?,?,? FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'`,
            ...values,
            event.itemId,
            owner
          )
        : stmt(
            env.DB,
            `INSERT OR IGNORE INTO activity(id,owner_id,type,item_id,surface,source,props_json,occurred_at,recorded_at)
              VALUES(?,?,?,?,?,?,?,?,?)`,
            ...values
          );
    })
  );
  const results = await env.DB.batch(statements);
  const accepted = results.reduce((sum, result) => sum + (result.meta.changes ?? 0), 0);
  return { accepted, ignored: input.events.length - accepted };
}

export const activityRoutes = new Hono<AppEnv>();
activityRoutes.post('/activity', async (c) => {
  const principal = c.get('principal');
  return c.json(
    await recordClientActivity(
      c.env,
      principal.userId,
      activitySource(principal.contributor),
      await parseBody(c.req.raw, activityBatchSchema)
    )
  );
});
