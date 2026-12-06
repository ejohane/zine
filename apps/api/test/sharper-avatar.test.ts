import { describe, expect, it } from 'vitest';
import { sharperAvatar } from '../src/creators';

describe('sharperAvatar', () => {
  it('asks X for the large avatar instead of the 48px one', () => {
    expect(sharperAvatar('https://pbs.twimg.com/profile_images/123/abc_normal.jpg')).toBe(
      'https://pbs.twimg.com/profile_images/123/abc_400x400.jpg'
    );
    expect(sharperAvatar('https://pbs.twimg.com/profile_images/123/abc_normal')).toBe(
      'https://pbs.twimg.com/profile_images/123/abc_400x400'
    );
  });

  it('leaves every other address alone', () => {
    for (const value of [
      'https://pbs.twimg.com/profile_images/123/abc_400x400.jpg',
      'https://pbs.twimg.com/media/abc_normal.jpg',
      'https://yt3.ggpht.com/abc_normal.jpg',
      'not a url',
    ])
      expect(sharperAvatar(value)).toBe(value);
  });
});
