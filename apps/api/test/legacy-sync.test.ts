import { Miniflare } from 'miniflare';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { deleteItem, getItem, patchItem, save, updateProgress } from '../src/items';
import { stableId } from '../src/lib';
import { contentIdentity } from '../src/identity';
import { legacySyncStatus, syncLegacy } from '../src/legacy-sync';
import { recentlyOpened, recordOpen } from '../src/opens';
import { eraseAccountData } from '../src/portability';
import type { Env } from '../src/types';

const owner = 'legacy-sync-owner';
const principal = { userId: owner, contributor: 'user:test' };
const at = (minute: number) => new Date(Date.UTC(2026, 0, 1, 12, minute)).toISOString();

describe('incremental sync from the previous app', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let legacyRuntime: Miniflare;
  let legacy: D1Database;
  let env: Env;
  let sequence = 0;

  beforeAll(async () => {
    runtime = await runtimeHarness();
    legacyRuntime = new Miniflare({
      modules: true,
      script: 'export default { fetch() { return new Response(null); } }',
      d1Databases: { LEGACY: 'legacy-source' },
    });
    legacy = (await legacyRuntime.getD1Database('LEGACY')) as unknown as D1Database;
    await legacy.batch(
      [
        `CREATE TABLE creators(id TEXT PRIMARY KEY,name TEXT,image_url TEXT)`,
        `CREATE TABLE items(id TEXT PRIMARY KEY,provider TEXT,provider_id TEXT,canonical_url TEXT,content_type TEXT,
          title TEXT,summary TEXT,publisher TEXT,thumbnail_url TEXT,duration INTEGER,published_at TEXT,
          podcast_destinations TEXT,word_count INTEGER,reading_time_minutes INTEGER,article_content_key TEXT,
          creator_id TEXT,created_at TEXT,updated_at TEXT)`,
        `CREATE TABLE article_body_states(item_id TEXT PRIMARY KEY,current_version_id TEXT)`,
        `CREATE TABLE user_items(id TEXT PRIMARY KEY,user_id TEXT,item_id TEXT,state TEXT,ingested_at TEXT,
          bookmarked_at TEXT,archived_at TEXT,last_opened_at TEXT,handoff_url TEXT,progress_position INTEGER,
          progress_duration INTEGER,progress_updated_at TEXT,is_finished INTEGER NOT NULL DEFAULT 0,
          finished_at TEXT,created_at TEXT,updated_at TEXT)`,
      ].map((sql) => legacy.prepare(sql))
    );
    env = {
      DB: runtime.db,
      LEGACY_DB: legacy,
      LEGACY_SYNC_OWNER: owner,
      LEGACY_SYNC_MODE: 'apply',
    } as unknown as Env;
  });
  afterAll(async () => {
    await runtime?.close();
    await legacyRuntime?.dispose();
  });

  /** A row in the previous app, as its own writes leave it. */
  async function source(
    name: string,
    fields: Record<string, string | number | null>,
    provider = 'YOUTUBE'
  ) {
    const url = `https://example.com/${name}`;
    await legacy
      .prepare(
        `INSERT OR IGNORE INTO items(id,provider,provider_id,canonical_url,content_type,title,created_at,updated_at)
        VALUES(?,?,?,?,'ARTICLE',?,?,?)`
      )
      .bind('content-' + name, provider, name, url, 'Title ' + name, at(0), at(0))
      .run();
    const row = {
      state: 'INBOX',
      ingested_at: at(0),
      bookmarked_at: null,
      archived_at: null,
      progress_position: null,
      progress_updated_at: null,
      is_finished: 0,
      finished_at: null,
      created_at: at(0),
      updated_at: at(++sequence),
      ...fields,
    };
    const columns = Object.keys(row);
    await legacy
      .prepare(
        `INSERT INTO user_items(id,user_id,item_id,${columns.join(',')}) VALUES(?,?,?,${columns.map(() => '?').join(',')})
        ON CONFLICT(id) DO UPDATE SET ${columns.map((column) => `${column}=excluded.${column}`).join(',')}`
      )
      .bind('ui-' + name, owner, 'content-' + name, ...Object.values(row))
      .run();
    return stableId('itm', owner, (await contentIdentity(url)).id);
  }
  /** An item this API received on its own, as a subscription delivery would leave it. */
  async function received(name: string) {
    const content = await contentIdentity(`https://example.com/${name}`);
    const itemId = await stableId('itm', owner, content.id);
    await runtime.db.batch([
      runtime.db
        .prepare(
          'INSERT INTO content_items(id,identity_key,canonical_url,platform,kind,created_at) VALUES(?,?,?,?,?,?)'
        )
        .bind(content.id, content.key, content.url, content.platform, content.kind, at(0)),
      runtime.db
        .prepare(
          `INSERT INTO personal_items(id,owner_id,content_id,status,archived,created_at,ingested_at,updated_at,
            revision,generation,decision_at,decision_origin) VALUES(?,?,?,'received',0,?,?,?,0,0,?,'automatic')`
        )
        .bind(itemId, owner, content.id, at(0), at(0), at(0), at(0)),
    ]);
    return itemId;
  }

  it('reports without writing until the mode is apply', async () => {
    const itemId = await source('first-bookmark', { state: 'BOOKMARKED', bookmarked_at: at(1) });
    expect(await syncLegacy({ ...env, LEGACY_SYNC_MODE: 'off' }, { dryRun: false })).toMatchObject({
      enabled: false,
      reason: 'mode_off',
    });
    const preview = await syncLegacy({ ...env, LEGACY_SYNC_MODE: 'off' });
    expect(preview).toMatchObject({ mode: 'dry-run', counts: { created: 1 }, caughtUp: true });
    expect(preview.changes).toEqual([
      { legacyId: 'ui-first-bookmark', itemId, action: 'created', detail: 'saved' },
    ]);
    await expect(getItem(env, owner, itemId)).rejects.toMatchObject({ status: 404 });
    expect((await legacySyncStatus(env, owner)).cursor).toBeNull();
  });

  it('creates a bookmark with its original date and does nothing on the next run', async () => {
    const itemId = await stableId(
      'itm',
      owner,
      (await contentIdentity('https://example.com/first-bookmark')).id
    );
    expect(await syncLegacy(env)).toMatchObject({ mode: 'apply', counts: { created: 1 } });
    expect(await getItem(env, owner, itemId)).toMatchObject({ status: 'saved', savedAt: at(1) });
    expect(
      await runtime.db
        .prepare("SELECT COUNT(*) AS n FROM jobs WHERE item_id=? AND kind='enrich'")
        .bind(itemId)
        .first('n')
    ).toBe(1);
    expect(await syncLegacy(env)).toMatchObject({ rows: 0, caughtUp: true });
  });

  it('leaves pollable inbox arrivals to this API and copies the ones it cannot poll', async () => {
    const video = await source('channel-upload', {});
    const newsletter = await source('newsletter-issue', {}, 'GMAIL');
    expect(await syncLegacy(env)).toMatchObject({ counts: { inboxLeftToNext: 1, created: 1 } });
    await expect(getItem(env, owner, video)).rejects.toMatchObject({ status: 404 });
    expect(await getItem(env, owner, newsletter)).toMatchObject({ status: 'received' });
    // Bookmarking the skipped arrival later brings it over.
    await source('channel-upload', { state: 'BOOKMARKED', bookmarked_at: at(30) });
    await syncLegacy(env);
    expect(await getItem(env, owner, video)).toMatchObject({ status: 'saved', savedAt: at(30) });
  });

  it('applies decisions to an item both inboxes received, then mirrors later changes', async () => {
    const itemId = await received('both-inboxes');
    await source('both-inboxes', {});
    expect(await syncLegacy(env)).toMatchObject({ counts: { attached: 1 } });
    expect(await getItem(env, owner, itemId)).toMatchObject({ status: 'received' });

    await source('both-inboxes', { state: 'BOOKMARKED', bookmarked_at: at(40) });
    expect(await syncLegacy(env)).toMatchObject({ counts: { updated: 1 } });
    expect(await getItem(env, owner, itemId)).toMatchObject({ status: 'saved', savedAt: at(40) });

    await source('both-inboxes', {
      state: 'ARCHIVED',
      bookmarked_at: at(40),
      archived_at: at(41),
      is_finished: 1,
      finished_at: at(41),
      progress_position: 90,
      progress_updated_at: at(41),
    });
    await syncLegacy(env);
    expect(await getItem(env, owner, itemId)).toMatchObject({
      status: 'saved',
      archived: true,
      progress: { position: 90, unit: 'seconds', completedAt: at(41) },
    });
  });

  it('keeps a newer decision and newer progress made here', async () => {
    const itemId = await stableId(
      'itm',
      owner,
      (await contentIdentity('https://example.com/both-inboxes')).id
    );
    await patchItem(env, owner, itemId, { archived: false });
    await updateProgress(env, principal, itemId, { completed: false });
    // The previous app only records that it was opened: nothing to apply.
    await source('both-inboxes', {
      state: 'ARCHIVED',
      bookmarked_at: at(40),
      archived_at: at(41),
      is_finished: 1,
      finished_at: at(41),
      progress_position: 90,
      progress_updated_at: at(41),
      last_opened_at: at(42),
    });
    expect(await syncLegacy(env)).toMatchObject({ counts: { keptNext: 1 } });
    expect(await getItem(env, owner, itemId)).toMatchObject({
      archived: false,
      progress: { completedAt: null },
    });
  });

  it('never lets a dismissal or an older bookmark replace a decision made here', async () => {
    const saved = (
      await save(env, principal, {
        url: 'https://example.com/saved-here',
        tags: [],
        collectionIds: [],
      })
    ).body.item.id;
    await source('saved-here', { state: 'ARCHIVED', archived_at: at(50) });
    const dismissed = await received('dismissed-here');
    await patchItem(env, owner, dismissed, { status: 'dismissed' });
    await source('dismissed-here', { state: 'BOOKMARKED', bookmarked_at: at(2) });
    expect(await syncLegacy(env)).toMatchObject({ counts: { attached: 2 } });
    expect(await getItem(env, owner, saved)).toMatchObject({ status: 'saved', archived: false });
    expect(await getItem(env, owner, dismissed)).toMatchObject({ status: 'dismissed' });
  });

  it('dismisses an untouched arrival here when the previous app archived it', async () => {
    const itemId = await received('archived-there');
    await source('archived-there', { state: 'ARCHIVED', archived_at: at(55) });
    await syncLegacy(env);
    expect(await getItem(env, owner, itemId)).toMatchObject({ status: 'dismissed' });
  });

  it('does not bring back an item deleted here, and records rows it cannot project', async () => {
    const itemId = await stableId(
      'itm',
      owner,
      (await contentIdentity('https://example.com/first-bookmark')).id
    );
    await deleteItem(env, owner, itemId);
    await source('first-bookmark', {
      state: 'BOOKMARKED',
      bookmarked_at: at(1),
      last_opened_at: at(56),
    });
    await source('broken', { state: 'BOOKMARKED', bookmarked_at: null });
    expect(await syncLegacy(env)).toMatchObject({ counts: { deletedInNext: 1, skipped: 1 } });
    await expect(getItem(env, owner, itemId)).rejects.toMatchObject({ status: 404 });
    const status = await legacySyncStatus(env, owner);
    expect(status).toMatchObject({ configured: true, mode: 'apply', lastError: null });
    expect(status.skips).toMatchObject([{ legacyId: 'ui-broken' }]);
    expect(await legacySyncStatus(env, 'someone-else')).toEqual({ configured: false });
  });

  it('treats progress rewritten here to the imported values as a newer write', async () => {
    const itemId = await source('progress-reset', {
      state: 'BOOKMARKED',
      bookmarked_at: at(3),
      progress_position: 60,
      progress_updated_at: at(3),
    });
    await syncLegacy(env);
    await updateProgress(env, principal, itemId, { position: 90, unit: 'seconds' });
    await updateProgress(env, principal, itemId, { position: 60, unit: 'seconds' });
    await source('progress-reset', {
      state: 'BOOKMARKED',
      bookmarked_at: at(3),
      progress_position: 75,
      progress_updated_at: at(4),
    });
    await syncLegacy(env);
    expect(await getItem(env, owner, itemId)).toMatchObject({ progress: { position: 60 } });
  });
  it('copies the previous app’s latest opens and keeps a newer open made here', async () => {
    const openedThere = new Date(Date.UTC(2026, 0, 1, 23)).toISOString();
    const itemId = await source('opened-there', {
      state: 'BOOKMARKED',
      bookmarked_at: at(40),
      last_opened_at: openedThere,
    });
    await syncLegacy(env);
    expect((await recentlyOpened(env, owner, 5)).items[0]).toMatchObject({
      id: itemId,
      openedAt: openedThere,
    });

    const later = new Date(Date.UTC(2026, 0, 2)).toISOString();
    expect(await recordOpen(env, owner, itemId, later)).toEqual({ itemId, openedAt: later });
    await syncLegacy(env);
    expect((await recentlyOpened(env, owner, 5)).items[0]).toMatchObject({
      id: itemId,
      openedAt: later,
    });

    await patchItem(env, owner, itemId, { archived: true });
    expect((await recentlyOpened(env, owner, 5)).items.map((item) => item.id)).not.toContain(
      itemId
    );
  });

  it('answers over HTTP only for the configured owner', async () => {
    const headers = { authorization: `Bearer ${await runtime.token('unconfigured-owner')}` };
    const status = await runtime.mf.dispatchFetch('http://localhost/v1/ops/legacy-sync', {
      headers,
    });
    expect(await status.json()).toEqual({ configured: false });
    const run = await runtime.mf.dispatchFetch('http://localhost/v1/ops/legacy-sync', {
      method: 'POST',
      headers,
    });
    expect(run.status).toBe(404);
  });

  it("copies the previous app's consumption events into the usage history once", async () => {
    await legacy
      .prepare(
        `CREATE TABLE IF NOT EXISTS user_item_consumption_events(id TEXT PRIMARY KEY,user_id TEXT,
          user_item_id TEXT,item_id TEXT,event_type TEXT,occurred_at INTEGER,position_seconds INTEGER,
          duration_seconds INTEGER,delta_seconds INTEGER,source TEXT,metadata TEXT)`
      )
      .run();
    const itemId = await source('history-item', { state: 'BOOKMARKED', bookmarked_at: at(40) });
    const events = [
      ['lev-1', 'SAVED', 41],
      ['lev-2', 'OPENED', 42],
      ['lev-3', 'PROGRESS_DELTA', 43],
      ['lev-4', 'MORE_LIKE_THIS', 44],
      ['lev-5', 'FINISHED', 45],
    ] as const;
    for (const [id, type, minute] of events)
      await legacy
        .prepare(
          `INSERT INTO user_item_consumption_events(id,user_id,user_item_id,item_id,event_type,occurred_at,source)
          VALUES(?,?,?,?,?,?,'TEST')`
        )
        .bind(id, owner, 'ui-history-item', 'content-history-item', type, Date.parse(at(minute)))
        .run();
    // An event for an item this API never imported is skipped.
    await legacy
      .prepare(
        `INSERT INTO user_item_consumption_events(id,user_id,user_item_id,item_id,event_type,occurred_at,source)
        VALUES('lev-6',?,'ui-unknown','content-unknown','OPENED',?,'TEST')`
      )
      .bind(owner, Date.parse(at(46)))
      .run();
    // The new app's own open, mirrored to the previous app a moment later as lev-7: kept once.
    await runtime.db
      .prepare(
        `INSERT INTO activity(id,owner_id,type,item_id,source,props_json,occurred_at,recorded_at)
        VALUES('act_app_open',?,'item_opened',?,'app','{}',?,?)`
      )
      .bind(owner, itemId, at(50), at(50))
      .run();
    await legacy
      .prepare(
        `INSERT INTO user_item_consumption_events(id,user_id,user_item_id,item_id,event_type,occurred_at,source)
        VALUES('lev-7',?,'ui-history-item','content-history-item','OPENED',?,'TEST')`
      )
      .bind(owner, Date.parse(at(50)) + 2000)
      .run();
    await syncLegacy(env, { dryRun: false });
    await syncLegacy(env, { dryRun: false });
    expect(
      await runtime.db
        .prepare("SELECT COUNT(*) AS n FROM activity WHERE item_id=? AND type='item_opened'")
        .bind(itemId)
        .first<number>('n')
    ).toBe(2);
    const rows = (
      await runtime.db
        .prepare(
          "SELECT type,source,props_json,occurred_at FROM activity WHERE item_id=? AND source='legacy' ORDER BY occurred_at"
        )
        .bind(itemId)
        .all<{ type: string; source: string; props_json: string; occurred_at: string }>()
    ).results;
    expect(rows.map((row) => [row.type, JSON.parse(row.props_json)])).toEqual([
      ['item_saved', {}],
      ['item_opened', {}],
      ['item_feedback', { signal: 'more' }],
      ['item_finished', {}],
    ]);
    expect(rows[1].occurred_at).toBe(at(42));
  });
  it('stops for good once the account data here is erased', async () => {
    await eraseAccountData(env, owner);
    await source('after-erasure', { state: 'BOOKMARKED', bookmarked_at: at(58) });
    expect(await syncLegacy(env)).toEqual({ enabled: false, reason: 'owner_data_erased' });
  });
});
