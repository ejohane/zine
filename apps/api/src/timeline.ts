/**
 * Admin timeline: what one account did, session by session, for ADMIN_OWNERS (src/admin.ts). The
 * answer to "what did my friend actually do?": each session's start, length, app version and the
 * screens and items in order, the first-run steps they reached, the sources they follow, and the
 * crashes, hangs and failed requests their app reported. Read from `activity` (docs/activity.md),
 * so it holds what that table holds: ids, labels and numbers, plus each item's content type and
 * creator, and its title when ADMIN_ITEM_TITLES is on. Never a search's words or saved text. See docs/admin.md.
 */
import { adminTitlesShown, SHOWN_TITLE } from './admin-content';
import { all } from './lib';
import { SHOWN_CREATOR_NAME } from './query';
import type { Env } from './types';

/** A gap this long, or a new `session_started`, begins the next session (as the app counts). */
const SESSION_GAP_MS = 30 * 60 * 1000;
/** The newest events read for one account and period; older ones are left out (`truncated`). */
export const TIMELINE_EVENT_LIMIT = 3000;
const PROBLEM_LIMIT = 50;

type Props = Record<string, string | number | boolean | null>;

type Row = {
  type: string;
  at: string;
  itemId: string | null;
  surface: string | null;
  source: string;
  props: string;
  itemType: string | null;
  creator: string | null;
  title: string | null;
};

export type TimelineEvent = {
  at: string;
  type: string;
  surface: string | null;
  itemId: string | null;
  item: { type: string | null; creator: string | null; title: string | null } | null;
  props: Props;
};

function parseProps(text: string): Props {
  try {
    const value = JSON.parse(text) as unknown;
    return value && typeof value === 'object' && !Array.isArray(value) ? (value as Props) : {};
  } catch {
    return {};
  }
}

const text = (value: unknown) => (typeof value === 'string' && value ? value : null);

function periodStart(days: number) {
  const now = new Date();
  const from = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  from.setUTCDate(from.getUTCDate() - (days - 1));
  return from.toISOString();
}

type Session = {
  startedAt: string;
  endedAt: string;
  seconds: number;
  source: string;
  appVersion: string | null;
  /** Screens in the order they were opened, a repeat of the one before left out. */
  screens: string[];
  counts: {
    shown: number;
    opened: number;
    progressed: number;
    finished: number;
    saved: number;
    triaged: number;
    searches: number;
    errors: number;
  };
  events: TimelineEvent[];
};

/** Splits events (oldest first, crash reports already taken out) into sessions, newest first. */
export function sessionize(events: (TimelineEvent & { source: string })[]): Session[] {
  const sessions: Session[] = [];
  let current: Session | null = null;
  let lastAt = 0;
  for (const { source, ...event } of events) {
    const at = Date.parse(event.at);
    if (
      !current ||
      event.type === 'session_started' ||
      source !== current.source ||
      at - lastAt > SESSION_GAP_MS
    ) {
      current = {
        startedAt: event.at,
        endedAt: event.at,
        seconds: 0,
        source,
        appVersion: null,
        screens: [],
        counts: {
          shown: 0,
          opened: 0,
          progressed: 0,
          finished: 0,
          saved: 0,
          triaged: 0,
          searches: 0,
          errors: 0,
        },
        events: [],
      };
      sessions.push(current);
    }
    lastAt = at;
    current.endedAt = event.at;
    current.seconds = Math.max(
      0,
      Math.round((Date.parse(current.endedAt) - Date.parse(current.startedAt)) / 1000)
    );
    current.events.push(event);
    const counts = current.counts;
    switch (event.type) {
      case 'session_started':
        current.appVersion = text(event.props.appVersion);
        break;
      case 'screen_viewed': {
        const screen = text(event.props.screen);
        if (screen && current.screens.at(-1) !== screen) current.screens.push(screen);
        break;
      }
      case 'item_shown':
        counts.shown++;
        break;
      case 'item_opened':
        counts.opened++;
        break;
      case 'item_progressed':
        counts.progressed++;
        break;
      case 'item_finished':
        counts.finished++;
        break;
      case 'item_saved':
        counts.saved++;
        break;
      case 'inbox_triaged':
        counts.triaged++;
        break;
      case 'search_run':
        counts.searches++;
        break;
      case 'app_error':
        counts.errors++;
        break;
    }
  }
  return sessions.reverse();
}

