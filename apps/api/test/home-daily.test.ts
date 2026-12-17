import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import type { homeCandidates } from '../src/home';
import {
  buildDailyEdition,
  claudeEditor,
  draftFromAnswer,
  runDailyEditions,
  type Editor,
} from '../src/home-daily';
import type { Env } from '../src/types';

describe('server daily Home editions', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = { DB: runtime.db } as unknown as Env;
  });
  afterAll(async () => runtime?.close());

  async function save(token: string, prefix: string, count: number, daysAgo = 1) {
    const ids: string[] = [];
    for (let index = 0; index < count; index++) {
      const response = await runtime.mf.dispatchFetch('http://localhost/v1/saves', {
        method: 'POST',
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: JSON.stringify({ url: `https://example.com/${prefix}-${index}` }),
      });
      expect(response.status).toBe(201);
      const id = ((await response.json()) as { item: { id: string } }).item.id;
      await runtime.db
        .prepare('UPDATE personal_items SET saved_at=? WHERE id=?')
        .bind(new Date(Date.now() - (daysAgo * 86_400_000 + index * 60_000)).toISOString(), id)
        .run();
      ids.push(id);
    }
    return ids;
  }

  /** Puts every candidate into two collections, with a foreign id and a repeat to drop. */
  const halves: Editor = async (candidates) => {
    const ids = candidates.items.map((item) => item.id);
    const middle = Math.ceil(ids.length / 2);
    return {
      model: 'test-model',
      answer: {
        publish: true,
        leadBeforeRecent: false,
        collections: [
          { title: 'First half of what you saved', itemIds: [...ids.slice(0, middle), 'itm_ffff'] },
          { title: 'Second half of what you saved', itemIds: [...ids.slice(middle), ids[0]!] },
        ],
      },
    };
  };

  it('keeps only candidate ids, each once, and drops collections that fall under two', async () => {
    const candidates = {
      items: [{ id: 'itm_a1' }, { id: 'itm_b2' }, { id: 'itm_c3' }, { id: 'itm_d4' }],
    } as Awaited<ReturnType<typeof homeCandidates>>;
    const draft = draftFromAnswer(
      {
        publish: true,
        collections: [
          { title: 'Two real ones', itemIds: ['itm_a1', 'itm_b2', 'itm_zz'] },
          { title: 'Only a repeat left', itemIds: ['itm_a1', 'itm_c3'] },
          { title: 'Emoji 🎉 title', itemIds: ['itm_c3', 'itm_d4'] },
        ],
      },
      candidates
    );
    expect(draft).toEqual({
      leadBeforeRecent: false,
      collections: [{ title: 'Two real ones', itemIds: ['itm_a1', 'itm_b2'] }],
    });
    expect(
      draftFromAnswer(
        {
          publish: true,
          collections: [{ title: 'Two real ones', itemIds: ['itm_a1', 'itm_b2', 'itm_zz'] }],
        },
        candidates
      )
    ).toEqual({
      leadBeforeRecent: false,
      collections: [{ title: 'Two real ones', itemIds: ['itm_a1', 'itm_b2'] }],
    });
    expect(draftFromAnswer({ publish: false, collections: [] }, candidates)).toBeNull();
    // A grid layout is kept; spotlight, the default, is left out of the stored draft.
    expect(
      draftFromAnswer(
        {
          publish: true,
          collections: [
            { title: 'A spotlight', itemIds: ['itm_a1', 'itm_b2'], layout: 'spotlight' },
            { title: 'A grid', itemIds: ['itm_c3', 'itm_d4'], layout: 'grid' },
          ],
        },
        candidates
      )?.collections
    ).toEqual([
      { title: 'A spotlight', itemIds: ['itm_a1', 'itm_b2'] },
      { title: 'A grid', itemIds: ['itm_c3', 'itm_d4'], layout: 'grid' },
    ]);
  });

  it('publishes a first edition for a reader with 8 saves, at any hour, and skips excluded owners', async () => {
    const friend = await runtime.token('daily-friend');
    const owner = await runtime.token('daily-owner');
    const small = await runtime.token('daily-small');
    await save(friend, 'daily-friend', 10);
    await save(owner, 'daily-owner', 10);
    await save(small, 'daily-small', 5);
    const night = new Date();
    night.setUTCHours(2, 0, 0, 0);
    const run = await runDailyEditions(
      { ...env, HOME_DAILY_EXCLUDE: 'daily-owner' } as Env,
      halves,
      night
    );
    expect(run.built).toBe(1);
    const edition = await runtime.db
      .prepare('SELECT owner_id,sections_json FROM home_editions WHERE owner_id IN (?,?,?)')
      .bind('daily-friend', 'daily-owner', 'daily-small')
      .all<{ owner_id: string; sections_json: string }>();
    expect(edition.results.map((row) => row.owner_id)).toEqual(['daily-friend']);
    const draft = JSON.parse(edition.results[0]!.sections_json);
    expect(draft.collections).toHaveLength(2);
    expect(draft.collections.flatMap((c: { itemIds: string[] }) => c.itemIds)).toHaveLength(10);
    const runRow = await runtime.db
      .prepare('SELECT status,model FROM home_daily_runs WHERE owner_id=?')
      .bind('daily-friend')
      .first();
    expect(runRow).toEqual({ status: 'published', model: 'test-model' });
    const activity = await runtime.db
      .prepare("SELECT source FROM activity WHERE owner_id=? AND type='edition_published'")
      .bind('daily-friend')
      .first();
    expect(activity).toEqual({ source: 'server' });
  });

  it('leaves an unchanged edition alone and records a failed editor without throwing', async () => {
    const reader = await runtime.token('daily-unchanged');
    await save(reader, 'daily-unchanged', 9, 2);
    expect(await buildDailyEdition(env, 'daily-unchanged', halves)).toBe('published');
    const later = new Date(Date.now() + 86_400_000);
    expect(await buildDailyEdition(env, 'daily-unchanged', halves, later)).toBe('unchanged');
    await save(reader, 'daily-unchanged-new', 1, 0);
    const failing: Editor = async () => {
      throw new Error('overloaded');
    };
    expect(await buildDailyEdition(env, 'daily-unchanged', failing, later)).toBe('failed');
    expect(
      await runtime.db
        .prepare('SELECT status,error,attempts FROM home_daily_runs WHERE owner_id=?')
        .bind('daily-unchanged')
        .first()
    ).toEqual({ status: 'failed', error: 'overloaded', attempts: 1 });
  });

  it('does nothing when turned off or without a Claude key', async () => {
    expect(await runDailyEditions({ ...env, HOME_DAILY_MODE: 'off' } as Env, halves)).toEqual({
      built: 0,
    });
    expect(await runDailyEditions(env)).toEqual({ built: 0 });
  });

  it('asks Claude for a JSON draft with the guidance and only the candidates', async () => {
    const requests: Record<string, any>[] = []; // eslint-disable-line @typescript-eslint/no-explicit-any
    const fetchImpl = (async (_url: string, init: RequestInit) => {
      requests.push(JSON.parse(String(init.body)));
      return new Response(
        JSON.stringify({
          id: 'msg_test',
          type: 'message',
          role: 'assistant',
          model: 'claude-sonnet-5-5',
          content: [
            {
              type: 'text',
              text: '{"publish":false,"reason":"too few","leadBeforeRecent":false,"collections":[]}',
            },
          ],
          stop_reason: 'end_turn',
          stop_sequence: null,
          usage: { input_tokens: 10, output_tokens: 10 },
        }),
        { status: 200, headers: { 'content-type': 'application/json', 'request-id': 'req_test' } }
      );
    }) as unknown as typeof fetch;
    const edit = claudeEditor({ ANTHROPIC_API_KEY: 'test' } as Env, fetchImpl);
    const result = await edit({ items: [{ id: 'itm_a1', title: 'A' }] } as never);
    expect(result.answer.publish).toBe(false);
    expect(requests[0]!.model).toBe('claude-sonnet-5-5');
    expect(requests[0]!.system).toContain('# Daily Home edition');
    expect(requests[0]!.output_config.format.type).toBe('json_schema');
    expect(requests[0]!.messages[0].content).toContain('itm_a1');
  });
});
