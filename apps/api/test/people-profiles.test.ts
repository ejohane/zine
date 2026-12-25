import { describe, expect, it } from 'vitest';
import {
  claudeProfileFinder,
  comparableUrl,
  keepFinds,
  plausiblePhoto,
  verifiedSocials,
  worksOf,
  type ProfileContext,
} from '../src/people-profiles';
import type { Env } from '../src/types';

const context: ProfileContext = {
  name: 'Anna Lee',
  sources: [{ name: 'Two Hosts Pod', platform: 'spotify', url: null, role: 'host' }],
};

function fakeClaude(...bodies: unknown[]) {
  const requests: Record<string, any>[] = []; // eslint-disable-line @typescript-eslint/no-explicit-any
  const fetchImpl = (async (_url: string, init: RequestInit) => {
    requests.push(JSON.parse(String(init.body)));
    return new Response(JSON.stringify(bodies[requests.length - 1]), {
      status: 200,
      headers: { 'content-type': 'application/json', 'request-id': 'req_test' },
    });
  }) as unknown as typeof fetch;
  const loaded: string[] = [];
  const loads = async (url: string) => {
    loaded.push(url);
    return !url.includes('broken');
  };
  return {
    requests,
    loaded,
    find: claudeProfileFinder({ ANTHROPIC_API_KEY: 'test' } as Env, fetchImpl, loads),
  };
}
const message = (content: unknown[], stop: string, searches = 0) => ({
  id: 'msg_test',
  type: 'message',
  role: 'assistant',
  model: 'claude-sonnet-5-5',
  content,
  stop_reason: stop,
  stop_sequence: null,
  usage: {
    input_tokens: 10,
    output_tokens: 10,
    server_tool_use: { web_search_requests: searches, web_fetch_requests: 0 },
  },
});
const search = {
  type: 'web_search_tool_result',
  tool_use_id: 'srvtoolu_1',
  content: [
    {
      type: 'web_search_result',
      url: 'https://www.twohosts.example/about/',
      title: 'About',
      encrypted_content: 'x',
      page_age: null,
    },
  ],
};
const record = (socials: unknown[], photo_url = '', photo_page_url = '') => ({
  type: 'tool_use',
  id: 'toolu_1',
  name: 'record_socials',
  input: { socials, photo_url, photo_page_url },
});

