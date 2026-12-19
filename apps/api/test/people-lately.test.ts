import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  latelyCards,
  latelyEntries,
  latelyPicks,
  publicRoute,
  publicVideos,
  youtubeVideoId,
  type PoolItem,
} from '../src/people-lately';
import type { CreatorFacts, Person } from '../src/people-derive';
import { quoteMaterial, verifiedQuote } from '../src/people-quotes';
import type { Env } from '../src/types';

const AT = Date.parse('2026-11-14T12:00:00.000Z');
const day = (n: number) => new Date(AT - n * 86_400_000).toISOString();

function person(key: string, name: string, extra: Partial<Person> = {}): Person {
  return {
    key,
    parts: [key],
    name,
    image: null,
    makes: [],
    links: [],
    following: false,
    total: 1,
    latestAt: null,
    mentionedIn: [],
    mentioned: 0,
    ...extra,
  };
}
let sequence = 0;
function item(fields: Partial<PoolItem>): PoolItem {
  sequence += 1;
  return {
    contentId: `cnt_${sequence}`,
    url: `https://example.com/${sequence}`,
    platform: 'youtube',
    type: 'video',
    title: null,
    creator: null,
    publishedAt: day(1),
    seenAt: day(1),
    durationSeconds: null,
    thumbnail: null,
    people: [],
    ...fields,
  };
}

const venki = person('m:Venki Ramakrishnan', 'Venki Ramakrishnan');
const jensen = person('m:Jensen Huang', 'Jensen Huang', { following: false });
const thorsten = person('c:Thorsten Ball', 'Thorsten Ball', {
  following: true,
  makes: [{ creator: 'Amp', role: 'host' }],
});
const chris = person('c:Chris Williamson', 'Chris Williamson', {
  links: [
    { platform: 'x', handle: 'chriswillx', url: 'https://x.com/chriswillx', source: 'notes' },
  ],
});
const people = [venki, jensen, thorsten, chris];