export async function adminTimeline(env: Env, owner: string, days: number) {
  const from = periodStart(days);
  const titles = adminTitlesShown(env);
  const [rows, following] = await Promise.all([
    all<Row>(
      env.DB,
      `SELECT a.type,a.occurred_at AS at,a.item_id AS itemId,a.surface,a.source,a.props_json AS props,
        COALESCE(p.content_type,c.kind) AS itemType,
        CASE WHEN p.id IS NULL THEN NULL ELSE ${SHOWN_CREATOR_NAME} END AS creator,
        ${titles ? `CASE WHEN p.id IS NULL THEN NULL ELSE ${SHOWN_TITLE} END` : 'NULL'} AS title
      FROM activity a
      LEFT JOIN personal_items p ON p.id=a.item_id AND p.owner_id=a.owner_id
      LEFT JOIN content_items c ON c.id=p.content_id
      WHERE a.owner_id=? AND a.occurred_at>=? AND a.source!='legacy'
      ORDER BY a.occurred_at DESC,a.recorded_at DESC LIMIT ?`,
      owner,
      from,
      TIMELINE_EVENT_LIMIT
    ),
    all<{
      name: string | null;
      platform: string;
      url: string;
      status: string;
      followedAt: string;
      autoSave: number;
    }>(
      env.DB,
      `SELECT s.name,s.platform,s.url,sub.status,sub.created_at AS followedAt,sub.auto_save AS autoSave
      FROM subscriptions sub JOIN sources s ON s.id=sub.source_id
      WHERE sub.owner_id=? ORDER BY sub.created_at,s.name`,
      owner
    ),
  ]);

  const events = rows.reverse().map((row) => ({
    at: row.at,
    type: row.type,
    surface: row.surface,
    itemId: row.itemId,
    item: row.itemId ? { type: row.itemType, creator: row.creator, title: row.title } : null,
    props: parseProps(row.props),
    source: row.source,
  }));

  // MetricKit reports a day's crashes and hangs at once, timed by the day they happened, so they
  // are listed apart from the sessions.
  const diagnostics = events.filter((event) => event.type === 'app_diagnostic');
  const errors = events.filter((event) => event.type === 'app_error');
  const sessions = sessionize(events.filter((event) => event.type !== 'app_diagnostic'));

  // The newest session that says which app it was (an app from before Dec 18, 2026 doesn't).
  const latestStart = [...events]
    .reverse()
    .find((event) => event.type === 'session_started' && text(event.props.appVersion));
  const steps = events.filter((event) => event.type === 'onboarding_step');
  const reached = new Map<string, string>();
  for (const step of steps) {
    const name = text(step.props.step);
    if (name && !reached.has(name)) reached.set(name, step.at);
  }
  const ending = steps.find(
    (step) => step.props.action === 'completed' || step.props.action === 'skipped'
  );
  const kindCount = (kind: string) =>
    diagnostics.filter((event) => event.props.kind === kind).length;
  const strip = ({ source: _source, ...event }: (typeof events)[number]) => event;

  return {
    owner,
    period: { days, from, to: new Date().toISOString() },
    truncated: rows.length >= TIMELINE_EVENT_LIMIT,
    app: latestStart
      ? {
          version: text(latestStart.props.appVersion),
          build: text(latestStart.props.build),
          os: text(latestStart.props.os),
          device: text(latestStart.props.device),
          seenAt: latestStart.at,
        }
      : null,
    onboarding: {
      steps: [...reached].map(([step, at]) => ({ step, at })),
      lastStep: text(steps.at(-1)?.props.step),
      ended: ending
        ? { at: ending.at, action: String(ending.props.action), step: text(ending.props.step) }
        : null,
    },
    following: following.map((source) => ({
      name: source.name,
      platform: source.platform,
      url: source.url,
      active: source.status === 'active',
      autoSave: source.autoSave === 1,
      followedAt: source.followedAt,
    })),
    problems: {
      crashes: kindCount('crash'),
      hangs: kindCount('hang'),
      otherDiagnostics: diagnostics.length - kindCount('crash') - kindCount('hang'),
      errors: errors.length,
      recent: [...diagnostics, ...errors]
        .sort((a, b) => b.at.localeCompare(a.at))
        .slice(0, PROBLEM_LIMIT)
        .map(strip),
    },
    sessions,
  };
}
