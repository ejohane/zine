import { describe, expect, it } from 'vitest';
import { claudeResolver, sourceFacts, sourceKey } from '../src/people-sources';
import type { Env } from '../src/types';

const facts = sourceFacts({
  name: 'Dithering',
  platform: 'spotify',
  kind: 'show',
  url: null,
  image: null,
  total: 3,
  latestAt: null,
  following: false,
  samples: [
    {
      title: 'Watermarks',
      description: 'Ben and John are not happy. https://x.com/dithering https://example.com/a',
    },
  ],
});

function fakeClaude(body: unknown) {
  const requests: Record<string, any>[] = []; // eslint-disable-line @typescript-eslint/no-explicit-any
  const fetchImpl = (async (_url: string, init: RequestInit) => {
    requests.push(JSON.parse(String(init.body)));
    return new Response(JSON.stringify(body), {
      status: 200,
      headers: { 'content-type': 'application/json', 'request-id': 'req_test' },
    });
  }) as unknown as typeof fetch;
  return { requests, resolve: claudeResolver({ ANTHROPIC_API_KEY: 'test' } as Env, fetchImpl) };
}
const message = (text: string, stop = 'end_turn') => ({
  id: 'msg_test',
  type: 'message',
  role: 'assistant',
  model: 'claude-sonnet-5-5',
  content: [{ type: 'text', text }],
  stop_reason: stop,
  stop_sequence: null,
  usage: { input_tokens: 10, output_tokens: 10 },
});

describe('resolving sources', () => {
  it('keys sources by platform and name, and keeps only public facts', () => {
    expect(sourceKey('spotify', 'Dithering')).toBe('spotify:dithering');
    expect(sourceKey(null, 'Dr. Imani Hart')).toBe('web:imanihart');
    expect(facts).toEqual({
      name: 'Dithering',
      platform: 'spotify',
      kind: 'show',
      url: null,
      items: [
        {
          title: 'Watermarks',
          description: 'Ben and John are not happy. https://x.com/dithering https://example.com/a',
        },
      ],
      profiles: ['https://x.com/dithering'],
    });
  });

  it('asks Claude for a structured answer and validates it', async () => {
    const answer = {
      kind: 'show',
      people: [
        { name: 'Ben Thompson', role: 'host', evidence: 'Stratechery author, co-hosts Dithering.' },
        { name: 'John Gruber', role: 'host', evidence: 'Daring Fireball author, co-host.' },
      ],
    };
    const { requests, resolve } = fakeClaude(message(JSON.stringify(answer)));
    expect(await resolve(facts)).toEqual({ resolution: answer, model: 'claude-sonnet-5-5' });
    expect(requests[0]).toMatchObject({
      model: 'claude-sonnet-5-5',
      fallbacks: 'default',
      output_config: { effort: 'low', format: { type: 'json_schema' } },
    });
    expect(requests[0].messages[0].content).toContain('"Watermarks"');
  });

  it('rejects refusals and answers outside the schema', async () => {
    await expect(fakeClaude(message('', 'refusal')).resolve(facts)).rejects.toThrow('refused');
    await expect(
      fakeClaude(message(JSON.stringify({ kind: 'podcast', people: [] }))).resolve(facts)
    ).rejects.toThrow();
  });
});
