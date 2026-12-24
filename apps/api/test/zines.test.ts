import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { requiredScope } from '../src/permissions';
import { responseContract } from '../src/openapi';

const ORIGIN = 'https://api.test';
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

describe('zines', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  let otherToken: string;
  const items: string[] = [];
  let otherItem: string;

  async function call(path: string, method = 'GET', body?: unknown, bearer: string | null = token) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      method,
      headers: {
        ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const contract = (method: string, path: string, status: number, body: unknown) =>
    expect(responseContract(method, path, status)!.safeParse(body).success).toBe(true);

  beforeAll(async () => {
    runtime = await runtimeHarness();
    token = await runtime.token('zine-owner');
    otherToken = await runtime.token('zine-reader');
    for (const n of [1, 2, 3, 4]) {
      const saved = await call('/saves', 'POST', { url: `https://example.com/zine-${n}` });
      expect(saved.status).toBe(201);
      items.push(saved.body.item.id);
    }
    const other = await call('/saves', 'POST', { url: 'https://example.com/other' }, otherToken);
    otherItem = other.body.item.id;
  });
  afterAll(async () => runtime?.close());

  it('uses library scopes', () => {
    expect(requiredScope('GET', '/v1/zines')).toBe('library:read');
    expect(requiredScope('POST', '/v1/zines/zin_1/publish')).toBe('library:write');
  });

  it('drafts, publishes a frozen copy anyone with the link can read, and unpublishes', async () => {
    const created = await call('/zines', 'POST', { title: 'Things worth your evening' });
    expect(created.status).toBe(201);
    contract('POST', '/v1/zines', 201, created.body);
    const zineId = created.body.id;
    expect(created.body.published).toBeNull();

    const empty = await call(`/zines/${zineId}/publish`, 'POST', {});
    expect(empty.status).toBe(422);

    const sections = [
      {
        id: 's1',
        title: 'Start here',
        layout: 'lead',
        items: [{ itemId: items[0], note: 'The one that got me hooked.' }, { itemId: items[1] }],
      },
      { id: 's2', title: 'For a long walk', layout: 'rail', items: [{ itemId: items[2] }] },
    ];
    const edited = await call(`/zines/${zineId}`, 'PATCH', {
      intro: 'A handful of things.',
      sections,
    });
    expect(edited.status).toBe(200);
    contract('PATCH', '/v1/zines/{zineId}', 200, edited.body);
    expect(edited.body.itemCount).toBe(3);
    expect(edited.body.coverItemIds).toEqual(items.slice(0, 3));
    expect(Object.keys(edited.body.cards).sort()).toEqual(items.slice(0, 3).sort());
    expect(edited.body.sections[0].items[0].note).toBe('The one that got me hooked.');

    // Only the owner's own items, each once.
    expect(
      (
        await call(`/zines/${zineId}`, 'PATCH', {
          sections: [{ id: 'x', title: 'X', items: [{ itemId: otherItem }] }],
        })
      ).status
    ).toBe(422);
    expect(
      (
        await call(`/zines/${zineId}`, 'PATCH', {
          sections: [
            { id: 'a', title: 'A', items: [{ itemId: items[0] }] },
            { id: 'b', title: 'B', items: [{ itemId: items[0] }] },
          ],
        })
      ).status
    ).toBe(422);
    // Someone else's zine is not found.
    expect((await call(`/zines/${zineId}`, 'GET', undefined, otherToken)).status).toBe(404);

    const published = await call(`/zines/${zineId}/publish`, 'POST', {
      authorName: 'Erik',
      public: true,
    });
    expect(published.status).toBe(200);
    contract('POST', '/v1/zines/{zineId}/publish', 200, published.body);
    const link = published.body.published.slug as string;
    expect(published.body.published.url).toBe(`https://myzine.app/z/${link}`);

    // Readable without signing in, and without the owner's state.
    const shared = await call(`/shared/zines/${link}`, 'GET', undefined, null);
    expect(shared.status).toBe(200);
    contract('GET', '/v1/shared/zines/{slug}', 200, shared.body);
    expect(shared.body.author.name).toBe('Erik');
    expect(shared.body.sections.map((s: Json) => s.layout)).toEqual(['lead', 'rail']);
    const first = shared.body.sections[0].cards[0];
    expect(first.note).toBe('The one that got me hooked.');
    expect(first.savedAt).toBeNull();
    expect(JSON.stringify(shared.body)).not.toContain('zine-owner');

    // Editing the draft leaves the published copy as it was until it is published again.
    await call(`/zines/${zineId}`, 'PATCH', { title: 'Renamed' });
    expect((await call(`/shared/zines/${link}`, 'GET', undefined, null)).body.title).toBe(
      'Things worth your evening'
    );
    const again = await call(`/zines/${zineId}/publish`, 'POST', {});
    expect(again.body.published.slug).toBe(link);
    expect((await call(`/shared/zines/${link}`, 'GET', undefined, null)).body.title).toBe(
      'Renamed'
    );

    // A deleted item drops out of the copy.
    expect((await call(`/items/${items[2]}`, 'DELETE')).status).toBe(204);
    const afterDelete = await call(`/shared/zines/${link}`, 'GET', undefined, null);
    expect(afterDelete.body.sections.map((s: Json) => s.id)).toEqual(['s1']);

    const list = await call('/zines');
    contract('GET', '/v1/zines', 200, list.body);
    expect(list.body.zines.map((z: Json) => z.id)).toEqual([zineId]);
    expect((await call('/zines', 'GET', undefined, otherToken)).body.zines).toEqual([]);

    const unpublished = await call(`/zines/${zineId}/unpublish`, 'POST');
    expect(unpublished.body.published).toBeNull();
    expect((await call(`/shared/zines/${link}`, 'GET', undefined, null)).status).toBe(404);

    expect((await call(`/zines/${zineId}`, 'DELETE')).status).toBe(204);
    expect((await call(`/zines/${zineId}`)).status).toBe(404);
  });

  it('keeps a grid section through a save and a publish', async () => {
    const created = await call('/zines', 'POST', {
      title: 'Quick ones',
      sections: [
        {
          id: 'g',
          title: 'A grid',
          layout: 'grid',
          items: [{ itemId: items[0] }, { itemId: items[1] }],
        },
      ],
    });
    expect(created.status).toBe(201);
    expect(created.body.sections[0].layout).toBe('grid');
    const published = await call(`/zines/${created.body.id}/publish`, 'POST', {
      authorName: 'Erik',
      public: true,
    });
    contract('POST', '/v1/zines/{zineId}/publish', 200, published.body);
    const shared = await call(
      `/shared/zines/${published.body.published.slug}`,
      'GET',
      undefined,
      null
    );
    contract('GET', '/v1/shared/zines/{slug}', 200, shared.body);
    expect(shared.body.sections[0].layout).toBe('grid');
    expect((await call(`/zines/${created.body.id}`, 'DELETE')).status).toBe(204);
  });

  it("spends a personal link on its first reader and puts the two in each other's circle", async () => {
    const third = await runtime.token('zine-forwarded');
    const created = await call('/zines', 'POST', {
      title: 'For you',
      sections: [{ id: 'a', title: 'A', items: [{ itemId: items[3] }] }],
    });
    const zineId = created.body.id;
    expect((await call(`/zines/${zineId}/invites`, 'POST')).status).toBe(409);
    const published = await call(`/zines/${zineId}/publish`, 'POST', { authorName: 'Erik' });
    expect(published.body.published.slug).toBeNull();
    const invite = await call(`/zines/${zineId}/invites`, 'POST');
    expect(invite.status).toBe(201);
    contract('POST', '/v1/zines/{zineId}/invites', 201, invite.body);
    const code = invite.body.code as string;
    expect(invite.body.url).toBe(`https://myzine.app/z/${code}`);

    // Without signing in, only who it is from.
    const preview = await call(`/shared/zines/${code}`, 'GET', undefined, null);
    expect(preview.body).toEqual({
      kind: 'invite',
      title: 'For you',
      author: { name: 'Erik' },
      spent: false,
    });
    // The owner opening their own link does not spend it.
    expect((await call(`/zine-links/${code}/open`, 'POST', {})).status).toBe(200);
    const opened = await call(`/zine-links/${code}/open`, 'POST', { name: 'Sam' }, otherToken);
    expect(opened.status).toBe(200);
    contract('POST', '/v1/zine-links/{code}/open', 200, opened.body);
    expect(opened.body.sections[0].cards[0].id).toBe(items[3]);
    // Its reader can open it again; anyone else learns only who to ask.
    expect((await call(`/zine-links/${code}/open`, 'POST', {}, otherToken)).status).toBe(200);
    const spent = await call(`/zine-links/${code}/open`, 'POST', {}, third);
    expect(spent.status).toBe(410);
    expect(spent.body.error.code).toBe('invite_spent');
    expect(spent.body.error.details).toEqual({ title: 'For you', authorName: 'Erik' });
    expect((await call(`/shared/zines/${code}`, 'GET', undefined, null)).body.spent).toBe(true);

    const mine = await call('/circle');
    contract('GET', '/v1/circle', 200, mine.body);
    expect(mine.body.members.map((m: Json) => [m.name, m.zineId])).toEqual([['Sam', zineId]]);
    const theirs = await call('/circle', 'GET', undefined, otherToken);
    expect(theirs.body.members.map((m: Json) => m.name)).toEqual(['Erik']);
    expect((await call('/circle', 'GET', undefined, third)).body.members).toEqual([]);

    // A public link connects nobody.
    const pub = await call(`/zines/${zineId}/public-link`, 'POST');
    const slug = pub.body.published.slug as string;
    expect((await call(`/zine-links/${slug}/open`, 'POST', {}, third)).body.kind).toBe('public');
    expect((await call('/circle', 'GET', undefined, third)).body.members).toEqual([]);
    expect((await call(`/zines/${zineId}/public-link`, 'DELETE')).body.published.slug).toBeNull();
    expect((await call(`/shared/zines/${slug}`, 'GET', undefined, null)).status).toBe(404);

    // Unpublishing ends personal links too.
    await call(`/zines/${zineId}/unpublish`, 'POST');
    expect((await call(`/shared/zines/${code}`, 'GET', undefined, null)).status).toBe(404);
  });

  it('lists zines sent to a reader and follows their sources only once opened', async () => {
    const reader = await runtime.token('zine-receiver');
    const stranger = await runtime.token('zine-stranger');
    const created = await call('/zines', 'POST', {
      title: 'Start with these',
      intro: 'Three to begin.',
      sections: [{ id: 'a', title: 'A', items: [{ itemId: items[0] }, { itemId: items[1] }] }],
    });
    const zineId = created.body.id;
    await call(`/zines/${zineId}/publish`, 'POST', { authorName: 'Erik' });
    const code = (await call(`/zines/${zineId}/invites`, 'POST')).body.code as string;

    expect((await call('/zines-received', 'GET', undefined, reader)).body.zines).toEqual([]);
    // Following before opening is refused; the owner's own open is never a receipt.
    const early = await call(`/zine-links/${code}/follow`, 'POST', undefined, reader);
    expect(early.status).toBe(403);
    await call(`/zine-links/${code}/open`, 'POST', {});
    expect((await call('/zines-received')).body.zines).toEqual([]);

    expect((await call(`/zine-links/${code}/open`, 'POST', {}, reader)).status).toBe(200);
    const received = await call('/zines-received', 'GET', undefined, reader);
    contract('GET', '/v1/zines-received', 200, received.body);
    expect(received.body.zines).toMatchObject([
      {
        code,
        title: 'Start with these',
        intro: 'Three to begin.',
        author: { name: 'Erik' },
        items: 2,
      },
    ]);
    const [sent] = received.body.zines;
    expect(sent.coverItemIds).toHaveLength(2);
    expect(sent.coverItemIds[0]).toBe(sent.coverItemId);
    // example.com pages name no creator here, so there is nothing to follow, but it answers.
    const followed = await call(`/zine-links/${code}/follow`, 'POST', undefined, reader);
    expect(followed.status).toBe(200);
    contract('POST', '/v1/zine-links/{code}/follow', 200, followed.body);
    expect(followed.body).toMatchObject({ followed: 0, failed: 0 });
    expect((await call(`/zine-links/${code}/follow`, 'POST', undefined, stranger)).status).toBe(
      403
    );

    const followingList = await call('/following', 'GET', undefined, reader);
    contract('GET', '/v1/following', 200, followingList.body);
    expect(followingList.body.sources).toEqual([]);
    // Unpublished zines leave the list.
    await call(`/zines/${zineId}/unpublish`, 'POST');
    expect((await call('/zines-received', 'GET', undefined, reader)).body.zines).toEqual([]);
  });

  it('rejects malformed links', async () => {
    expect((await call('/shared/zines/NOT_A_LINK', 'GET', undefined, null)).status).toBe(404);
    expect((await call('/shared/zines/abcdefghjk', 'GET', undefined, null)).status).toBe(404);
  });
});
