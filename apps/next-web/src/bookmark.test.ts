import { describe, expect, test } from 'bun:test';
import {
  NEUTRAL_TINT,
  aboutText,
  actionLabel,
  bookmarkChange,
  chapterStamp,
  chapterUrl,
  episodeLinks,
  initials,
  isBookmarked,
  kindOf,
  lengthLabel,
  heroDescription,
  linkParts,
  mentions,
  mentionsHeading,
  nameKey,
  joinKey,
  knownPerson,
  orderSiblings,
  pageSections,
  shownByline,
  sourceMark,
  postText,
  readPageColour,
  splitCreator,
  storedPost,
  threadPosts,
  tintFromPixels,
  writePageColour,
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
  test('the main button says where it opens', () => {
    expect(actionLabel('youtube', 'https://www.youtube.com/watch?v=a')).toBe('Open in YouTube');
    expect(actionLabel('spotify', 'https://open.spotify.com/episode/a')).toBe('Open in Spotify');
    expect(actionLabel('x', 'https://x.com/i/status/1')).toBe('Open in X');
    expect(actionLabel('web', 'https://www.example.com/a')).toBe('Open example.com');
    expect(actionLabel('web', 'not a url')).toBe('Open');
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

describe('posts', () => {
  test('a post reads as written, and keeps a short link Zine cannot place', () => {
    expect(postText('Tom &amp; Jerry &lt;3\n\nRead the announcement https://t.co/abc123 ')).toBe(
      'Tom & Jerry <3\n\nRead the announcement https://t.co/abc123'
    );
  });
  test('name and handle', () => {
    expect(splitCreator('Addy Osmani (@addyosmani)')).toEqual({
      name: 'Addy Osmani',
      handle: '@addyosmani',
    });
    expect(splitCreator('joel', 'https://x.com/joelhooks')).toEqual({
      name: 'joel',
      handle: '@joelhooks',
    });
    expect(splitCreator(undefined)).toEqual({ name: undefined, handle: undefined });
  });
  const content = (title: string, description: string) =>
    ({
      url: 'https://x.com/i/status/1',
      platform: 'x',
      type: 'post',
      title,
      description,
      creator: 'Uber Engineering (@UberEng)',
      thumbnail: 'https://pbs.example/p.jpg',
      publishedAt: '2026-11-23T23:29:14.000Z',
    }) as RemoteItem['content'];
  test('a plain post shows its words once; its title is only their start', () => {
    const post = storedPost(
      content('It’s incredible that this…', 'It’s incredible that this\nworked'),
      'a'
    );
    expect(post.headline).toBeUndefined();
    expect(post.text).toBe('It’s incredible that this\nworked');
    expect(post.handle).toBe('@UberEng');
    expect(post.pictures).toEqual([{ url: 'https://pbs.example/p.jpg' }]);
  });
  test("an avatar stored as the picture is not shown as the post's picture", () => {
    const stored = {
      ...content('Plain', 'Plain words'),
      thumbnail: 'https://pbs.twimg.com/profile_images/1/a_normal.jpg',
    };
    expect(storedPost(stored, 'a').pictures).toEqual([]);
  });
  test('a long-form post keeps its headline above its opening lines', () => {
    const post = storedPost(
      content('How Uber Evals Skills', 'Skills at Enterprise Scale\nA skill is'),
      'a'
    );
    expect(post.headline).toBe('How Uber Evals Skills');
    expect(post.text).toBe('Skills at Enterprise Scale\nA skill is');
  });
  test('a post with nothing stored but a title shows the title as its words', () => {
    expect(storedPost(content('Only this', ''), 'a')).toMatchObject({
      headline: undefined,
      text: 'Only this',
    });
  });
  const thread = {
    selectedId: '3',
    posts: [
      {
        id: '3',
        author_id: 'u1',
        text: '@b agreed &amp; https://t.co/link',
        entities: { urls: [{ url: 'https://t.co/link', expanded_url: 'https://example.com/a' }] },
        referenced_tweets: [{ id: '2', type: 'replied_to' }],
      },
      {
        id: '1',
        author_id: 'u2',
        text: 'Look https://t.co/pic',
        attachments: { media_keys: ['m1', 'gone'] },
        entities: { urls: [{ url: 'https://t.co/pic', media_key: 'm1' }] },
      },
      {
        id: '2',
        author_id: 'u2',
        text: 'second',
        referenced_tweets: [{ id: '1', type: 'replied_to' }],
      },
      {
        id: '4',
        author_id: 'u1',
        text: 'a later reply',
        referenced_tweets: [{ id: '3', type: 'replied_to' }],
      },
    ],
    users: [
      { id: 'u1', name: 'A', username: 'a', profile_image_url: 'https://pbs.example/a_normal.jpg' },
      { id: 'u2', name: 'B', username: 'b' },
    ],
    media: [{ media_key: 'm1', url: 'https://pbs.example/m1.jpg', width: 4, height: 3 }],
  };
  test('a conversation runs from the first post replied to down to the saved one', () => {
    const posts = threadPosts(thread);
    expect(posts.map((post) => post.id)).toEqual(['1', '2', '3']);
    expect(posts[0]).toMatchObject({
      name: 'B',
      handle: '@b',
      text: 'Look',
      pictures: [{ url: 'https://pbs.example/m1.jpg', width: 4, height: 3 }],
    });
    expect(posts[2]).toMatchObject({
      text: '@b agreed & https://example.com/a',
      avatar: 'https://pbs.example/a_200x200.jpg',
    });
  });
  test('a conversation without the saved post gives nothing', () => {
    expect(threadPosts({ ...thread, selectedId: '9' })).toEqual([]);
    expect(threadPosts(undefined)).toEqual([]);
  });
  test('links and mentions become links; an email address does not', () => {
    expect(linkParts('hi @ken see https://www.example.com/a/. mail a@b.co')).toEqual([
      { text: 'hi ' },
      { text: '@ken', href: 'https://x.com/ken' },
      { text: ' see ' },
      { text: 'example.com/a', href: 'https://www.example.com/a/' },
      { text: '. mail a@b.co' },
    ]);
  });
});

describe('page colour setting', () => {
  test('off until it is turned on, and it survives storage that throws', () => {
    const store = new Map<string, string>();
    const storage = {
      getItem: (key: string) => store.get(key) ?? null,
      setItem: (key: string, value: string) => void store.set(key, value),
    };
    expect(readPageColour(storage)).toBe(false);
    writePageColour(true, storage);
    expect(readPageColour(storage)).toBe(true);
    writePageColour(false, storage);
    expect(readPageColour(storage)).toBe(false);
    const broken = {
      getItem: () => {
        throw Error('blocked');
      },
      setItem: () => {
        throw Error('blocked');
      },
    };
    expect(readPageColour(broken)).toBe(false);
    expect(() => writePageColour(true, broken)).not.toThrow();
  });
});

describe('the bookmark toggle', () => {
  const inbox = { status: 'received', archived: false } as const;
  const save = { status: 'saved', archived: false } as const;
  const archived = { status: 'saved', archived: true } as const;
  test('filled only for a save that is not archived', () => {
    expect([inbox, save, archived].map(isBookmarked)).toEqual([false, true, false]);
  });
  test('on saves an inbox item or brings a save back; off archives a save', () => {
    expect(bookmarkChange(inbox, true)).toEqual({ status: 'saved' });
    expect(bookmarkChange(archived, true)).toEqual({ archived: false });
    expect(bookmarkChange(save, false)).toEqual({ archived: true });
  });
  test('nothing to send when it is already there', () => {
    expect(bookmarkChange(save, true)).toBeNull();
    expect(bookmarkChange(inbox, false)).toBeNull();
    expect(bookmarkChange(archived, false)).toBeNull();
  });
});

describe('the page after the iOS page (2026-12-04)', () => {
  test("the main button shows the platform's mark, by platform and else by host", () => {
    expect(sourceMark('youtube', 'https://example.com')).toBe('youtube');
    expect(sourceMark('web', 'https://youtu.be/a')).toBe('youtube');
    expect(sourceMark('', 'https://m.youtube.com/watch?v=a')).toBe('youtube');
    expect(sourceMark('spotify', 'https://open.spotify.com/episode/a')).toBe('spotify');
    expect(sourceMark('', 'https://twitter.com/a/status/1')).toBe('x');
    expect(sourceMark('substack', 'https://a.example')).toBe('substack');
    expect(sourceMark('web', 'https://writer.substack.com/p/a')).toBe('substack');
    expect(sourceMark('rss', 'https://podcasts.apple.com/us/podcast/a')).toBe('apple-podcasts');
    expect(sourceMark('rss', 'https://overcast.fm/+abc')).toBe('overcast');
    expect(sourceMark('rss', 'https://pca.st/abc')).toBe('pocket-casts');
    expect(sourceMark('web', 'https://www.example.com/a')).toBe('web');
    expect(sourceMark('web', 'not a url')).toBe('web');
  });
  test('the hero describes from one source: the prose, else the summary', () => {
    expect(heroDescription('Prose', 'Prose and more', 'Summary')).toEqual({
      short: 'Prose',
      full: 'Prose and more',
      isSummary: false,
    });
    expect(heroDescription('', undefined, 'Summary')).toEqual({
      short: 'Summary',
      isSummary: true,
    });
    expect(heroDescription('', undefined, undefined)).toBeUndefined();
  });
  const none = {
    chapters: false,
    siblings: false,
    links: false,
    glance: false,
    topics: false,
    mentions: false,
  };
  test('chapters take the list beside the hero; more from moves to cards in the band', () => {
    expect(
      pageSections({
        ...none,
        chapters: true,
        siblings: true,
        links: true,
        glance: true,
        mentions: true,
      })
    ).toEqual({
      side: ['chapters'],
      band: ['people', 'siblingCards', 'links', 'glance', 'notes'],
    });
  });
  test('without chapters the list is more from the creator; links stay below', () => {
    expect(pageSections({ ...none, siblings: true, links: true, topics: true })).toEqual({
      side: ['siblings'],
      band: ['links', 'topics', 'notes'],
    });
  });
  test('with neither list, the glance and topics move up beside the hero; links do not', () => {
    expect(pageSections({ ...none, links: true, glance: true, topics: true })).toEqual({
      side: ['glance', 'topics'],
      band: ['links', 'notes'],
    });
  });
  test('with nothing to sit beside the hero the side is empty', () => {
    expect(pageSections({ ...none, links: true, mentions: true })).toEqual({
      side: [],
      band: ['people', 'links', 'notes'],
    });
  });
  test('people first, each with a role; the creator by what they do', () => {
    const entities = [
      { name: 'Acme', kind: 'company' },
      { name: 'ben thompson', kind: 'person' },
      { name: 'Ada Lovelace', kind: 'person' },
      { name: 'Big idea', kind: 'key_concept' },
    ];
    expect(mentions(entities, 'Ben Thompson', 'podcast')).toEqual([
      { name: 'ben thompson', initials: 'BT', role: 'Host', isCreator: true },
      { name: 'Ada Lovelace', initials: 'AL', role: 'Mentioned', isCreator: false },
      { name: 'Acme', initials: 'A', role: 'Company', isCreator: false },
      { name: 'Big idea', initials: 'BI', role: 'Key concept', isCreator: false },
    ]);
    expect(mentions([{ name: 'X Y', kind: 'person' }], 'X Y', 'video')[0]!.role).toBe('Creator');
    expect(mentions([{ name: 'X Y', kind: 'person' }], 'X Y', 'post')[0]!.role).toBe('Author');
    expect(mentionsHeading(2, 0)).toBe('People');
    expect(mentionsHeading(0, 2)).toBe('Mentioned');
    expect(mentionsHeading(1, 1)).toBe('People & Mentions');
    expect(mentionsHeading(2, 0, 'podcast')).toBe('Hosts & Guests');
  });
  test('several authors are several people, before and after they are known', () => {
    const entities = [
      { name: 'Jho Low', kind: 'person' },
      { name: 'Tom Wright', kind: 'person' },
    ];
    const line = 'Bradley Hope, Tom Wright';
    const authors = ['Bradley Hope', 'Tom Wright'];
    const brief = (known: Parameters<typeof mentions>[3]) =>
      mentions(entities, line, 'book', known, authors).map((mention) => [
        mention.name,
        mention.role,
        mention.personId,
        mention.isCreator,
      ]);
    expect(brief([])).toEqual([
      ['Bradley Hope', 'Author', undefined, false],
      ['Tom Wright', 'Author', undefined, false],
      ['Jho Low', 'Mentioned', undefined, false],
    ]);
    const makes = [{ creator: line, role: 'maker' }];
    expect(
      brief([
        { id: 'p_tom', name: 'Tom Wright', makes },
        { id: 'p_brad', name: 'Bradley Hope', makes },
      ])
    ).toEqual([
      ['Bradley Hope', 'Author', 'p_brad', false],
      ['Tom Wright', 'Author', 'p_tom', false],
      ['Jho Low', 'Mentioned', undefined, false],
    ]);
  });
  test('people known from the People tab lead with their photo and open what they make', () => {
    const known = [
      {
        id: 'p_ben',
        name: 'Ben Thompson',
        imageUrl: 'https://img/ben.jpg',
        makes: [{ creator: 'Stratechery', role: 'host' }],
      },
      {
        id: 'p_john',
        name: 'John Gruber',
        imageUrl: 'http://insecure/john.jpg',
        makes: [{ creator: 'Stratechery', role: 'owner' }],
      },
      {
        id: 'p_ada',
        name: 'Ada Lovelace',
        makes: [{ creator: 'Engines', role: 'host' }],
        links: [],
      },
    ];
    const entities = [
      { name: 'Acme', kind: 'company' },
      { name: 'Ada Lovelace', kind: 'person' },
      { name: 'Dr. Ada Lovelace', kind: 'person' },
      { name: 'ben thompson', kind: 'person' },
      { name: 'Grace Hopper', kind: 'person' },
    ];
    const list = mentions(entities, 'Stratechery', 'podcast', known);
    expect(list.map((m) => [m.name, m.role])).toEqual([
      ['John Gruber', 'Host'],
      ['ben thompson', 'Host'],
      ['Ada Lovelace', 'Mentioned'],
      ['Grace Hopper', 'Mentioned'],
      ['Acme', 'Company'],
    ]);
    expect(list[0]).toMatchObject({
      personId: 'p_john',
      imageUrl: undefined,
      opens: 'Stratechery',
    });
    expect(list[1]).toMatchObject({ imageUrl: 'https://img/ben.jpg', opens: 'Stratechery' });
    expect(list[2]!.opens).toBe('Engines');
    expect(list[3]!.opens).toBeUndefined();
  });
  test('names match as the API joins people', () => {
    expect(nameKey('Dr. José Núñez')).toBe('josenunez');
    expect(joinKey('Robert C. Martin')).toBe(joinKey('Robert Martin'));
    const known = [
      { id: 'p', name: 'Chris Williamson', makes: [], links: [{ handle: 'ChrisWillx' }] },
    ];
    expect(knownPerson(known, 'Chris Will')?.id).toBe('p');
    expect(knownPerson(known, 'Someone Else')).toBeUndefined();
  });
});

test('the name under the title is the byline, else the item’s own creator', () => {
  expect(shownByline(undefined, 'Steven Pinker', 'https://a/icon.png')).toEqual({
    name: 'Steven Pinker',
    imageUrl: 'https://a/icon.png',
  });
  // A site without an icon goes without a picture, never with the author's.
  expect(
    shownByline({ kind: 'site', name: 'Quillette', imageUrl: null }, 'S', 'https://a/s.png')
  ).toEqual({
    name: 'Quillette',
    imageUrl: undefined,
    isIcon: true,
  });
  expect(shownByline(null, undefined, undefined)).toBeUndefined();
});
