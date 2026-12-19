import { activityStatement } from './activity';
import { claudeEditor, draftFromAnswer, editorSystem, HOME_DAILY_MIN_SAVES } from './home-daily';
import type { Editor, EditorAnswer } from './home-daily';
import { homeCandidates, homeTitleProblem, publishHome } from './home';
import type { HomeDraft } from './home';
import { ApiError, all, stmt } from './lib';
import { pushToOwner } from './push';
import type { PushMessage } from './push';
import type { Env } from './types';

/**
 * A new reader's first Home (docs/starter-edition.md). Until a reader has the 8 open saves the
 * daily edition needs, Home had nothing but "Nothing to pick up yet", even for a reader who had
 * just followed six sources. Now:
 *
 * - Following a source takes its recent back catalog as starter items (src/subscriptions.ts).
 * - Here, a reader under 8 open saves with at least `STARTER_MIN_ITEMS` items from the last two
 *   weeks (saves, starter items and Inbox arrivals) gets a starter edition built from them, at any
 *   hour, then rebuilt as new items land (at most `STARTER_BUILDS_PER_DAY` a day, 10 minutes apart).
 * - One push the next local morning at 8, and one more on day 5 only if nothing was opened.
 *
 * With 8 open saves the daily run (src/home-daily.ts) takes over and nothing here runs again.
 */

export const STARTER_MIN_ITEMS = 4;
export const STARTER_WINDOW_DAYS = 14;
const STARTER_BUILDS_PER_DAY = 4;
const REBUILD_GAP_MS = 10 * 60_000;
const PER_RUN = 3;
/** Local hour of the morning push. */
export const STARTER_PUSH_HOUR = 8;
/** Days after the first edition: the next morning, then once more if nothing was opened. */
const SECOND_PUSH_AFTER_DAYS = 4;

export const STARTER_GUIDANCE = `# Starter edition

This reader is new. They have fewer than 8 saves of their own, so this edition is built mostly
from what the shows, channels and newsletters they just followed published recently. Candidates
marked "waiting": true are not saved yet; the reader sees a save button on them. Treat them
exactly like saves when you choose and order.

## Size
- 6 to 12 candidates: 1 or 2 collections. 13 to 40: 2 to 4 collections. More: 3 to 5.
- Never pad. Every candidate may be left out.

## The first collection: "Start here"
- Title it exactly "Start here". Layout "spotlight".
- Four or more candidates, each from a different creator where the pool allows, the strongest
  and newest first. The first must have an image (hasImage).
- It is how the reader meets their sources, so prefer each source's best recent item over its
  newest clip or announcement.

## Other collections
- Themes that cut across sources (a topic, a question, a kind of listening), at least 4 items
  each, mixing creators and formats where the pool allows. A collection of one creator only when
  nothing else holds together.
- Use "grid" for a collection of 8 or more similar items, never twice in a row.
- Order within a collection: strongest and newest first, the first with an image.
- Each candidate appears at most once.

## Titles
- "Start here" for the first. The rest plain and descriptive, about 5 to 12 words, no
  clickbait, no questions, no emoji, no em or en dashes. Say what the items are about.

## Continuity
- When an edition exists, keep collections that still hold under the same titles, add new
  items near the top of the one they fit, and keep "Start here" first with what arrived newest.

## Never
- Invent items or facts. Use only candidate ids.
- Skip publishing: set publish to false only when fewer than ${STARTER_MIN_ITEMS} candidates are usable.
`;

type Candidates = Awaited<ReturnType<typeof homeCandidates>>;

const day = (at: Date) => at.toISOString().slice(0, 10);
const excluded = (env: Env) =>
  new Set(
    (env.HOME_DAILY_EXCLUDE ?? '')
      .split(',')
      .map((owner) => owner.trim())
      .filter(Boolean)
  );

/**
 * Readers due a starter edition now: under the daily edition's floor of open saves, with enough
 * recent items, and either no edition or newer items than it, within the day's build budget.
 */
