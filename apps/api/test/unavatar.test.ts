import { afterEach, describe, expect, it, vi } from 'vitest';
import { avatarLimits, unavatarLookup, unavatarUrl } from '../src/people-avatars';
import type { Env } from '../src/types';

describe('unavatar.io answers', () => {
  it('reads the documented shape and the bare one', () => {
    const url = 'https://pbs.twimg.com/profile_images/1/a_normal.jpg';
    expect(unavatarUrl({ status: 'success', message: 'ok', data: { url } })).toBe(url);
    expect(unavatarUrl({ url })).toBe(url);
  });

  it('treats fail as no avatar and anything else as an error', () => {
    expect(unavatarUrl({ status: 'fail', code: 'ENOTFOUND', message: 'not found' })).toBeNull();
    expect(() => unavatarUrl({ status: 'error', code: 'EPROVIDER' })).toThrow('unavatar_EPROVIDER');
    expect(() => unavatarUrl({ status: 'success', data: {} })).toThrow('unavatar_unexpected_body');
    expect(() => unavatarUrl(null)).toThrow('unavatar_unexpected_body');
  });

  afterEach(() => vi.unstubAllGlobals());

  it("sends the app's key when there is one, and only then", async () => {
    const sent: (string | null)[] = [];
    vi.stubGlobal('fetch', async (_url: string, init: RequestInit) => {
      sent.push(new Headers(init.headers).get('x-api-key'));
      return Response.json({ url: 'https://pbs.twimg.com/profile_images/1/a_normal.jpg' });
    });
    await unavatarLookup('sk_test')('chamath');
    await unavatarLookup()('chamath');
    expect(sent).toEqual(['sk_test', null]);
  });

  it('allows 48 a day with a key (50 free) and 22 without (25 per shared IP)', () => {
    expect(avatarLimits({ UNAVATAR_API_KEY: 'sk_test' } as Env)).toEqual({
      paceMs: 1_800_000,
      daily: 48,
    });
    expect(avatarLimits({} as Env)).toEqual({ paceMs: 5_400_000, daily: 22 });
  });
});
