import { describe, expect, it } from 'vitest';
import { unavatarUrl } from '../src/people-avatars';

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
});