export async function dueStarterOwners(env: Env, at: Date) {
  const since = new Date(at.getTime() - STARTER_WINDOW_DAYS * 86_400_000).toISOString();
  const rows = await all<{
    owner_id: string;
    pool: number;
    newest: string;
    edition_at: string | null;
    last_built_at: string | null;
    build_day: string | null;
    builds_today: number | null;
  }>(
    env.DB,
    `SELECT p.owner_id,COUNT(*) AS pool,MAX(COALESCE(p.saved_at,p.created_at)) AS newest,
      e.generated_at AS edition_at,s.last_built_at,s.build_day,s.builds_today
    FROM personal_items p
    LEFT JOIN home_editions e ON e.owner_id=p.owner_id
    LEFT JOIN starter_editions s ON s.owner_id=p.owner_id
    WHERE p.status IN ('saved','received') AND p.archived=0 AND COALESCE(p.saved_at,p.created_at)>=?
      AND (SELECT COUNT(*) FROM personal_items q WHERE q.owner_id=p.owner_id AND q.status='saved'
        AND q.archived=0)<?
    GROUP BY p.owner_id HAVING COUNT(*)>=?
    ORDER BY e.generated_at IS NOT NULL, e.generated_at`,
    since,
    HOME_DAILY_MIN_SAVES,
    STARTER_MIN_ITEMS
  );
  const skip = excluded(env);
  const today = day(at);
  return rows.filter((row) => {
    if (skip.has(row.owner_id)) return false;
    if (!row.edition_at) return true;
    if (row.newest <= row.edition_at) return false;
    if (row.last_built_at && at.getTime() - Date.parse(row.last_built_at) < REBUILD_GAP_MS)
      return false;
    if (row.build_day === today && (row.builds_today ?? 0) >= STARTER_BUILDS_PER_DAY) return false;
    return true;
  });
}

/**
 * Without Claude (no key, or the call failed): "Start here" with the newest item of each of up
 * to six creators (at least four items), then one collection per creator that still has two.
 */
export function fallbackStarterDraft(candidates: Candidates): HomeDraft | null {
  const items = candidates.items.filter((item) => !item.live);
  const byCreator = new Map<string, typeof items>();
  for (const item of items) {
    const creator = String(item.creator ?? item.platform);
    byCreator.set(creator, [...(byCreator.get(creator) ?? []), item]);
  }
  const lead = [...byCreator.values()]
    .map((list) => list.find((item) => item.hasImage) ?? list[0])
    .slice(0, 6);
  // Fewer than four sources: fill "Start here" up to four with their next newest.
  for (const item of items) {
    if (lead.length >= 4) break;
    if (!lead.includes(item)) lead.push(item);
  }
  const collections: EditorAnswer['collections'] = [];
  if (lead.length >= 2) collections.push({ title: 'Start here', itemIds: lead.map((i) => i.id) });
  const used = new Set(lead.map((item) => item.id));
  for (const [creator, list] of byCreator) {
    const rest = list.filter((item) => !used.has(item.id));
    const title = `More from ${creator}`.slice(0, 90);
    if (rest.length >= 2 && !homeTitleProblem(title))
      collections.push({ title, itemIds: rest.map((item) => item.id) });
  }
  return draftFromAnswer({ publish: true, collections }, candidates);
}

async function recordBuild(
  env: Env,
  owner: string,
  at: Date,
  extra: { editionId?: string; error?: string }
) {
  const timestamp = at.toISOString();
  await stmt(
    env.DB,
    `INSERT INTO starter_editions(owner_id,first_built_at,last_built_at,build_day,builds_today,edition_id,last_error)
      VALUES(?,?,?,?,1,?,?)
      ON CONFLICT(owner_id) DO UPDATE SET
        last_built_at=excluded.last_built_at,
        builds_today=CASE WHEN starter_editions.build_day=excluded.build_day
          THEN starter_editions.builds_today+1 ELSE 1 END,
        build_day=excluded.build_day,
        edition_id=COALESCE(excluded.edition_id,starter_editions.edition_id),
        last_error=excluded.last_error`,
    owner,
    timestamp,
    timestamp,
    day(at),
    extra.editionId ?? null,
    extra.error?.slice(0, 300) ?? null
  ).run();
}

