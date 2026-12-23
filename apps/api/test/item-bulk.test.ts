import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { canonicalItemOperation, ApiError, ownedItem, all, stmt } from '../src/lib';
import {
  getItem,
  getItems,
  loadItems,
  save,
  saveSchema,
  shownFields,
  visibleContributions,
} from '../src/items';
import type { Env } from '../src/types';

/**
 * The item reader as it was before lists were loaded in bulk: one item at a time, each table
 * read separately and the creator record looked up per item. Kept verbatim as the oracle the
 * bulk reader must match byte for byte.
 */
async function itemOneByOne(env: Env, owner: string, itemId: string, include: string[] = []) {
  return canonicalItemOperation(env, owner, itemId, async (canonical) => {
    const personal = await ownedItem(env, owner, canonical);
    const content = await stmt(
      env.DB,
      'SELECT * FROM content_items WHERE id=?',
      personal.content_id
    ).first<{ id: string; canonical_url: string; platform: string; kind: string }>();
    if (!content) throw new ApiError(500, 'integrity_error', 'Item content is unavailable');
    const [contributions, context, tags, collections, progress, components, occurrences] =
      await Promise.all([
        visibleContributions(env, owner, content.id),
        all<{
          id: string;
          text: string;
          origin: string;
          contributor: string;
          created_at: string;
          updated_at: string;
        }>(
          env.DB,
          'SELECT id,text,origin,contributor,created_at,updated_at FROM context_entries WHERE item_id=? ORDER BY created_at,id',
          canonical
        ),
        all<{ tag: string }>(
          env.DB,
          'SELECT tag FROM item_tags WHERE item_id=? ORDER BY tag',
          canonical
        ),
        all<{ collection_id: string }>(
          env.DB,
          'SELECT collection_id FROM collection_members WHERE item_id=? ORDER BY collection_id',
          canonical
        ),
        stmt(env.DB, 'SELECT * FROM progress WHERE item_id=?', canonical).first<{
          position: number | null;
          unit: string | null;
          completed_at: string | null;
          started_at: string | null;
          updated_at: string;
        }>(),
        all<{ component: string; status: string; reason_code: string | null }>(
          env.DB,
          'SELECT component,status,reason_code FROM enrichment_components WHERE content_id=? AND owner_id=? ORDER BY component',
          content.id,
          owner
        ),
        all<{
          id: string;
          route: string;
          contributor: string;
          subscription_id: string | null;
          input_url: string | null;
          created_at: string;
        }>(
          env.DB,
          'SELECT id,route,contributor,subscription_id,created_at,input_url FROM save_occurrences WHERE item_id=? ORDER BY created_at,id',
          canonical
        ),
      ]);
    const { fields, selected } = await shownFields(env, content, contributions, include);
    return {
      id: canonical,
      status: personal.status,
      archived: !!personal.archived,
      createdAt: personal.created_at,
      ingestedAt: personal.ingested_at,
      savedAt: personal.saved_at,
      updatedAt: personal.updated_at,
      revision: personal.revision,
      content: {
        id: content.id,
        url: content.canonical_url,
        platform: content.platform,
        type: personal.content_type ?? content.kind,
        ...fields,
      },
      context: context.map((entry) => ({
        id: entry.id,
        text: entry.text,
        origin: entry.origin,
        contributor: entry.contributor,
        createdAt: entry.created_at,
        updatedAt: entry.updated_at,
      })),
      tags: tags.map((tag) => tag.tag),
      collectionIds: collections.map((collection) => collection.collection_id),
      progress: {
        position: progress?.position ?? null,
        unit: progress?.unit ?? null,
        completedAt: progress?.completed_at ?? null,
        startedAt: progress?.started_at ?? null,
        updatedAt: progress?.updated_at ?? null,
      },
      enrichment: {
        fields: selected,
        components: components.map((component) => ({
          component: component.component,
          status: component.status,
          reasonCode: component.reason_code,
        })),
      },
      occurrences: occurrences.map((occurrence) => ({
        id: occurrence.id,
        route: occurrence.route,
        inputUrl: occurrence.input_url,
        contributor: occurrence.contributor,
        subscriptionId: occurrence.subscription_id,
        createdAt: occurrence.created_at,
      })),
    };
  });
}

const A = { userId: 'bulk-owner-a', contributor: 'fixture' };
const B = { userId: 'bulk-owner-b', contributor: 'fixture' };
const CHANNEL = 'UCbulkbulkbulkbulkbulk12';
const VIDEO_CHANNEL = 'UCvideovideovideovideo12';

