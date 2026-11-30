import { describe, expect, test } from 'bun:test';
import {
  NEUTRAL_TINT,
  aboutText,
  actionLabel,
  chapterStamp,
  chapterUrl,
  episodeLinks,
  initials,
  kindOf,
  lengthLabel,
  orderSiblings,
  tintFromPixels,
} from './bookmark';
import type { RemoteItem } from './live-api';

const pixels = (...colours: [number, number, number, number][]) =>
  colours.flatMap(([r, g, b, count]) => Array.from({ length: count }, () => [r, g, b, 255]).flat());

const luminance = (hex: string) => {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const v = parseInt(hex.slice(i, i + 2), 16) / 255;
    return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
};

describe('page colour', () => {
  test('a black and white avatar gives the neutral near-black', () => {
    expect(tintFromPixels(pixels([0, 0, 0, 800], [255, 255, 255, 200], [90, 90, 90, 24]))).toBe(
      NEUTRAL_TINT
    );
    expect(tintFromPixels([])).toBe(NEUTRAL_TINT);
  });
  test('a few coloured pixels are not enough', () => {
    expect(tintFromPixels(pixels([0, 0, 0, 950], [220, 30, 30, 50]))).toBe(NEUTRAL_TINT);
  });
  test('the commonest hue wins and is dark enough for white text', () => {
    const tint = tintFromPixels(pixels([120, 40, 200, 600], [240, 200, 40, 200], [0, 0, 0, 224]));
    const [r, g, b] = [1, 3, 5].map((i) => parseInt(tint.slice(i, i + 2), 16));
    expect(b!).toBeGreaterThan(r!);
    expect(r!).toBeGreaterThan(g!);
    expect(1.05 / (luminance(tint) + 0.05)).toBeGreaterThan(7);
  });
  test('reds either side of zero are one hue', () => {
    const tint = tintFromPixels(pixels([230, 30, 40, 500], [230, 40, 30, 500]));
    const [r, g, b] = [1, 3, 5].map((i) => parseInt(tint.slice(i, i + 2), 16));
    expect(r!).toBeGreaterThan(g! * 2);
    expect(r!).toBeGreaterThan(b! * 2);
  });
});

describe('labels', () => {
  test('kinds', () => {
    expect(kindOf('video')).toBe('video');
    expect(kindOf('podcast_episode')).toBe('podcast');
    expect(kindOf('thread')).toBe('post');
    expect(kindOf('unknown')).toBe('article');
  });
  test('lengths and chapter times', () => {
    expect(lengthLabel(4424)).toBe('1 hr 14 min');
    expect(lengthLabel(3600)).toBe('1 hr');
    expect(lengthLabel(20)).toBe('1 min');
    expect(lengthLabel(0)).toBeUndefined();
    expect(chapterStamp(244)).toBe('4:04');
    expect(chapterStamp(3700)).toBe('1:01:40');
  });
  test('the main button names the kind and the place', () => {
    expect(actionLabel('video', 'youtube', 'https://www.youtube.com/watch?v=a')).toBe(
      'Watch on YouTube'
    );
    expect(actionLabel('podcast', 'spotify', 'https://open.spotify.com/episode/a')).toBe(
      'Listen on Spotify'
    );
    expect(actionLabel('article', 'web', 'https://www.example.com/a')).toBe('Read on example.com');
    expect(actionLabel('post', 'web', 'not a url')).toBe('Open');
  });
  test('only YouTube chapters link to their moment', () => {
    expect(chapterUrl('https://www.youtube.com/watch?v=abc', 'youtube', 93.4)).toBe(
      'https://www.youtube.com/watch?v=abc&t=93s'
    );
    expect(chapterUrl('https://open.spotify.com/episode/a', 'spotify', 93)).toBeUndefined();
  });
  test('initials', () => {
    expect(initials('Ken Wheeler')).toBe('KW');
    expect(initials('Jean-Luc van der Berg')).toBe('JB');
    expect(initials('Prince')).toBe('P');
  });
});

const description = `Ken joins to show off his work. Also: kids and bots.
Recorded November 18, 2026.

CHAPTERS
00:00 Cold Open
01:33 Family

LINKS
Replit https://replit.com
Grok Bot: https://x.ai/bot.
Replit again https://replit.com
https://example.com/bare
Dillon - https://x.com/dillon - https://dillon.example/`;

describe('descriptions', () => {
  test('the prose stops at the chapter list', () => {
    expect(aboutText(description)).toBe(
      'Ken joins to show off his work. Also: kids and bots.\nRecorded November 18, 2026.'
    );
    expect(aboutText('00:00 Intro\n01:00 Next')).toBe('00:00 Intro\n01:00 Next');
    expect(aboutText(undefined)).toBe('');
  });
  test('named links, once each, skipping bare links and social lists', () => {
    expect(episodeLinks(description)).toEqual([
      { label: 'Replit', url: 'https://replit.com', host: 'replit.com' },
      { label: 'Grok Bot', url: 'https://x.ai/bot', host: 'x.ai' },
    ]);
  });
});

const item = (id: string, url = `https://example.test/${id}`) =>
  ({ id, content: { url } }) as unknown as RemoteItem;

describe('more from this creator', () => {
  const lists = {
    saved: ['a', 'b', 'c', 'd', 'e', 'f', 'g'].map((id) => item(id)),
    feed: [item('x'), item('y'), item('dup', 'https://example.test/a')],
    finished: [item('done1'), item('done2'), item('done3')],
  };
  const ids = (groups: ReturnType<typeof orderSiblings>) =>
    groups.map((group) => [group.key, group.items.map((i) => i.id).join('')]);
  test('unfinished saves first, capped so the feed shows, then finished ones fill the list', () => {
    expect(ids(orderSiblings(lists, 'b', { cap: 5, total: 8 }))).toEqual([
      ['saved', 'acdef'],
      ['feed', 'xy'],
      ['finished', 'done1'],
    ]);
  });
  test('without limits everything is listed once, never the open item or a repeated link', () => {
    expect(ids(orderSiblings(lists, 'b'))).toEqual([
      ['saved', 'acdefg'],
      ['feed', 'xy'],
      ['finished', 'done1done2done3'],
    ]);
  });
  test('empty groups are left out', () => {
    expect(ids(orderSiblings({ saved: [item('a')], feed: [], finished: [] }, 'a'))).toEqual([]);
  });
});