describe('people lately', () => {
  it('tells guest spots, mentions and their own things apart', () => {
    const guest = item({
      title: 'Nobel Prize Winner: AI’s Impact On Drug Discovery | Venki Ramakrishnan',
      creator: 'Ryan Peterman',
      people: ['Venki Ramakrishnan', 'Ryan Peterman'],
    });
    const talk = item({
      title: 'It only takes a prick to pop a bubble',
      creator: 'The Verge',
      people: ['Jensen Huang', 'Nilay Patel'],
    });
    const own = item({ title: 'You’re only 21 people', creator: 'Amp', people: ['Thorsten Ball'] });
    const entries = latelyEntries([guest, talk, own], people, { at: AT });
    const byPerson = new Map(entries.map((entry) => [entry.person, entry.kind]));
    expect(byPerson.get(venki.key)).toBe('appeared');
    expect(byPerson.get(jensen.key)).toBe('mentioned');
    expect(byPerson.get(thorsten.key)).toBe('made');
    // Nobody People knows: Nilay Patel and Ryan Peterman are not in this owner's People.
    expect(entries).toHaveLength(3);
  });

  it('folds a guest spot’s clips into the full episode', () => {
    const full = item({
      title: 'Nobel Prize Winner | Venki Ramakrishnan',
      creator: 'Ryan Peterman',
      durationSeconds: 4400,
      publishedAt: day(5),
      people: ['Venki Ramakrishnan'],
    });
    const clips = [2, 3, 4].map((n) =>
      item({
        title: `Clip ${n}`,
        creator: 'Ryan Peterman',
        durationSeconds: 60,
        publishedAt: day(n),
        people: ['Venki Ramakrishnan'],
      })
    );
    const entries = latelyEntries([full, ...clips], people, { at: AT });
    expect(entries).toHaveLength(1);
    expect(entries[0]).toMatchObject({
      contentId: full.contentId,
      kind: 'appeared',
      more: 3,
      at: day(2),
    });
  });

  it('matches a handle written as a name, and skips bare first names', () => {
    const handle = item({ title: 'Good taste', creator: 'Someone else', people: ['Chris Willx'] });
    const first = item({ title: 'Ep 1', creator: 'Someone', people: ['Venki'] });
    const entries = latelyEntries([handle, first], people, { at: AT });
    expect(entries.map((entry) => entry.person)).toEqual([chris.key]);
  });

  it('keeps to the window and leaves out what the owner dismissed', () => {
    const old = item({ creator: 'Amp', publishedAt: day(20), seenAt: day(20) });
    const dismissed = item({ creator: 'Amp' });
    const entries = latelyEntries([old, dismissed], people, {
      at: AT,
      skip: new Set([dismissed.contentId]),
    });
    expect(entries).toEqual([]);
  });

  it('shows two of someone’s own things per show and folds the rest', () => {
    const own = [1, 2, 3, 4].map((n) => item({ creator: 'Amp', publishedAt: day(n) }));
    const entries = latelyEntries(own, people, { at: AT });
    expect(entries.map((entry) => entry.more)).toEqual([0, 2]);
  });

  it('picks guest spots and people several shows talked about for Home', () => {
    const shows = ['Stratechery', 'Dithering', 'The Verge'].map((creator) =>
      item({ title: 'The affair', creator, people: ['Jensen Huang'] })
    );
    const guest = item({
      title: 'A talk | Venki Ramakrishnan',
      creator: 'Ryan Peterman',
      people: ['Venki Ramakrishnan'],
    });
    const own = item({ creator: 'Amp' });
    // A stranger's guest spot: no picture, never followed or saved, so not on Home.
    const stranger = item({
      title: 'Chris Williamson on Amp',
      creator: 'Ryan Peterman',
      people: ['Chris Williamson'],
    });
    const entries = latelyEntries([...shows, guest, own, stranger], people, { at: AT });
    const known = new Map([
      [venki.key, { ...venki, image: 'https://img.example/v.jpg', mentioned: 3 }],
      [jensen.key, { ...jensen, image: 'https://img.example/j.jpg', total: 4 }],
      [thorsten.key, { ...thorsten, image: 'https://img.example/t.jpg' }],
      [chris.key, chris],
    ]);
    expect(entries.some((entry) => entry.person === chris.key)).toBe(true);
    const picks = latelyPicks(entries, known, new Map<string, CreatorFacts>(), new Set(), {
      at: AT,
    });
    expect(picks.map((pick) => [pick.kind, pick.entry.person])).toEqual([
      ['appeared', venki.key],
      ['talked', jensen.key],
      ['made', thorsten.key],
    ]);
    expect(picks[1].shows).toHaveLength(3);
    // Without a picture, even someone saved often stays off Home.
    const faceless = new Map(known);
    faceless.set(venki.key, { ...venki, mentioned: 9 });
    expect(
      latelyPicks(entries, faceless, new Map<string, CreatorFacts>(), new Set(), { at: AT }).map(
        (pick) => pick.entry.person
      )
    ).toEqual([jensen.key, thorsten.key]);
  });
  it('lets in only sources known to be public', () => {
    const channel = 'https://www.youtube.com/feeds/videos.xml?channel_id=UCabcdefghijklmnop';
    expect(publicRoute(channel, 'youtube_feed')).toBe(true);
    expect(publicRoute(`${channel}&token=1`, 'youtube_feed')).toBe(false);
    expect(publicRoute(channel.replace('https:', 'http:'), 'youtube_feed')).toBe(false);
    expect(
      publicRoute('https://www.youtube.com/playlist?list=UUabcdefghijklmnop', 'youtube_playlist')
    ).toBe(true);
    expect(
      publicRoute('https://www.youtube.com/playlist?list=PLabcdefghijklmnop', 'youtube_playlist')
    ).toBe(false);
    expect(
      publicRoute('https://open.spotify.com/show/4rOoJ6Egrf8K2IrywzwOMk', 'spotify_show')
    ).toBe(true);
    // A podcast or newsletter feed can be paid whatever its address looks like.
    expect(publicRoute('https://feeds.example.com/show.xml', 'feed')).toBe(false);
    expect(publicRoute('https://pod.example/private/premiumsubscriberkey', 'feed')).toBe(false);
    expect(
      publicRoute(
        'https://user:pass@www.youtube.com/feeds/videos.xml?channel_id=UCabcdefghijklmnop',
        'youtube_feed'
      )
    ).toBe(false);
  });
  it('shows one card per thing with everyone on it, own things only under Made', () => {
    const video = item({
      title: 'This Town is Being Buried Alive',
      creator: 'Amp',
      people: ['Venki Ramakrishnan', 'Jensen Huang'],
    });
    const own = item({ title: 'Something new', creator: 'Amp' });
    const entries = latelyEntries([video, own], people, { at: AT });
    const byKey = new Map(people.map((one) => [one.key, one]));
    const all = latelyCards(entries, byKey, { made: false });
    expect(all).toHaveLength(1);
    expect(all[0].lead.contentId).toBe(video.contentId);
    expect([all[0].lead, ...all[0].others].map((entry) => [entry.person, entry.kind])).toEqual([
      ['m:Jensen Huang', 'mentioned'],
      ['m:Venki Ramakrishnan', 'mentioned'],
    ]);
    const withMade = latelyCards(entries, byKey);
    expect(withMade).toHaveLength(2);
    const card = withMade.find((one) => one.lead.contentId === video.contentId)!;
    expect(card.others.map((entry) => entry.kind)).toEqual(['mentioned', 'made']);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
  });
  it('asks YouTube, signed out, which playlist videos are public', async () => {
    expect(youtubeVideoId('https://www.youtube.com/watch?v=carlafar001')).toBe('carlafar001');
    expect(youtubeVideoId('https://example.com/watch?v=carlafar001')).toBeNull();
    const asked: string[] = [];
    vi.stubGlobal('fetch', async (input: URL | string) => {
      const url = new URL(String(input));
      asked.push(url.toString());
      return Response.json({
        items: [
          { id: 'aaaaaaaaaaa', status: { privacyStatus: 'public' } },
          { id: 'bbbbbbbbbbb', status: { privacyStatus: 'private' } },
          { id: 'ccccccccccc', status: { privacyStatus: 'unlisted' } },
        ],
      });
    });
    const keyed = { YOUTUBE_API_KEY: 'synthetic-key' } as Env;
    const ids = ['aaaaaaaaaaa', 'bbbbbbbbbbb', 'ccccccccccc'];
    expect([...(await publicVideos(keyed, ids))]).toEqual(['aaaaaaaaaaa']);
    expect(asked).toHaveLength(1);
    expect(new URL(asked[0]).searchParams.get('key')).toBe('synthetic-key');
    // No key, or YouTube can't answer: none are known to be public.
    expect((await publicVideos({} as Env, ids)).size).toBe(0);
    vi.stubGlobal('fetch', async () => new Response('down', { status: 503 }));
    expect((await publicVideos(keyed, ids)).size).toBe(0);
  });
  it('keeps a quote only when it is word for word and picks their own lines', () => {
    const material =
      'So I told them: we ship small things every day, and the big things take care of themselves. Then we moved on.';
    expect(
      verifiedQuote(
        '"We ship small things every day, and the big things take care of themselves."',
        material
      )
    ).toBe('We ship small things every day, and the big things take care of themselves.');
    expect(
      verifiedQuote(
        'We ship big things every week and small things take care of themselves.',
        material
      )
    ).toBeNull();
    expect(verifiedQuote('Then we moved on.', material)).toBeNull();
    // Any script: an invented line never matches, a real one does.
    const russian =
      'Мы выпускаем маленькие вещи каждый день, и большие вещи заботятся о себе сами. Потом мы пошли дальше.';
    expect(
      verifiedQuote('Это совершенно другая фраза, которой нет в тексте этой беседы вообще', russian)
    ).toBeNull();
    expect(
      verifiedQuote(
        'Мы выпускаем маленькие вещи каждый день, и большие вещи заботятся о себе сами.',
        russian
      )
    ).toBe('Мы выпускаем маленькие вещи каждый день, и большие вещи заботятся о себе сами.');
    expect(verifiedQuote('— — — — — — — — — —', 'anything at all')).toBeNull();
    const labelled = quoteMaterial(
      {
        segments: [
          { speaker: 'Host', text: 'Welcome.' },
          { speaker: 'Carla Ruiz', text: 'Thanks for having me.' },
          { speaker: 'RUIZ', text: 'It was a long road.' },
        ],
      },
      'Carla Ruiz'
    );
    expect(labelled).toEqual({ text: 'Thanks for having me.', speaker: true });
    expect(
      quoteMaterial(
        {
          segments: [
            { speaker: 'Host', text: 'Hi.' },
            { speaker: 'RUIZ', text: 'It was a long road.' },
          ],
        },
        'Carla Ruiz'
      )
    ).toEqual({ text: 'It was a long road.', speaker: true });
    expect(quoteMaterial({ text: 'x'.repeat(100) }, 'Carla Ruiz').speaker).toBe(false);
    // A host sharing the surname: only the exact name counts, and two surname-only matches don't.
    const family = [
      { speaker: 'Alice Smith', text: 'Host line.' },
      { speaker: 'Bob Smith', text: 'Guest line.' },
    ];
    expect(quoteMaterial({ segments: family }, 'Bob Smith')).toEqual({
      text: 'Guest line.',
      speaker: true,
    });
    expect(
      quoteMaterial(
        { segments: family.map((s) => ({ ...s, speaker: s.speaker.split(' ')[0] + ' S. Smith' })) },
        'Bob Smith'
      ).speaker
    ).toBe(false);
    // Another speaker whose first name is the guest's surname is not the guest.
    expect(
      quoteMaterial(
        {
          segments: [
            { speaker: 'Scott Galloway', text: 'Host line.' },
            { speaker: 'Guest', text: 'Guest line.' },
          ],
        },
        'Adam Scott'
      ).speaker
    ).toBe(false);
  });
});
