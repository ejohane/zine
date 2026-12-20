import { z } from 'zod4';
import {
  ApiError,
  all,
  atomicItemWrite,
  atomicOwnerWrite,
  id,
  now,
  ownerGeneration,
  stableId,
  stmt,
} from './lib';
import { personalContentIdentity } from './identity';
import {
  fullName,
  identityKeys,
  joinKey,
  notAPerson,
  personNames,
  type Person,
} from './people-derive';
import {
  appearanceType,
  CLIP_SECONDS,
  APPEARANCE_DAYS,
  type AppearanceRow,
} from './people-appearances';
import { pushToOwner, type PushMessage, type PushResult } from './push';
import { localTime } from './starter';
import type { FeedEntry } from './providers/feed';
import type { Env } from './types';

/**
 * Follow a person everywhere (docs/people.md, "Follow a person"). Following someone, rather than
 * their shows, brings their guest spots and talks on any show into the owner's Inbox, as the
 * appearance finder (`people-appearances.ts`) finds them, marked "Because you follow <name>".
 * Follows are private to the owner, kept by the person's full name as People joins names.
 */

const DAY = 86_400_000;
/** Appearances taken into Inboxes per cron run, across everyone. */
export const DELIVERIES_PER_RUN = 40;
/** Guest-spot pushes are sent only between these local hours. */
const PUSH_FROM_HOUR = 8;
const PUSH_UNTIL_HOUR = 21;

export const followOptionsSchema = z
  .object({
    guests: z.boolean(),
    talks: z.boolean(),
    writing: z.boolean(),
    clips: z.boolean(),
    push: z.boolean(),
  })
  .strict();
export type FollowOptions = z.infer<typeof followOptionsSchema>;
export const DEFAULT_FOLLOW_OPTIONS: FollowOptions = {
  guests: true,
  talks: true,
  writing: true,
  clips: false,
  push: true,
};
export const followBodySchema = z
  .object({ options: followOptionsSchema.partial().optional() })
  .strict();

export interface FollowRow {
  owner_id: string;
  follow_key: string;
  name: string;
  aliases_json: string;
  handles_json: string;
  makes_json: string;
  options_json: string;
  last_push_at: string | null;
  created_at: string;
  updated_at: string;
}

const list = (value: string | null | undefined) => {
  try {
    const parsed = JSON.parse(value ?? '[]') as unknown;
    return Array.isArray(parsed) ? parsed.filter((v): v is string => typeof v === 'string') : [];
  } catch {
    return [];
  }
};
export function optionsOf(row: Pick<FollowRow, 'options_json'>): FollowOptions {
  try {
    return {
      ...DEFAULT_FOLLOW_OPTIONS,
      ...(JSON.parse(row.options_json) as Partial<FollowOptions>),
    };
  } catch {
    return DEFAULT_FOLLOW_OPTIONS;
  }
}

/**
 * The other full names a person goes by, as written (hosts named by sources, names on saves, and
 * the names an owner's rename or merge left behind), for the finder to search and to find the
 * follow again.
 */
export function aliasesOf(person: Person) {
  const own = joinKey(person.name);
  return [
    ...new Map(
      personNames(person)
        .filter((name) => joinKey(name) !== own)
        .map((name) => [joinKey(name), name] as const)
    ).values(),
  ].slice(0, 12);
}

/**
 * Every key a person goes by: their name, the names they were joined from, and the normalized
 * names their parts are keyed by (`identityKeys`), so a follow made under an earlier name or
 * before a merge is still theirs.
 */
const keysOf = (person: Person) => identityKeys(person);

/** The owner's follows, to tell which people they follow everywhere. */
export class PersonFollows {
  constructor(private readonly rows: FollowRow[] = []) {}

  /** The follow that is this person: by their name first, then by any name either goes by. */
  of(person: Person): FollowRow | null {
    const keys = keysOf(person);
    return (
      this.rows.find((row) => keys.has(row.follow_key)) ??
      this.rows.find((row) => list(row.aliases_json).some((alias) => keys.has(joinKey(alias)))) ??
      null
    );
  }

  has(person: Person) {
    return this.of(person) !== null;
  }

  options(person: Person) {
    const row = this.of(person);
    return row ? optionsOf(row) : null;
  }
}

export async function personFollows(env: Env, owner: string) {
  return new PersonFollows(
    await all<FollowRow>(
      env.DB,
      'SELECT * FROM person_follows WHERE owner_id=? ORDER BY created_at LIMIT 1000',
      owner
    )
  );
}