describe('item lists load a page in bulk', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  let otherToken: string;
  const ids: Record<string, string> = {};
  const contentOf: Record<string, string> = {};
  let sequence = 0;

  async function contribution(
    itemKey: string,
    field: string,
    value: unknown,
    options: {
      owner?: string | null;
      category?: 'source' | 'derived' | 'correction';
      priority?: number;
      artifact?: boolean;
    } = {}
  ) {
    const contributionId = `enr_bulk${String(++sequence).padStart(4, '0')}`;
    const at = new Date(Date.UTC(2026, 0, 1, 0, 0, sequence)).toISOString();
    let artifactKey: string | null = null;
    if (options.artifact) {
      artifactKey = `artifacts/${contributionId}.json`;
      await env.ARTIFACTS.put(artifactKey, JSON.stringify(value));
    }
    await runtime.db
      .prepare(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)'
      )
      .bind(
        contributionId,
        contentOf[itemKey],
        options.owner === undefined ? null : options.owner,
        field,
        artifactKey ? null : JSON.stringify(value),
        artifactKey,
        JSON.stringify({ method: 'fixture', observedAt: at }),
        'fixture',
        options.category ?? 'source',
        options.priority ?? 0,
        at,
        at
      )
      .run();
  }

  async function saveAs(
    principal: typeof A,
    key: string,
    url: string,
    extra: Record<string, unknown> = {}
  ) {
    const saved = await save(env, principal, saveSchema.parse({ url, ...extra }));
    ids[key] = saved.body.item.id;
    contentOf[key] = saved.body.item.contentId;
    await runtime.db
      .prepare('UPDATE personal_items SET saved_at=? WHERE id=?')
      .bind(new Date(Date.UTC(2026, 1, 1 + Object.keys(ids).length)).toISOString(), ids[key])
      .run();
  }

  async function list(path: string, bearer = token) {
    const response = await runtime.mf.dispatchFetch(`http://localhost/v1${path}`, {
      headers: { authorization: `Bearer ${bearer}` },
    });
    expect(response.status).toBe(200);
    return (await response.json()) as { items: { id: string }[]; nextCursor: string | null };
  }

  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(A.userId);
    otherToken = await runtime.token(B.userId);
    const now = new Date().toISOString();
    await runtime.db.batch([
      runtime.db
        .prepare(
          "INSERT INTO collections(id,owner_id,name,created_at,updated_at) VALUES('col_bulk_a',?,'A',?,?),('col_bulk_b',?,'B',?,?)"
        )
        .bind(A.userId, now, now, A.userId, now, now),
      runtime.db
        .prepare(
          `INSERT INTO creators(key,platform,external_id,name,url,image_url,image_method,image_observed_at,refresh_after,created_at,updated_at)
          VALUES(?,'youtube',?,'Channel','https://www.youtube.com/channel/${CHANNEL}','https://img.example/channel.jpg','youtube-data-api',?,?,?,?),
          (?,'youtube',?,'Video channel','https://www.youtube.com/channel/${VIDEO_CHANNEL}','https://img.example/video-channel.jpg','youtube-public-page',?,?,?,?)`
        )
        .bind(
          `youtube:channel:${CHANNEL}`,
          CHANNEL,
          now,
          now,
          now,
          now,
          `youtube:channel:${VIDEO_CHANNEL}`,
          VIDEO_CHANNEL,
          now,
          now,
          now,
          now
        ),
      runtime.db
        .prepare(
          `INSERT INTO youtube_videos(video_id,channel_id,method,updated_at) VALUES('bulkvideo02',?,'fixture',?),('bulkvideo04','','fixture',?)`
        )
        .bind(VIDEO_CHANNEL, now, now),
    ]);

    // An article with notes, tags, two collections, progress, competing contributions,
    // a shared and an owner correction, a field stored in R2 and a large field.
    await saveAs(A, 'article', 'https://example.com/bulk-article', {
      context: { text: 'Why I saved this' },
      tags: ['zeta', 'alpha'],
      collectionIds: ['col_bulk_b', 'col_bulk_a'],
    });
    await contribution('article', 'title', 'Low priority title', { priority: 1 });
    await contribution('article', 'title', 'High priority title', { priority: 5 });
    await contribution('article', 'title', 'Owner correction', {
      owner: A.userId,
      category: 'correction',
    });
    await contribution('article', 'title', 'Other owner correction', {
      owner: B.userId,
      category: 'correction',
    });
    await contribution('article', 'description', 'Stored in R2', { artifact: true });
    await contribution('article', 'article', { text: 'Body '.repeat(200) });
    await contribution('article', 'creator', { name: 'Writer' });
    await runtime.db.batch([
      runtime.db
        .prepare(
          "INSERT INTO progress(item_id,position,unit,completed_at,contributor,updated_at) VALUES(?,0.4,'fraction',NULL,'fixture',?)"
        )
        .bind(ids.article, now),
      runtime.db
        .prepare(
          "INSERT INTO enrichment_components(content_id,owner_id,component,status,reason_code,updated_at) VALUES(?,?,'summary','available',NULL,?),(?,?,'article','failed','blocked',?),(?,?,'summary','pending',NULL,?)"
        )
        .bind(
          contentOf.article,
          A.userId,
          now,
          contentOf.article,
          A.userId,
          now,
          contentOf.article,
          B.userId,
          now
        ),
      runtime.db
        .prepare(
          "INSERT INTO context_entries(id,item_id,text,origin,contributor,created_at,updated_at) VALUES('ctx_bulk_late',?,'A later note','experience','fixture','2030-01-01T00:00:00.000Z','2030-01-01T00:00:00.000Z')"
        )
        .bind(ids.article),
    ]);
    // A second save of the same link: two occurrences on one item.
    await save(env, A, saveSchema.parse({ url: 'https://example.com/bulk-article' }));

    // A YouTube video whose source names its channel: the shared creator record wins.
    await saveAs(A, 'channel', 'https://www.youtube.com/watch?v=bulkvideo01');
    await contribution('channel', 'source', { id: CHANNEL, kind: 'channel', name: 'Channel' });
    await contribution('channel', 'creatorImageUrl', 'https://img.example/stored.jpg');
    // A video with no source: its channel comes from the recorded video.
    await saveAs(A, 'video', 'https://www.youtube.com/watch?v=bulkvideo02');
    await contribution('video', 'title', 'A video');
    // A video whose owner corrected the creator image: the correction wins.
    await saveAs(A, 'corrected', 'https://www.youtube.com/watch?v=bulkvideo03');
    await contribution('corrected', 'source', { id: CHANNEL, kind: 'channel' });
    await contribution('corrected', 'creatorImageUrl', 'https://img.example/mine.jpg', {
      owner: A.userId,
      category: 'correction',
    });
    // A video recorded without a channel id, and one with no record at all.
    await saveAs(A, 'blank', 'https://www.youtube.com/watch?v=bulkvideo04');
    await contribution('blank', 'creatorImageUrl', 'https://img.example/blank.jpg');
    await saveAs(A, 'unknown', 'https://www.youtube.com/watch?v=bulkvideo05');
    // An X thread with its large thread field.
    await saveAs(A, 'thread', 'https://x.com/someone/status/1234567890');
    await contribution('thread', 'thread', {
      selectedId: '1',
      posts: [
        { id: '1', text: 'First', author_id: 'u' },
        { id: '2', text: 'Second', author_id: 'u' },
      ],
    });
    await contribution('thread', 'title', 'A thread');
    // A merged pair: the old item is deleted and aliased to the canonical one.
    await saveAs(A, 'merged', 'https://example.com/bulk-merged');
    await saveAs(A, 'alias', 'https://example.com/bulk-merged-old');
    await runtime.db.batch([
      runtime.db.prepare("UPDATE personal_items SET status='deleted' WHERE id=?").bind(ids.alias),
      runtime.db
        .prepare(
          'INSERT INTO item_aliases(alias_item_id,owner_id,canonical_item_id,created_at) VALUES(?,?,?,?)'
        )
        .bind(ids.alias, A.userId, ids.merged, now),
    ]);
    // Another owner saves the same article and a link of their own.
    await saveAs(B, 'otherArticle', 'https://example.com/bulk-article', {
      context: { text: 'Owner B note' },
      tags: ['private-b'],
    });
    await saveAs(B, 'otherOnly', 'https://example.com/bulk-owner-b-only');
  }, 60_000);
  afterAll(async () => runtime?.close());

  const ownerAIds = () =>
    ['article', 'channel', 'video', 'corrected', 'blank', 'unknown', 'thread', 'merged'].map(
      (key) => ids[key]
    );

  it('loads every item exactly as the one-at-a-time reader did', async () => {
    const itemIds = [...ownerAIds(), ids.alias];
    const bulk = await getItems(env, A.userId, itemIds);
    const oneByOne = await Promise.all(
      itemIds.map((itemId) => itemOneByOne(env, A.userId, itemId))
    );
    expect(JSON.stringify(bulk)).toBe(JSON.stringify(oneByOne));
    // The fixture exercised what it claims to.
    const byKey = Object.fromEntries(bulk.map((item, index) => [itemIds[index], item]));
    const article = byKey[ids.article];
    expect(article.content.title).toBe('Owner correction');
    expect(article.content.description).toBe('Stored in R2');
    expect(article.content).not.toHaveProperty('article');
    expect(article.enrichment.fields.article).toBeDefined();
    expect(article.tags).toEqual(['alpha', 'zeta']);
    expect(article.collectionIds).toEqual(['col_bulk_a', 'col_bulk_b']);
    expect(article.context.map((entry) => entry.text)).toEqual([
      'Why I saved this',
      'A later note',
    ]);
    expect(article.occurrences).toHaveLength(2);
    expect(article.progress.position).toBe(0.4);
    expect(article.enrichment.components.map((component) => component.component)).toEqual([
      'article',
      'summary',
    ]);
    expect(byKey[ids.channel].content.creatorImageUrl).toBe('https://img.example/channel.jpg');
    expect(byKey[ids.video].content.creatorImageUrl).toBe('https://img.example/video-channel.jpg');
    expect(byKey[ids.corrected].content.creatorImageUrl).toBe('https://img.example/mine.jpg');
    expect(byKey[ids.blank].content.creatorImageUrl).toBe('https://img.example/blank.jpg');
    expect(byKey[ids.unknown].content).not.toHaveProperty('creatorImageUrl');
    expect(byKey[ids.thread].content).not.toHaveProperty('thread');
    // The alias resolves to the canonical item, as a single read does.
    expect(bulk.at(-1)!.id).toBe(ids.merged);
  });

  it('keeps the single-item read identical, with and without included large fields', async () => {
    for (const itemId of [...ownerAIds(), ids.alias])
      for (const include of [[], ['article', 'thread']]) {
        expect(JSON.stringify(await getItem(env, A.userId, itemId, include))).toBe(
          JSON.stringify(await itemOneByOne(env, A.userId, itemId, include))
        );
      }
    const thread = await getItem(env, A.userId, ids.thread, ['thread']);
    expect(thread.content.thread).toBeDefined();
  });

  it('pages a list with the same items, order and cursors', async () => {
    const all: { id: string }[] = [];
    let cursor: string | null = null;
    do {
      const page = await list(
        `/items?limit=3${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`
      );
      all.push(...page.items);
      cursor = page.nextCursor;
    } while (cursor);
    const expected = await Promise.all(all.map((item) => itemOneByOne(env, A.userId, item.id)));
    expect(JSON.stringify(all)).toBe(JSON.stringify(expected));
    // Saved order, newest first; the article was saved again last.
    expect(all.map((item) => item.id)).toEqual([ids.article, ...ownerAIds().slice(1).reverse()]);
    const creator = await list(`/items?creator=Writer`);
    expect(creator.items.map((item) => item.id)).toEqual([ids.article]);
  });

  it('never shows another owner’s items or private data', async () => {
    // Owner B's ids are not loaded for owner A, and a single read of one is a 404.
    expect((await loadItems(env, A.userId, [ids.otherArticle, ids.otherOnly])).size).toBe(0);
    await expect(getItems(env, A.userId, [ids.otherOnly])).rejects.toMatchObject({
      status: 404,
    });
    const a = (await getItems(env, A.userId, [ids.article]))[0];
    const b = (await getItems(env, B.userId, [ids.otherArticle]))[0];
    expect(a.content.id).toBe(b.content.id);
    expect(JSON.stringify(a)).not.toContain('private-b');
    expect(JSON.stringify(a)).not.toContain('Owner B note');
    expect(JSON.stringify(a)).not.toContain('Other owner correction');
    expect(JSON.stringify(b)).not.toContain('Why I saved this');
    expect(b.content.title).toBe('Other owner correction');
    expect(b.tags).toEqual(['private-b']);
    expect(b.enrichment.components).toEqual([
      { component: 'summary', status: 'pending', reasonCode: null },
    ]);
    expect(JSON.stringify(b)).toBe(
      JSON.stringify(await itemOneByOne(env, B.userId, ids.otherArticle))
    );
    // Lists over HTTP stay per owner.
    const listedA = await list('/items?limit=100');
    const listedB = await list('/items?limit=100', otherToken);
    expect(listedA.items.map((item) => item.id)).not.toContain(ids.otherArticle);
    expect(listedA.items.map((item) => item.id)).not.toContain(ids.otherOnly);
    expect(listedB.items.map((item) => item.id).sort()).toEqual(
      [ids.otherArticle, ids.otherOnly].sort()
    );
  });
});