/** Builds and publishes one reader's starter edition. Never throws; the outcome is recorded. */
export async function buildStarterEdition(
  env: Env,
  owner: string,
  editor: Editor | null,
  at = new Date()
) {
  try {
    const candidates = await homeCandidates(
      env,
      owner,
      { days: STARTER_WINDOW_DAYS, limit: 120, include: 'about' },
      at,
      'starter'
    );
    if (candidates.eligible >= HOME_DAILY_MIN_SAVES) return 'graduated' as const;
    if (candidates.items.length < STARTER_MIN_ITEMS) return 'skipped' as const;
    let draft: HomeDraft | null = null;
    let model = 'fallback';
    if (editor)
      try {
        const answer = await editor(candidates);
        draft = draftFromAnswer(answer.answer, candidates);
        model = answer.model;
      } catch (error) {
        console.warn(
          JSON.stringify({
            event: 'starter_editor_failed',
            reason: error instanceof Error ? error.message.slice(0, 80) : 'unknown',
          })
        );
      }
    draft ??= fallbackStarterDraft(candidates);
    if (!draft) {
      await recordBuild(env, owner, at, { error: 'no_draft' });
      return 'skipped' as const;
    }
    const { editionId } = await publishHome(
      env,
      owner,
      { draft, expectedEditionId: candidates.edition?.id ?? null },
      'server'
    );
    const items = draft.collections.reduce((sum, { itemIds }) => sum + itemIds.length, 0);
    await recordBuild(env, owner, at, { editionId });
    await activityStatement(env, {
      owner,
      type: 'starter_edition_built',
      source: 'server',
      props: {
        editionId,
        collections: draft.collections.length,
        items,
        waiting: candidates.items.filter((item) => item.waiting).length,
        model,
      },
      at: at.toISOString(),
    })
      .run()
      .catch(() => undefined);
    return 'published' as const;
  } catch (error) {
    const code =
      error instanceof ApiError ? error.code : error instanceof Error ? error.message : 'unknown';
    await recordBuild(env, owner, at, { error: code }).catch(() => undefined);
    return 'failed' as const;
  }
}

/** The local date and hour of an instant in an IANA time zone, or null for an unknown zone. */
export function localTime(at: Date, timeZone: string) {
  try {
    const parts = new Intl.DateTimeFormat('en-US', {
      timeZone,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      hourCycle: 'h23',
      weekday: 'long',
    }).formatToParts(at);
    const part = (type: string) => parts.find((p) => p.type === type)?.value ?? '';
    return {
      date: `${part('year')}-${part('month')}-${part('day')}`,
      hour: Number(part('hour')),
      weekday: part('weekday'),
    };
  } catch {
    return null;
  }
}

const daysBetween = (from: string, to: string) =>
  Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000);