/** Follows a person everywhere, or changes what following them brings. */
export async function followPerson(
  env: Env,
  owner: string,
  person: Person,
  options: Partial<FollowOptions> = {}
) {
  if (!fullName(person.name) || notAPerson(person.name))
    throw new ApiError(
      422,
      'full_name_required',
      'Only someone with a full name can be followed everywhere'
    );
  const existing = (await personFollows(env, owner)).of(person);
  const timestamp = now();
  const merged = { ...(existing ? optionsOf(existing) : DEFAULT_FOLLOW_OPTIONS), ...options };
  const aliases = JSON.stringify(aliasesOf(person));
  const handles = JSON.stringify(
    person.links.map((link) => `${link.platform}:${link.handle}`).slice(0, 20)
  );
  const makes = JSON.stringify(person.makes.map((make) => make.creator).slice(0, 24));
  await atomicOwnerWrite(env, owner, [
    existing
      ? stmt(
          env.DB,
          'UPDATE person_follows SET name=?,aliases_json=?,handles_json=?,makes_json=?,options_json=?,updated_at=? WHERE owner_id=? AND follow_key=?',
          person.name,
          aliases,
          handles,
          makes,
          JSON.stringify(merged),
          timestamp,
          owner,
          existing.follow_key
        )
      : stmt(
          env.DB,
          `INSERT INTO person_follows(owner_id,follow_key,name,aliases_json,handles_json,makes_json,options_json,created_at,updated_at)
            VALUES(?,?,?,?,?,?,?,?,?)`,
          owner,
          joinKey(person.name),
          person.name,
          aliases,
          handles,
          makes,
          JSON.stringify(merged),
          timestamp,
          timestamp
        ),
  ]);
}

/** Stops following a person everywhere. What already arrived stays where it is. */
export async function unfollowPerson(env: Env, owner: string, person: Person) {
  const existing = (await personFollows(env, owner)).of(person);
  if (!existing) return;
  await atomicOwnerWrite(env, owner, [
    stmt(
      env.DB,
      'DELETE FROM person_follows WHERE owner_id=? AND follow_key=?',
      owner,
      existing.follow_key
    ),
  ]);
}

type Delivery = AppearanceRow & {
  owner_id: string;
  follow_key: string;
  follow_name: string;
  options_json: string;
};

/** Whether an appearance is something this follow asked for. */
export function wanted(
  row: Pick<AppearanceRow, 'kind' | 'duration_seconds'>,
  options: FollowOptions
) {
  if (row.kind === 'guest' && !options.guests) return false;
  if (row.kind === 'talk' && !options.talks) return false;
  if (!options.clips && row.duration_seconds != null && row.duration_seconds < CLIP_SECONDS)
    return false;
  return true;
}

function feedEntry(row: AppearanceRow): FeedEntry {
  return {
    id: row.id,
    url: row.url,
    title: row.title,
    kind: appearanceType(row),
    ...(row.show_name ? { creator: row.show_name } : {}),
    ...(row.published_at ? { publishedAt: row.published_at } : {}),
    ...(row.duration_seconds ? { durationSeconds: row.duration_seconds } : {}),
    ...(row.thumbnail?.startsWith('https://') ? { thumbnail: row.thumbnail } : {}),
    enclosures: row.audio_url ? [{ url: row.audio_url, type: 'audio/mpeg' }] : [],
    transcripts: [],
  };
}

/**
 * Takes one appearance into one owner's Inbox, the way a subscription would: a received item
 * with its arrival and an enrichment job carrying what the directory said. Never touches an
 * item the owner already has in any state (saved, dismissed, deleted): it is only marked seen.
 */
export async function deliverAppearance(env: Env, row: Delivery) {
  const owner = row.owner_id;
  const seen = (itemId: string | null) =>
    stmt(
      env.DB,
      'INSERT OR IGNORE INTO person_follow_seen(owner_id,appearance_id,follow_key,item_id,created_at) VALUES(?,?,?,?,?)',
      owner,
      row.id,
      row.follow_key,
      itemId,
      now()
    );
  if (!wanted(row, optionsOf(row))) {
    await atomicOwnerWrite(env, owner, [seen(null)]);
    return { itemId: null, created: false };
  }
  const { content, itemId } = await personalContentIdentity(env, owner, row.url);
  const entry = feedEntry(row);
  return atomicItemWrite(env, owner, itemId, async (existing) => {
    if (existing) return { statements: [seen(null)], result: { itemId, created: false } };
    const generation = await ownerGeneration(env, owner);
    const timestamp = now();
    const guard = id('guard');
    return {
      statements: [
        // Still followed, and the account was not erased, when the batch runs.
        stmt(
          env.DB,
          'INSERT INTO write_guards(id,valid) SELECT ?,EXISTS(SELECT 1 FROM person_follows WHERE owner_id=? AND follow_key=?)',
          guard,
          owner,
          row.follow_key
        ),
        stmt(
          env.DB,
          'INSERT OR IGNORE INTO content_items(id,identity_key,canonical_url,platform,kind,created_at) VALUES(?,?,?,?,?,?)',
          content.id,
          content.key,
          content.url,
          content.platform,
          content.kind,
          timestamp
        ),
        stmt(
          env.DB,
          "INSERT OR IGNORE INTO personal_items(id,owner_id,content_id,status,created_at,saved_at,updated_at,content_type,generation,decision_at,decision_origin) VALUES(?,?,?,'received',?,NULL,?,?,?,?,'automatic')",
          itemId,
          owner,
          content.id,
          timestamp,
          timestamp,
          entry.kind,
          generation,
          timestamp
        ),
        stmt(env.DB, 'UPDATE personal_items SET revision=revision+1 WHERE id=?', itemId),
        stmt(
          env.DB,
          'INSERT OR IGNORE INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at,input_url,reason_json) VALUES(?,?,?,?,?,NULL,?,?,?)',
          await stableId('sav', 'person', owner, row.id),
          owner,
          itemId,
          'zine:person',
          'person',
          timestamp,
          row.url,
          JSON.stringify({ kind: 'person', personName: row.follow_name })
        ),
        stmt(
          env.DB,
          `INSERT OR IGNORE INTO jobs(id,owner_id,item_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES(?,?,?,'enrich',?,'pending',?,?,?)`,
          await stableId('job', 'person', owner, row.id),
          owner,
          itemId,
          JSON.stringify({
            contentId: content.id,
            url: content.url,
            generation,
            metadataOnly: false,
            feedSourceUrl: row.url,
            feedEntry: entry,
          }),
          timestamp,
          timestamp,
          timestamp
        ),
        seen(itemId),
        stmt(env.DB, 'DELETE FROM write_guards WHERE id=?', guard),
      ],
      result: { itemId, created: true },
    };
  });
}

