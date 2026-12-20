import { z } from 'zod4';
import {
  ApiError,
  all,
  atomicItemWrite,
  canonicalItemOperation,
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
  CHECKS_PER_RUN,
  CLIP_SECONDS,
  APPEARANCE_DAYS,
  DELIVERABLE,
  defaultJudge,
  defaultNet,
  deliveredUnchecked,
  failedRules,
  judgeAppearances,
  MIN_APPEARANCE_SECONDS,
  pendingChecks,
  RECHECK_STATE,
  verdictStatement,
  words,
  type AppearanceRow,
  type FinderNet,
  type Judge,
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
const storedOptions = (row: Pick<FollowRow, 'options_json'>) => {
  try {
    const parsed = JSON.parse(row.options_json) as unknown;
    return parsed && typeof parsed === 'object' ? (parsed as Record<string, unknown>) : {};
  } catch {
    return {};
  }
};
export function optionsOf(row: Pick<FollowRow, 'options_json'>): FollowOptions {
  const stored = storedOptions(row);
  const options = { ...DEFAULT_FOLLOW_OPTIONS };
  for (const key of Object.keys(options) as (keyof FollowOptions)[])
    if (typeof stored[key] === 'boolean') options[key] = stored[key];
  return options;
}
/** Channels and shows this follow no longer brings anything from ("Not an appearance"). */
export function blockedShowsOf(row: Pick<FollowRow, 'options_json'>) {
  const blocked = storedOptions(row).blockedShows;
  return Array.isArray(blocked)
    ? blocked.filter((show): show is string => typeof show === 'string')
    : [];
}
/** How many blocked shows a follow keeps, newest last. */
const BLOCKED_SHOWS = 100;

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
  const merged = {
    ...(existing ? optionsOf(existing) : DEFAULT_FOLLOW_OPTIONS),
    ...options,
  };
  const aliases = JSON.stringify(aliasesOf(person));
  const handles = JSON.stringify(
    person.links.map((link) => `${link.platform}:${link.handle}`).slice(0, 20)
  );
  const makes = JSON.stringify(person.makes.map((make) => make.creator).slice(0, 24));
  await atomicOwnerWrite(env, owner, [
    existing
      ? stmt(
          env.DB,
          // Blocked shows are kept from the row as stored when the write runs (not set by the
          // options sheet), so a "Not an appearance" at the same moment is never undone.
          `UPDATE person_follows SET name=?1,aliases_json=?2,handles_json=?3,makes_json=?4,
            options_json=CASE WHEN json_type(options_json,'$.blockedShows')='array'
              THEN json_set(?5,'$.blockedShows',json(json_extract(options_json,'$.blockedShows'))) ELSE ?5 END,
            updated_at=?6 WHERE owner_id=?7 AND follow_key=?8`,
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

/**
 * Whether an appearance is something this follow asked for: its kind, its length (15 minutes; a
 * YouTube video 3 with clips) and not on a channel or show the owner said is never them.
 */
export function wanted(
  row: Pick<AppearanceRow, 'kind' | 'duration_seconds' | 'show_name'> &
    Partial<Pick<AppearanceRow, 'found_via'>>,
  options: FollowOptions,
  blockedShows: string[] = []
) {
  if (row.kind === 'guest' && !options.guests) return false;
  if (row.kind === 'talk' && !options.talks) return false;
  const shortest =
    row.found_via === 'youtube' && options.clips ? CLIP_SECONDS : MIN_APPEARANCE_SECONDS;
  if (row.duration_seconds != null && row.duration_seconds < shortest) return false;
  if (row.show_name && blockedShows.some((show) => words(show) === words(row.show_name!)))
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
  if (!wanted(row, optionsOf(row), blockedShowsOf(row))) {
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
          JSON.stringify({
            kind: 'person',
            personName: row.follow_name,
            foundVia: row.found_via,
            ...(row.show_name ? { show: row.show_name } : {}),
          })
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
    /** Whether Claude checks candidates (the app has its key); then only appearances go. */
    checked?: boolean;
  } = {}
) {
  const at = options.at ?? new Date();
  const checked = options.checked ?? !!env.ANTHROPIC_API_KEY;
  // With the check, only what Claude called an appearance; without it, podcast episodes that
  // passed the candidate rules, and nothing from YouTube.
  const rows = await all<Delivery>(
    env.DB,
    `SELECT a.*,f.owner_id,f.follow_key,f.name AS follow_name,f.options_json FROM person_appearances a
      JOIN person_follows f ON f.follow_key=a.name_key
      WHERE a.published_at>=? AND ${checked ? "a.verdict='appearance'" : DELIVERABLE}
        AND NOT EXISTS(SELECT 1 FROM person_follow_seen s WHERE s.owner_id=f.owner_id AND s.appearance_id=a.id)
        AND NOT EXISTS(SELECT 1 FROM person_appearance_rejections r WHERE r.owner_id=f.owner_id AND r.content_id=a.content_id)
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

/**
 * Takes back an item a follow brought, when the owner never touched it: still waiting in the
 * Inbox (received: not saved, dismissed or deleted), never opened or played, and no other route
 * (a subscription, a hand save) brought it too. It is dismissed, as an automatic decision, in one
 * generation-fenced write that checks all of that again. Returns whether it was taken back.
 */
export async function retractDelivery(env: Env, owner: string, itemId: string) {
  const untouched = `NOT EXISTS(SELECT 1 FROM item_opens WHERE item_id=?1)
    AND NOT EXISTS(SELECT 1 FROM progress WHERE item_id=?1)
    AND NOT EXISTS(SELECT 1 FROM save_occurrences WHERE item_id=?1 AND route<>'person')
    AND EXISTS(SELECT 1 FROM save_occurrences WHERE item_id=?1 AND route='person')`;
  return canonicalItemOperation(env, owner, itemId, (canonical) =>
    atomicItemWrite(env, owner, canonical, async (row) => {
      if (!row || row.status !== 'received') return { statements: [], result: false };
      const clean = await stmt(env.DB, `SELECT ${untouched} AS clean`, canonical).first<number>(
        'clean'
      );
      if (!clean) return { statements: [], result: false };
      const timestamp = now();
      return {
        statements: [
          stmt(
            env.DB,
            `UPDATE personal_items SET status='dismissed',updated_at=?2,decision_at=?2,decision_origin='automatic',revision=revision+1
              WHERE id=?1 AND status='received' AND ${untouched}`,
            canonical,
            timestamp
          ),
        ],
        result: true,
      };
    })
  );
}

/** Takes back every untouched Inbox item this appearance brought, for each owner who got it. */
export async function retractAppearance(env: Env, appearanceId: string) {
  const seen = await all<{ owner_id: string; item_id: string }>(
    env.DB,
    'SELECT owner_id,item_id FROM person_follow_seen WHERE appearance_id=? AND item_id IS NOT NULL',
    appearanceId
  );
  let retracted = 0;
  for (const row of seen) {
    try {
      if (await retractDelivery(env, row.owner_id, row.item_id)) retracted++;
    } catch (error) {
      console.warn(
        JSON.stringify({
          event: 'person_follow_retract_failed',
          code: error instanceof ApiError ? error.code : 'processing_error',
        })
      );
    }
  }
  return retracted;
}

/**
 * Inbox items an appearance brought that a verdict says should be taken back but are still there
 * and untouched: a retraction that failed before (a D1 error, a lost write race). Each run tries
 * them again, so a failure is never final.
 */
export function retryRetractions(env: Env, limit = CHECKS_PER_RUN) {
  return takeBack(
    env,
    `EXISTS(SELECT 1 FROM person_follow_seen s JOIN person_appearances a ON a.id=s.appearance_id
      WHERE s.owner_id=p.owner_id AND (s.item_id=p.id OR a.content_id=p.content_id)
        AND a.verdict IS NOT NULL AND a.verdict<>'appearance')`,
    limit
  );
}

/**
 * Following a person no longer brings anything into the Inbox (Erik, 20 Dec 2026): found
 * appearances show on the person's page and in Lately only. This takes back, a batch per run,
 * every item a follow brought that is still in an Inbox untouched (never opened, no progress, no
 * other route). Opened or saved ones stay where they are.
 */
export function withdrawFollowDeliveries(env: Env, limit = 200) {
  return takeBack(env, '1=1', limit);
}

/**
 * Items a follow brought (an arrival with route `person`), still waiting untouched in an Inbox,
 * matching `which`. Found by their arrival rather than `person_follow_seen.item_id`, so an item
 * that identity reconciliation replaced (its arrivals move to the new one) and an appearance the
 * finder has since forgotten are both reached.
 */
async function takeBack(env: Env, which: string, limit: number) {
  const rows = await all<{ owner_id: string; item_id: string }>(
    env.DB,
    `SELECT DISTINCT p.owner_id,p.id AS item_id FROM save_occurrences r
      JOIN personal_items p ON p.id=r.item_id AND p.owner_id=r.owner_id
      WHERE r.route='person' AND p.status='received' AND ${which}
        AND NOT EXISTS(SELECT 1 FROM item_opens o WHERE o.item_id=p.id)
        AND NOT EXISTS(SELECT 1 FROM progress g WHERE g.item_id=p.id)
        AND NOT EXISTS(SELECT 1 FROM save_occurrences o WHERE o.item_id=p.id AND o.route<>'person')
      LIMIT ?`,
    limit
  );
  let retracted = 0;
  for (const row of rows) {
    try {
      if (await retractDelivery(env, row.owner_id, row.item_id)) retracted++;
    } catch (error) {
      console.warn(
        JSON.stringify({
          event: 'person_follow_retract_failed',
          code: error instanceof ApiError ? error.code : 'processing_error',
        })
      );
    }
  }
  return retracted;
}

/**
 * One cron run of the check (docs/people.md, "Follow a person"), between the finder and the
 * intake. First, until it is done (`service_state`), the one-time re-check of appearances
 * delivered before the check existed: the candidate rules again, then Claude; those that fail are
 * marked `about` and taken back from Inboxes where untouched. Then the new candidates, of names
 * someone still follows. At most `limit` candidates go to Claude per run. Without the app's Claude
 * key nothing is checked (and nothing new from YouTube is delivered); that is logged and counted.
 */
export async function checkFollowAppearances(
  env: Env,
  options: { at?: number; judge?: Judge | null; net?: FinderNet; limit?: number } = {}
) {
  const at = options.at ?? Date.now();
  const judge = options.judge === undefined ? defaultJudge(env) : (options.judge ?? undefined);
  const limit = options.limit ?? CHECKS_PER_RUN;
  const result = { rechecked: 0, checked: 0, about: 0, failed: 0, retracted: 0, waiting: 0 };
  result.retracted += await retryRetractions(env);
  if (!judge) {
    const waiting = await stmt(
      env.DB,
      `SELECT COUNT(*) AS n FROM person_appearances a WHERE a.verdict IS NULL AND a.found_via='youtube'
        AND a.name_key IN (SELECT follow_key FROM person_follows)`
    ).first<number>('n');
    result.waiting = waiting ?? 0;
    if (result.waiting)
      console.warn(
        JSON.stringify({ event: 'person_appearance_check_unavailable', waiting: result.waiting })
      );
    return result;
  }
  const settle = async (verdicts: { id: string; verdict: string }[]) => {
    for (const entry of verdicts) {
      if (entry.verdict === 'appearance') continue;
      result.about++;
      result.retracted += await retractAppearance(env, entry.id);
    }
  };
  let budget = limit;
  const state = await stmt(
    env.DB,
    'SELECT value FROM service_state WHERE name=?',
    RECHECK_STATE
  ).first<string>('value');
  if (state !== 'done') {
    const rows = await deliveredUnchecked(env, budget);
    if (!rows.length)
      await stmt(
        env.DB,
        'INSERT INTO service_state(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value',
        RECHECK_STATE,
        'done'
      ).run();
    else {
      const failing = await failedRules(env, rows, options.net ?? defaultNet(env), at);
      if (failing.size)
        await env.DB.batch(
          [...failing].map(([id, reason]) => verdictStatement(env, id, 'about', reason))
        );
      await settle([...failing.keys()].map((id) => ({ id, verdict: 'about' })));
      const judged = await judgeAppearances(
        env,
        rows.filter((row) => !failing.has(row.id)),
        judge
      );
      await settle(judged.verdicts);
      result.rechecked = rows.length;
      result.failed += judged.failed;
      budget -= rows.length - failing.size;
    }
  }
  if (budget > 0) {
    const pending = await pendingChecks(env, at, budget);
    // The candidate rules first: rows the finder kept before they existed (never delivered, so
    // not in the re-check) must pass them too. New rows pass again cheaply (channels are cached).
    const failing = pending.length
      ? await failedRules(env, pending, options.net ?? defaultNet(env), at)
      : new Map<string, string>();
    if (failing.size)
      await env.DB.batch(
        [...failing].map(([id, reason]) => verdictStatement(env, id, 'about', reason))
      );
    await settle([...failing.keys()].map((id) => ({ id, verdict: 'about' })));
    const rows = pending.filter((row) => !failing.has(row.id));
    const judged = await judgeAppearances(env, rows, judge);
    // A podcast episode delivered before the key existed may now be found not to be them.
    await settle(judged.verdicts);
    result.checked = judged.verdicts.length;
    result.failed += judged.failed;
  }
  if (result.rechecked || result.checked || result.failed)
    console.log(JSON.stringify({ event: 'person_appearances_checked', ...result }));
  return result;
}

export const notThemSchema = z.object({ itemId: z.string().min(1).max(200) }).strict();

/**
 * "Not an appearance" on an item: recorded for the owner (`person_appearance_rejections`), the
 * item dismissed if it waits in the Inbox, and when a follow brought it, that follow brings
 * nothing more from its channel or show (`blockedShows` in its options).
 */
export async function notThem(env: Env, owner: string, itemId: string) {
  return canonicalItemOperation(env, owner, itemId, async (canonical) => {
    const arrival = await stmt(
      env.DB,
      `SELECT s.follow_key,a.show_name,o.reason_json FROM save_occurrences o
        LEFT JOIN person_follow_seen s ON s.owner_id=o.owner_id AND s.item_id=o.item_id
        LEFT JOIN person_appearances a ON a.id=s.appearance_id
        WHERE o.owner_id=? AND o.item_id=? AND o.route='person' ORDER BY o.created_at DESC LIMIT 1`,
      owner,
      canonical
    ).first<{ follow_key: string | null; show_name: string | null; reason_json: string | null }>();
    let show = arrival?.show_name ?? null;
    let personName: string | null = null;
    try {
      const reason = JSON.parse(arrival?.reason_json ?? '{}') as {
        show?: unknown;
        personName?: unknown;
      };
      if (!show && typeof reason.show === 'string') show = reason.show;
      if (typeof reason.personName === 'string') personName = reason.personName;
    } catch {
      // No stored reason.
    }
    const followKey = arrival?.follow_key ?? (personName ? joinKey(personName) : null);
    const follow = followKey
      ? await stmt(
          env.DB,
          'SELECT * FROM person_follows WHERE owner_id=? AND follow_key=?',
          owner,
          followKey
        ).first<FollowRow>()
      : null;
    return atomicItemWrite(env, owner, canonical, async (row) => {
      if (!row || row.status === 'deleted') throw new ApiError(404, 'not_found', 'Item not found');
      const timestamp = now();
      const dismiss = row.status === 'received';
      const statements = [
        stmt(
          env.DB,
          `INSERT INTO person_appearance_rejections(owner_id,content_id,item_id,follow_key,show_name,created_at)
            VALUES(?,?,?,?,?,?) ON CONFLICT(owner_id,content_id) DO UPDATE SET item_id=excluded.item_id,
            follow_key=excluded.follow_key,show_name=excluded.show_name,created_at=excluded.created_at`,
          owner,
          row.content_id,
          canonical,
          follow?.follow_key ?? followKey,
          show,
          timestamp
        ),
      ];
      if (dismiss)
        statements.push(
          stmt(
            env.DB,
            "UPDATE personal_items SET status='dismissed',updated_at=?,decision_at=?,decision_origin='explicit',revision=revision+1 WHERE id=? AND status='received'",
            timestamp,
            timestamp,
            canonical
          )
        );
      let blockedShow: string | null = null;
      if (follow && show) {
        blockedShow = show;
        // Merged against the row as stored when the write runs, not the snapshot read above, so
        // two rejections at once both keep their show. Newest last, at most BLOCKED_SHOWS.
        statements.push(
          stmt(
            env.DB,
            `UPDATE person_follows SET options_json=json_set(options_json,'$.blockedShows',json((
                SELECT json_group_array(v) FROM (
                  SELECT v FROM (
                    SELECT v,k FROM (
                      SELECT value AS v,CAST(key AS INTEGER) AS k FROM json_each(
                        CASE WHEN json_type(person_follows.options_json,'$.blockedShows')='array'
                          THEN json_extract(person_follows.options_json,'$.blockedShows') ELSE '[]' END)
                      WHERE type='text' AND lower(trim(value))<>lower(trim(?1))
                      UNION ALL SELECT ?1,1000000000
                    ) ORDER BY k DESC LIMIT ?2
                  ) ORDER BY k
                )))),updated_at=?3 WHERE owner_id=?4 AND follow_key=?5`,
            show,
            BLOCKED_SHOWS,
            timestamp,
            owner,
            follow.follow_key
          )
        );
      }
      return { statements, result: { itemId: canonical, dismissed: dismiss, blockedShow } };
    });
  });
}