describe("finding people's socials", () => {
  it('compares URLs by host and path', () => {
    expect(comparableUrl('https://www.x.com/AnnaLee/?s=1')).toBe('x.com/annalee');
    expect(comparableUrl('https://twitter.com/annalee')).toBe('x.com/annalee');
    expect(comparableUrl('not a url')).toBeNull();
  });

  it('keeps only profiles a retrieved page backs, one per platform', () => {
    const retrieved = new Set(['twohosts.example/about', 'instagram.com/annalee.real']);
    expect(
      verifiedSocials(
        [
          {
            platform: 'x',
            url: 'https://x.com/annalee',
            evidence_url: 'https://twohosts.example/about',
          },
          {
            platform: 'x',
            url: 'https://x.com/other',
            evidence_url: 'https://twohosts.example/about',
          },
          {
            platform: 'instagram',
            url: 'https://instagram.com/annalee.real',
            evidence_url: 'https://made.up/page',
          },
          {
            platform: 'linkedin',
            url: 'https://linkedin.com/in/annalee',
            evidence_url: 'https://made.up/page',
          },
          {
            platform: 'tiktok',
            url: 'https://x.com/annalee',
            evidence_url: 'https://twohosts.example/about',
          },
        ],
        retrieved
      )
    ).toEqual({
      socials: [
        {
          platform: 'x',
          handle: 'annalee',
          url: 'https://x.com/annalee',
          evidence: 'https://twohosts.example/about',
        },
        {
          platform: 'instagram',
          handle: 'annalee.real',
          url: 'https://www.instagram.com/annalee.real',
          evidence: 'https://made.up/page',
        },
      ],
      dropped: 3,
    });
  });

  it('adds to what an earlier lookup confirmed, and never empties it', () => {
    const social = (platform: 'x' | 'linkedin' | 'blog', handle: string) => ({
      platform,
      handle,
      url: `https://example.com/${handle}`,
      evidence: 'https://example.com/about',
    });
    const photo = { url: 'https://example.com/a.jpg', page: 'https://example.com/about' };
    const before = JSON.stringify({
      socials: [social('x', 'old'), social('linkedin', 'anna')],
      photo,
      dropped: 0,
    });
    const found = { socials: [social('blog', 'anna.dev'), social('x', 'new')], dropped: 2 };
    expect(keepFinds(before, found)).toEqual({
      socials: [social('blog', 'anna.dev'), social('x', 'new'), social('linkedin', 'anna')],
      photo,
      dropped: 2,
    });
    const other = { url: 'https://example.com/b.jpg', page: 'https://example.com/b' };
    expect(keepFinds(before, { ...found, photo: other }).photo).toEqual(other);
    expect(keepFinds(null, found)).toBe(found);
    expect(keepFinds('{}', found)).toBe(found);
  });

  it("names an author's works, and only a publication's", () => {
    const samples = [
      { title: 'Billion Dollar Whale' },
      { title: null },
      { title: 'Billion Dollar Whale' },
      { title: 'Blood and Oil' },
      { title: 'c' },
      { title: 'd' },
    ];
    expect(worksOf({ kind: 'publication', samples })).toEqual([
      'Billion Dollar Whale',
      'Blood and Oil',
      'c',
    ]);
    expect(worksOf({ kind: 'channel', samples })).toBeUndefined();
    expect(worksOf({ kind: 'publication', samples: [{ title: null }] })).toBeUndefined();
  });

  it('keeps a photo only from a retrieved page, on its site or a known avatar host', () => {
    const retrieved = new Set(['twohosts.example/about', 'en.wikipedia.org/wiki/anna_lee']);
    const page = 'https://twohosts.example/about';
    expect(
      plausiblePhoto({ url: 'https://cdn.twohosts.example/anna.jpg', page }, retrieved)
    ).toEqual({
      url: 'https://cdn.twohosts.example/anna.jpg',
      page,
    });
    expect(
      plausiblePhoto(
        {
          url: 'https://upload.wikimedia.org/wikipedia/commons/a/ab/Anna.jpg',
          page: 'https://en.wikipedia.org/wiki/Anna_Lee',
        },
        retrieved
      )
    ).not.toBeNull();
    expect(
      plausiblePhoto({ url: 'https://elsewhere.example/anna.jpg', page }, retrieved)
    ).toBeNull();
    expect(
      plausiblePhoto({ url: 'http://cdn.twohosts.example/anna.jpg', page }, retrieved)
    ).toBeNull();
    expect(
      plausiblePhoto({ url: 'https://cdn.made.up/a.jpg', page: 'https://made.up/' }, retrieved)
    ).toBeNull();
    expect(plausiblePhoto({ url: '', page: '' }, retrieved)).toBeNull();
  });

  it('searches with Sonnet, resumes a paused turn and verifies the answer', async () => {
    const { requests, loaded, find } = fakeClaude(
      message([search], 'pause_turn', 1),
      message(
        [
          record(
            [
              {
                platform: 'x',
                url: 'https://x.com/annalee',
                evidence_url: 'https://twohosts.example/about',
              },
              {
                platform: 'linkedin',
                url: 'https://linkedin.com/in/annalee',
                evidence_url: 'https://invented.example',
              },
            ],
            'https://twohosts.example/anna.jpg',
            'https://twohosts.example/about'
          ),
        ],
        'tool_use',
        1
      )
    );
    const result = await find(context);
    expect(result).toEqual({
      model: 'claude-sonnet-5-5',
      searches: 2,
      profile: {
        socials: [
          {
            platform: 'x',
            handle: 'annalee',
            url: 'https://x.com/annalee',
            evidence: 'https://twohosts.example/about',
          },
        ],
        dropped: 1,
        photo: { url: 'https://twohosts.example/anna.jpg', page: 'https://twohosts.example/about' },
      },
    });
    expect(loaded).toEqual(['https://twohosts.example/anna.jpg']);
    expect(requests).toHaveLength(2);
    const [first, second] = requests;
    expect(first.model).toBe('claude-sonnet-5-5');
    expect(first.fallbacks).toBe('default');
    expect(
      first.tools.map((tool: { type?: string; name: string }) => tool.type ?? tool.name)
    ).toEqual(['web_search_20260318', 'web_fetch_20260318', 'record_socials']);
    expect(first.tools[0].allowed_callers).toEqual(['direct']);
    expect(first.messages[0].content).toContain('Two Hosts Pod');
    // The paused turn goes back as it is, with no extra user message.
    expect(second.messages).toHaveLength(2);
    expect(second.messages[1]).toEqual({ role: 'assistant', content: [search] });
  });

  it('drops a photo that does not load', async () => {
    const { find } = fakeClaude(
      message(
        [
          search,
          record([], 'https://twohosts.example/broken.jpg', 'https://twohosts.example/about'),
        ],
        'tool_use'
      )
    );
    expect((await find(context)).profile.photo).toBeNull();
  });

  it('fails on a refusal or a missing answer', async () => {
    await expect(fakeClaude(message([], 'refusal')).find(context)).rejects.toThrow('refused');
    const { requests, find } = fakeClaude(
      message([{ type: 'text', text: 'Not sure.' }], 'end_turn'),
      message([{ type: 'text', text: 'Still not sure.' }], 'end_turn')
    );
    await expect(find(context)).rejects.toThrow('no answer');
    expect(requests[1].messages.at(-1)).toEqual({
      role: 'user',
      content: 'Record your answer with record_socials now.',
    });
  });
});