/** The owner's local date and hour: from their device's time zone, else UTC. */
async function ownerClock(env: Env, owner: string, at: Date) {
  const zone = await stmt(
    env.DB,
    'SELECT time_zone FROM devices WHERE owner_id=? AND time_zone IS NOT NULL ORDER BY updated_at DESC LIMIT 1',
    owner
  ).first<string>('time_zone');
  const local = zone ? localTime(at, zone) : null;
  return {
    zone: local ? zone : null,
    date: local?.date ?? at.toISOString().slice(0, 10),
    hour: local?.hour ?? at.getUTCHours(),
  };
}

/**
 * A guest-spot push, if this owner may have one now: at most one a local day, never at night.
 * Returns whether one was sent.
 */
export async function pushGuestSpot(
  env: Env,
  row: Delivery,
  at: Date,
  push: (env: Env, owner: string, message: PushMessage) => Promise<PushResult> = pushToOwner
) {
  if (row.kind !== 'guest' || !optionsOf(row).push) return false;
  const clock = await ownerClock(env, row.owner_id, at);
  if (clock.hour < PUSH_FROM_HOUR || clock.hour >= PUSH_UNTIL_HOUR) return false;
  const last = await stmt(
    env.DB,
    'SELECT MAX(last_push_at) AS last FROM person_follows WHERE owner_id=?',
    row.owner_id
  ).first<string | null>('last');
  if (last) {
    const lastAt = new Date(last);
    const lastDate = clock.zone
      ? localTime(lastAt, clock.zone)?.date
      : lastAt.toISOString().slice(0, 10);
    if (lastDate === clock.date) return false;
  }
  const result = await push(env, row.owner_id, {
    title: `${row.follow_name} is on ${row.show_name ?? 'a new show'}`,
    body: row.title,
    collapseId: 'person-follow',
  });
  if (!result.sent) return false;
  await stmt(
    env.DB,
    'UPDATE person_follows SET last_push_at=? WHERE owner_id=? AND follow_key=?',
    at.toISOString(),
    row.owner_id,
    row.follow_key
  ).run();
  return true;
}

/**
 * One cron run of the intake: appearances from the last 14 days that a follow has not handled,
 * oldest first, `limit` of them, each into its owner's Inbox (or passed over), with a push for a
 * new guest spot when the owner may have one.
 */
export async function deliverFollows(
  env: Env,
  options: {
    at?: Date;
    limit?: number;
    push?: (env: Env, owner: string, message: PushMessage) => Promise<PushResult>;
  } = {}
) {
  const at = options.at ?? new Date();
  const rows = await all<Delivery>(
    env.DB,
    `SELECT a.*,f.owner_id,f.follow_key,f.name AS follow_name,f.options_json FROM person_appearances a
      JOIN person_follows f ON f.follow_key=a.name_key
      WHERE a.published_at>=? AND NOT EXISTS(SELECT 1 FROM person_follow_seen s WHERE s.owner_id=f.owner_id AND s.appearance_id=a.id)
      ORDER BY a.published_at,a.id,f.owner_id LIMIT ?`,
    new Date(at.getTime() - (APPEARANCE_DAYS - 1) * DAY).toISOString(),
    options.limit ?? DELIVERIES_PER_RUN
  );
  const result = { delivered: 0, passed: 0, pushed: 0, failed: 0 };
  for (const row of rows) {
    try {
      const delivered = await deliverAppearance(env, row);
      if (!delivered.created) {
        result.passed++;
        continue;
      }
      result.delivered++;
      if (await pushGuestSpot(env, row, at, options.push)) result.pushed++;
    } catch (error) {
      result.failed++;
      console.warn(
        JSON.stringify({
          event: 'person_follow_delivery_failed',
          code: error instanceof ApiError ? error.code : 'processing_error',
        })
      );
    }
  }
  return result;
}
