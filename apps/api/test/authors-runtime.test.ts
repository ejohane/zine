import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import type { Env } from '../src/types';

const OWNER = { userId: 'authors-owner', contributor: 'fixture' };
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('a book by two people, saved', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  let bookId: string;
  const line = 'Bradley Hope, Tom Wright';
  const get = async (path: string) =>
    (await (
      await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
        headers: { authorization: `Bearer ${token}` },
      })
    ).json()) as Json;

  beforeAll(async () => {
    runtime = await runtimeHarness({ outbound: async () => new Response('', { status: 503 }) });
    const env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(OWNER.userId);
    const add = async (url: string, creator: string) => {
      const saved = await save(env, OWNER, saveSchema.parse({ url }));
      const at = new Date().toISOString();
      await runtime.db
        .prepare(
          "INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,'creator',?,NULL,'{}','fixture','source',0,?,?)"
        )
        .bind(`enr_${url.at(-1)}`, saved.body.item.contentId, JSON.stringify(creator), at, at)
        .run();
      return saved.body.item.id as string;
    };
    bookId = await add('https://example.com/1', line);
    await add('https://example.com/2', 'Tom Wright');
  }, 60000);
  afterAll(() => runtime.mf.dispose());

  it('names each author on the item, and keeps the line as its creator', async () => {
    const book = await get(`/items/${bookId}`);
    const content = (book.item ?? book).content;
    expect(content.creator).toBe(line);
    expect(content.authors).toEqual(['Bradley Hope', 'Tom Wright']);
    const listed = await get(`/items?creator=${encodeURIComponent(line)}`);
    expect(listed.items.map((item: Json) => item.id)).toEqual([bookId]);
  });

  it('makes each of them a person, waiting for a photo and socials', async () => {
    const { people } = await get(`/people?creator=${encodeURIComponent(line)}`);
    const makes = Object.fromEntries(
      people.map((person: Json) => [person.name, person.makes.map((make: Json) => make.creator)])
    );
    expect(Object.keys(makes).sort()).toEqual(['Bradley Hope', 'Tom Wright']);
    expect(makes['Bradley Hope']).toEqual([line]);
    expect(makes['Tom Wright'].sort()).toEqual([line, 'Tom Wright']);
    const { results } = await runtime.db
      .prepare('SELECT name,looked_up_at FROM people_profiles ORDER BY name')
      .all();
    expect(results).toEqual([
      { name: 'Bradley Hope', looked_up_at: null },
      { name: 'Tom Wright', looked_up_at: null },
    ]);
  });
});
