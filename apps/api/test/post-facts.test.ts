import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { homeCard } from '../src/home';
import { postFacts } from '../src/post-facts';

const url = 'https://x.com/i/status/1';
const post = (fields: Record<string, unknown>, extra: Record<string, unknown> = {}) => ({
  selectedId: '1',
  posts: [{ id: '1', author_id: 'a', ...fields }],
  users: [{ id: 'a', username: 'ndrezn' }],
  ...extra,
});

describe('postFacts', () => {
  it('reads the handle and article from the conversation and drops the article link', () => {
    expect(
      postFacts({
        url,
        title: 'agents need delight',
        creator: { name: 'nathan', url: 'https://x.com/old' },
        thread: post({
          text: 'agents need delight ⬇️ https://t.co/a',
          article: { title: 'Patterns' },
          entities: {
            urls: [{ url: 'https://t.co/a', expanded_url: 'https://x.com/i/article/21' }],
          },
        }),
      })
    ).toEqual({ handle: 'ndrezn', text: 'agents need delight ⬇️', article: 'Patterns' });
  });

  it('makes a post that is only its article link a headline', () => {
    expect(
      postFacts({
        url,
        title: 'https://t.co/a',
        thread: post({ text: 'https://t.co/a', article: { title: 'Coordinating agents' } }),
      })
    ).toEqual({ handle: 'ndrezn', headline: 'Coordinating agents' });
  });

  it('knows its article’s link when X unwinds it to the front page', () => {
    expect(
      postFacts({
        url,
        thread: post({
          text: 'https://t.co/a',
          article: { title: 'What is a harness?' },
          entities: {
            urls: [
              {
                url: 'https://t.co/a',
                display_url: 'x.com/i/article/2113…',
                expanded_url: 'https://x.com/i/article/2113',
                unwound_url: 'https://x.com/',
              },
            ],
          },
        }),
      })
    ).toEqual({ handle: 'ndrezn', headline: 'What is a harness?' });
  });

  it('falls back to what the save says when a contributed thread is malformed', () => {
    const save = { url: 'https://x.com/ndrezn/status/1', title: 'Hello' };
    const saved = { handle: 'ndrezn', text: 'Hello' };
    expect(postFacts({ ...save, thread: { posts: [], users: {}, media: {} } })).toEqual(saved);
    expect(postFacts({ ...save, thread: { posts: [null, 3], users: [null] } })).toEqual(saved);
    expect(
      postFacts({
        ...save,
        thumbnail: 'https://pbs.twimg.com/media/a.jpg',
        thread: post(
          {
            text: 'Hello https://t.co/a',
            entities: { urls: {} },
            note_tweet: { entities: { urls: [null, { url: 4 }, { url: 'https://t.co/a' }] } },
            attachments: { media_keys: 7 },
          },
          { users: {}, media: [null, { media_key: 'm' }] }
        ),
      })
    ).toEqual(saved);
  });

  it('says what the picture is, and only when it is the post’s own', () => {
    const video = post(
      {
        text: 'got to chat https://t.co/v and https://t.co/w',
        attachments: { media_keys: ['m'] },
        entities: {
          urls: [
            { url: 'https://t.co/v', media_key: 'm' },
            { url: 'https://t.co/w', display_url: 'zine.app' },
          ],
        },
      },
      {
        media: [{ media_key: 'm', type: 'video', duration_ms: 4115958, width: 2560, height: 1440 }],
      }
    );
    const content = { url, thumbnail: 'https://pbs.twimg.com/media/a.jpg', thread: video };
    expect(postFacts(content)).toEqual({
      handle: 'ndrezn',
      text: 'got to chat and zine.app',
      media: { kind: 'video', durationSeconds: 4116, width: 2560, height: 1440 },
    });
    expect(postFacts({ ...content, thread: post({ text: 'plain' }) }).media).toBeUndefined();
    expect(
      postFacts({ url, title: 'a', thumbnail: 'https://pbs.twimg.com/profile_images/1/a.jpg' })
        .media
    ).toBeUndefined();
  });

  it('reads older saves without a conversation', () => {
    expect(
      postFacts({
        url,
        creator: 'Ray Dalio (@RayDalio)',
        title: 'What I Think',
        description: 'Many people have asked',
        thumbnail: 'https://pbs.twimg.com/media/a.jpg',
      })
    ).toEqual({ handle: 'RayDalio', text: 'Many people have asked', headline: 'What I Think' });
    expect(
      postFacts({
        url,
        title: 'Thank you',
        structuredData: {
          feedEntry: { url: 'https://x.com/hubermanlab/status/1', text: 'Thank you all' },
        },
      })
    ).toEqual({ handle: 'hubermanlab', text: 'Thank you all' });
    expect(postFacts({ url, title: 'https://t.co/a' })).toEqual({});
  });

  it('is on Home cards of posts only', () => {
    const card = (type: string) =>
      homeCard({
        id: 'itm_1',
        status: 'saved',
        archived: false,
        savedAt: null,
        progress: {},
        enrichment: { fields: {} },
        content: { url, type, title: 'Hello' },
      } as unknown as Parameters<typeof homeCard>[0]).content;
    expect(card('post')).toHaveProperty('post', { text: 'Hello' });
    expect(card('article')).not.toHaveProperty('post');
  });
});

describe('GET /v1/items?include=post', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  beforeAll(async () => {
    runtime = await runtimeHarness();
  });
  afterAll(async () => runtime?.close());

  it('adds the facts to posts without returning the conversation', async () => {
    const token = await runtime.token('post-facts-owner');
    const request = async (path: string, method = 'GET', body?: unknown) => {
      const response = await runtime.mf.dispatchFetch(`http://localhost/v1${path}`, {
        method,
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: body ? JSON.stringify(body) : undefined,
      });
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      return { status: response.status, body: (await response.json()) as any };
    };
    const saved = await request('/saves', 'POST', { url });
    const written = await request(`/items/${saved.body.item.id}/enrichment`, 'POST', {
      field: 'thread',
      value: post({ text: 'Hello there' }),
      category: 'source',
      provenance: { method: 'test', inputContributionIds: [] },
    });
    expect(written.status, JSON.stringify(written.body)).toBeLessThan(300);
    const plain = await request('/items');
    expect(plain.body.items[0].content).not.toHaveProperty('post');
    const withFacts = await request('/items?include=post');
    expect(withFacts.body.items[0].content.post).toEqual({ handle: 'ndrezn', text: 'Hello there' });
    expect(withFacts.body.items[0].content).not.toHaveProperty('thread');
    expect((await request('/items?include=thread')).status).toBe(422);
  });
});
