import { describe, expect, it } from 'vitest';
import { recentlyOpenedResult, recentlyOpenedRow } from '../src/recently-opened-mcp';

const base = {
  id: 'itm_5c46434a0a6062f79faad4ddef4ff98edf39ee31',
  archived: false,
  createdAt: '2026-12-11T15:25:13.971Z',
  savedAt: null,
  openedAt: '2026-12-15T01:19:12.457Z',
  progress: { position: 1517.25, unit: 'seconds', completedAt: null },
  content: {
    url: 'https://www.youtube.com/watch?v=UPiMuwYbzo0',
    platform: 'youtube',
    type: 'video',
    title:
      '  A  long title\nthat is   never cut, however long it runs past one line of a widget row  ',
    creator: { name: 'WVFRM Podcast' },
    thumbnail: 'https://i2.ytimg.com/vi/UPiMuwYbzo0/hqdefault.jpg',
    durationSeconds: 6069.4,
  },
};

describe('zine_recently_opened rows', () => {
  it('names the platform, links on Zine hosts and derives progress from seconds', async () => {
    const row = await recentlyOpenedRow(base);
    expect(row).toMatchObject({
      title: 'A long title that is never cut, however long it runs past one line of a widget row',
      creator: 'WVFRM Podcast',
      source: 'YouTube',
      url: `https://myzine.app/item/${base.id}`,
      sourceUrl: base.content.url,
      savedAt: base.createdAt,
      progress: 0.25,
      durationSeconds: 6069,
      readingMinutes: null,
      finished: false,
    });
    expect(row.imageUrl).toMatch(
      new RegExp(
        `^https://api-next\\.myzine\\.app/v1/img/items/${base.id}/thumbnail\\?v=[a-f0-9]{8}$`
      )
    );
    expect(Object.keys(row)).toHaveLength(14);
  });

  it('keeps every key, null when unknown, and reports more beyond the limit', async () => {
    const bare = {
      ...base,
      progress: { position: null, unit: null, completedAt: null },
      content: { url: 'https://example.com/a', platform: 'web', type: 'article', readMinutes: 7 },
    };
    const result = await recentlyOpenedResult([bare, base], 1, new Date('2026-12-15T02:00:00Z'));
    expect(result).toEqual({
      at: '2026-12-15T02:00:00.000Z',
      more: true,
      items: [
        expect.objectContaining({
          title: 'example.com',
          creator: null,
          source: 'example.com',
          imageUrl: null,
          progress: null,
          durationSeconds: null,
          readingMinutes: 7,
        }),
      ],
    });
  });
});