/** "A", "A and B", "A, B and 2 more". */
export function namesLine(names: readonly string[]) {
  if (names.length <= 1) return names[0] ?? '';
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} more`;
}

/**
 * The morning push's words, from the edition's candidates: what arrived since `since` and from
 * whom, or for the last push, the lead item's title.
 */
export function starterPushMessage(
  candidates: Candidates,
  weekday: string,
  since: string,
  last: boolean
): PushMessage {
  const creators = new Set(candidates.items.map((item) => item.creator).filter(Boolean));
  const picks = candidates.items.length;
  const sources = creators.size;
  const fresh = [
    ...new Set(
      candidates.items
        .filter((item) => (item.publishedAt ?? '') >= since)
        .map((item) => item.creator)
        .filter((name): name is string => !!name)
    ),
  ];
  const collections = candidates.edition?.collections ?? [];
  const leadId = collections[0]?.itemIds[0];
  const lead = candidates.items.find((item) => item.id === leadId) ?? candidates.items[0];
  if (last && lead?.title)
    return {
      title: 'Still waiting for you',
      body: `${lead.title}${lead.creator ? `, from ${lead.creator}` : ''}. Plus ${picks - 1} more picks on Home.`,
      link: 'zine://home',
      collapseId: 'starter-edition',
    };
  const base = `${picks} picks from the ${sources} ${sources === 1 ? 'source' : 'sources'} you follow`;
  return {
    title: `Your ${weekday} edition`,
    body: fresh.length
      ? `New from ${namesLine(fresh.slice(0, 4))}, plus ${base}.`
      : `${base[0].toUpperCase()}${base.slice(1)}.`,
    link: 'zine://home',
    collapseId: 'starter-edition',
  };
}

/**
 * Morning pushes for readers with a starter edition: at `STARTER_PUSH_HOUR` in their device's time
 * zone, first on the first local day after the edition, then once more `SECOND_PUSH_AFTER_DAYS`
 * later only if they still opened nothing. Skipped on a morning they already opened something.
 * The edition is rebuilt first when anything new arrived. Never more than two; then never again.
 */
export async function runStarterPushes(env: Env, editor: Editor | null, at = new Date()) {
  const rows = await all<{
    owner_id: string;
    first_built_at: string;
    pushes: number;
    last_push_at: string | null;
    time_zone: string | null;
    opened: number;
    last_open: string | null;
  }>(
    env.DB,
    `SELECT s.owner_id,s.first_built_at,s.pushes,s.last_push_at,
      (SELECT d.time_zone FROM devices d WHERE d.owner_id=s.owner_id AND d.time_zone IS NOT NULL
        ORDER BY d.updated_at DESC LIMIT 1) AS time_zone,
      (SELECT COUNT(*) FROM item_opens o WHERE o.owner_id=s.owner_id AND o.opened_at>=s.first_built_at) AS opened,
      (SELECT MAX(o.opened_at) FROM item_opens o WHERE o.owner_id=s.owner_id) AS last_open
    FROM starter_editions s WHERE s.pushes<2`
  );
  let sent = 0;
  for (const row of rows) {
    if (!row.time_zone) continue;
    const local = localTime(at, row.time_zone);
    const first = localTime(new Date(row.first_built_at), row.time_zone);
    if (!local || !first || local.hour !== STARTER_PUSH_HOUR) continue;
    const age = daysBetween(first.date, local.date);
    const due = row.pushes === 0 ? age >= 1 : age >= 1 + SECOND_PUSH_AFTER_DAYS && !row.opened;
    if (!due) continue;
    if (
      row.last_push_at &&
      localTime(new Date(row.last_push_at), row.time_zone)?.date === local.date
    )
      continue;
    // Already reading this morning: no nudge needed.
    if (row.last_open && at.getTime() - Date.parse(row.last_open) < STARTER_PUSH_HOUR * 3_600_000) {
      const opened = localTime(new Date(row.last_open), row.time_zone);
      if (opened?.date === local.date) continue;
    }
    // Claim the push before sending, so two overlapping runs never send it twice.
    const claimed = await stmt(
      env.DB,
      'UPDATE starter_editions SET pushes=pushes+1,last_push_at=? WHERE owner_id=? AND pushes=?',
      at.toISOString(),
      row.owner_id,
      row.pushes
    ).run();
    if (!claimed.meta.changes) continue;
    await buildStarterEdition(env, row.owner_id, editor, at);
    const candidates = await homeCandidates(
      env,
      row.owner_id,
      { days: STARTER_WINDOW_DAYS, limit: 120 },
      at,
      'starter'
    );
    if (!candidates.items.length) continue;
    const since = row.last_push_at ?? row.first_built_at;
    const message = starterPushMessage(candidates, local.weekday, since, row.pushes === 1);
    const result = await pushToOwner(env, row.owner_id, message);
    if (result.sent) sent++;
    await activityStatement(env, {
      owner: row.owner_id,
      type: 'push_sent',
      source: 'server',
      props: { kind: row.pushes === 0 ? 'starter_day2' : 'starter_last', sent: result.sent },
      at: at.toISOString(),
    })
      .run()
      .catch(() => undefined);
  }
  return { sent };
}

/** One cron run: starter items for older follows, a few starter editions, then morning pushes. */
export async function runStarterEditions(
  env: Env,
  editor?: Editor | null,
  at = new Date(),
  backfill: (env: Env) => Promise<unknown> = async () => undefined
) {
  if (env.HOME_DAILY_MODE === 'off') return { built: 0, sent: 0 };
  await backfill(env);
  const edit =
    editor === undefined
      ? env.ANTHROPIC_API_KEY
        ? claudeEditor(env, undefined, editorSystem(STARTER_GUIDANCE))
        : null
      : editor;
  const owners = (await dueStarterOwners(env, at)).slice(0, PER_RUN);
  const outcomes: Record<string, number> = {};
  for (const { owner_id } of owners) {
    const outcome = await buildStarterEdition(env, owner_id, edit, at);
    outcomes[outcome] = (outcomes[outcome] ?? 0) + 1;
  }
  const { sent } = await runStarterPushes(env, edit, at);
  if (owners.length || sent)
    console.log(JSON.stringify({ event: 'starter_editions', ...outcomes, pushed: sent }));
  return { built: owners.length, outcomes, sent };
}
