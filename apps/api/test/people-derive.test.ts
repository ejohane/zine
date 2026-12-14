import { describe, expect, it } from 'vitest';
import {
  creatorFacts,
  derivePeople,
  emptyEdits,
  handleMatches,
  joinKey,
  mentionsOf,
  sameNameSuggestions,
  socialProfile,
  type CreatorInput,
} from '../src/people-derive';

const senraNotes = `Show notes\nX: https://x.com/davidsenra\nInstagram: https://www.instagram.com/davidsenra\nThreads: https://www.threads.com/@davidsenra\nSponsor: https://ramp.com`;
const creator = (overrides: Partial<CreatorInput>): CreatorInput => ({
  name: 'Someone',
  platform: 'youtube',
  kind: 'channel',
  url: null,
  image: null,
  total: 3,
  latestAt: '2026-12-01T00:00:00.000Z',
  following: false,
  samples: [],
  ...overrides,
});
const allIn = creator({
  name: 'All-In Podcast',
  following: true,
  total: 40,
  samples: [1, 2, 3, 4, 5].map((n) => ({
    description: `Episode ${n}\nhttps://x.com/chamath\nhttps://x.com/Jason\nhttps://x.com/DavidSacks\nhttps://x.com/friedberg\nhttps://x.com/theallinpod\nGuest: https://x.com/guest${n}`,
    entities: [
      { name: 'Chamath Palihapitiya', kind: 'person' },
      { name: 'Jason Calacanis', kind: 'Person' },
      { name: n === 1 ? 'DavidSacks' : 'David Sacks', kind: 'person' },
      { name: 'David Friedberg', kind: 'person' },
      { name: `Guest ${n}`, kind: 'person' },
      { name: 'Nvidia', kind: 'company' },
    ],
  })),
});
const senraYouTube = creator({
  name: 'David Senra',
  following: true,
  total: 12,
  image: 'itm_1\nhttps://img/senra.jpg',
  samples: [1, 2, 3].map(() => ({ description: senraNotes, entities: [] })),
});
const founders = creator({
  name: 'Founders Podcast',
  platform: 'spotify',
  kind: 'show',
  total: 30,
  samples: [1, 2].map(() => ({ description: senraNotes, entities: [] })),
});

describe('working out people', () => {
  it('reads profile links, not posts or company pages', () => {
    expect(socialProfile('https://x.com/davidsenra')).toMatchObject({
      platform: 'x',
      handle: 'davidsenra',
    });
    expect(socialProfile('https://x.com/chamath/status/123')).toBeNull();
    expect(socialProfile('https://www.linkedin.com/company/allinpod')).toBeNull();
    expect(socialProfile('https://www.threads.com/@davidsenra')).toMatchObject({
      platform: 'threads',
    });
    expect(socialProfile('https://www.instagram.com/p/abc')).toBeNull();
  });

  it('matches handles to names', () => {
    expect(handleMatches('chamath', 'Chamath Palihapitiya')).toBe(true);
    expect(handleMatches('DavidSacks', 'David Sacks')).toBe(true);
    expect(handleMatches('friedberg', 'David Friedberg')).toBe(true);
    expect(handleMatches('theallinpod', 'David Sacks')).toBe(false);
  });

  it('turns a show whose episodes keep naming the same people into those people', () => {
    const people = derivePeople([creatorFacts(allIn)]);
    expect(people.map((person) => person.name).sort()).toEqual([
      'Chamath Palihapitiya',
      'David Friedberg',
      'David Sacks',
      'Jason Calacanis',
    ]);
    const sacks = people.find((person) => person.name === 'David Sacks')!;
    expect(sacks.makes).toEqual([{ creator: 'All-In Podcast', role: 'host' }]);
    expect(sacks.links.map((link) => link.handle)).toEqual(['davidsacks']);
    expect(sacks.following).toBe(true);
  });

  it('joins one person across platforms by a shared social account', () => {
    const people = derivePeople([creatorFacts(senraYouTube), creatorFacts(founders)]);
    expect(people).toHaveLength(1);
    expect(people[0].name).toBe('David Senra');
    expect(people[0].makes.map((make) => make.creator)).toEqual([
      'Founders Podcast',
      'David Senra',
    ]);
    expect(people[0].links.map((link) => link.platform).sort()).toEqual([
      'instagram',
      'threads',
      'x',
    ]);
    expect(people[0].image).toBe('itm_1\nhttps://img/senra.jpg');
    expect(people[0].total).toBe(42);
  });

  it("prefers someone's own picture over a show's artwork, whichever source names them", () => {
    const logo = 'itm_2\nhttps://img/founders-logo.jpg';
    const resolvedAs = (kind: 'person' | 'show') => ({
      kind,
      people: [{ name: 'David Senra', role: kind === 'person' ? 'owner' : 'host' } as const],
    });
    const shows = [
      { ...creatorFacts({ ...founders, image: logo }), resolution: resolvedAs('show') },
      {
        ...creatorFacts({ ...founders, name: 'Founders', platform: 'youtube', image: logo }),
        resolution: resolvedAs('show'),
      },
    ];
    const channel = { ...creatorFacts(senraYouTube), resolution: resolvedAs('person') };
    // Whichever comes first, the host part (from the shows) names him, but his channel's face wins.
    for (const creators of [
      [...shows, channel],
      [channel, ...shows],
    ]) {
      const [senra] = derivePeople(creators);
      expect(senra.makes.map((make) => make.creator).sort()).toEqual([
        'David Senra',
        'Founders',
        'Founders Podcast',
      ]);
      expect(senra.image).toBe('itm_1\nhttps://img/senra.jpg');
    }
    // A photo of him from the web also beats the logo; with nothing else, the logo stands in.
    const withPhoto = shows.map((show) => ({
      ...show,
      resolution: {
        kind: 'show' as const,
        people: [
          { name: 'David Senra', role: 'host' as const, photo: 'person:davidsenra:abcd1234' },
        ],
      },
    }));
    expect(derivePeople([shows[0], withPhoto[1]])[0].image).toBe('person:davidsenra:abcd1234');
    expect(derivePeople(shows)[0].image).toBe(logo);
  });

  it("keeps a guest's link off the creator", () => {
    const facts = creatorFacts(
      creator({
        name: 'Interviews',
        samples: [1, 2, 3, 4].map((n) => ({ description: `Guest https://x.com/guest${n}` })),
      })
    );
    expect(facts.own).toEqual([]);
  });

  it('applies merges, splits, renames, hides and link changes', () => {
    const facts = [
      creatorFacts(senraYouTube),
      creatorFacts(founders),
      creatorFacts(creator({ name: 'Dr. Imani Hart' })),
      creatorFacts(creator({ name: 'Imani Hart', platform: 'spotify', kind: 'show' })),
    ];
    const merged = derivePeople(facts);
    expect(merged.map((person) => person.name).sort()).toEqual(['David Senra', 'Imani Hart']);

    const edits = emptyEdits();
    edits.splits.push(['c:davidsenra', 'c:founderspodcast']);
    edits.people.set('c:davidsenra', { name: 'David S.', hidden: false });
    edits.links.push({
      key: 'c:davidsenra',
      platform: 'x',
      handle: 'davidsenra',
      action: 'remove',
    });
    edits.links.push({ key: 'c:davidsenra', platform: 'tiktok', handle: 'senra', action: 'add' });
    const split = derivePeople(facts, edits);
    const senra = split.find((person) => person.parts.includes('c:davidsenra'))!;
    expect(senra.name).toBe('David S.');
    expect(senra.parts).toEqual(['c:davidsenra']);
    expect(senra.links.map((link) => `${link.platform}:${link.handle}`).sort()).toEqual([
      'instagram:davidsenra',
      'threads:davidsenra',
      'tiktok:senra',
    ]);
    expect(split.find((person) => person.parts.includes('c:founderspodcast'))).toBeTruthy();

    edits.people.set('c:founderspodcast', { name: null, hidden: true });
    expect(
      derivePeople(facts, edits).some((person) => person.parts.includes('c:founderspodcast'))
    ).toBe(false);
  });

  it('suggests likely duplicates unless the owner said they are not the same', () => {
    const facts = [
      creatorFacts(creator({ name: 'Imani Hart' })),
      creatorFacts(creator({ name: 'Hart, Imani J.', platform: 'web', kind: 'publication' })),
    ];
    const people = derivePeople(facts);
    expect(people).toHaveLength(2);
    const imani = people.find((person) => person.name === 'Imani Hart')!;
    expect(sameNameSuggestions(imani, people, []).map((person) => person.name)).toEqual([
      'Hart, Imani J.',
    ]);
    expect(sameNameSuggestions(imani, people, [['c:imanihart', 'c:hartimanij']])).toEqual([]);
  });

  it('links and unlinks shows by hand', () => {
    const facts = [creatorFacts(allIn), creatorFacts(creator({ name: 'BG2 Pod', total: 5 }))];
    const edits = emptyEdits();
    edits.creators.push({ key: 'h:davidsacks', creator: 'BG2 Pod', action: 'add' });
    const people = derivePeople(facts, edits);
    const sacks = people.find((person) => person.parts.includes('h:davidsacks'))!;
    expect(sacks.makes.map((make) => make.creator).sort()).toEqual(['All-In Podcast', 'BG2 Pod']);

    edits.creators.push({ key: 'h:davidsacks', creator: 'BG2 Pod', action: 'remove' });
    const after = derivePeople(facts, edits);
    expect(after.find((person) => person.parts.includes('h:davidsacks'))!.makes).toEqual([
      { creator: 'All-In Podcast', role: 'host' },
    ]);
    expect(after.find((person) => person.parts.includes('c:bg2pod'))).toBeTruthy();
  });
});

describe('people from resolved sources', () => {
  const resolved = (
    overrides: Partial<CreatorInput>,
    resolution: {
      kind: 'person' | 'show' | 'publication' | 'company' | 'other';
      people: { name: string; role: 'owner' | 'host' | 'cohost' | 'author' }[];
    }
  ) => ({ ...creatorFacts(creator(overrides)), resolution });

  it('keeps shows, publications and companies out, and names their real people', () => {
    const people = derivePeople([
      resolved({ name: 'Acquired', kind: 'show' }, { kind: 'show', people: [] }),
      resolved({ name: 'Jane Street', kind: 'channel' }, { kind: 'company', people: [] }),
      resolved(
        { name: 'Sharp Tech with Ben Thompson', kind: 'show', following: true, total: 12 },
        {
          kind: 'show',
          people: [
            { name: 'Ben Thompson', role: 'host' },
            { name: 'Andrew Sharp', role: 'cohost' },
            { name: 'Ben', role: 'host' },
          ],
        }
      ),
      resolved(
        { name: 'Dithering', kind: 'show', total: 20 },
        {
          kind: 'show',
          people: [
            { name: 'Ben Thompson', role: 'host' },
            { name: 'John Gruber', role: 'host' },
          ],
        }
      ),
      resolved(
        { name: 'Stratechery', platform: 'web', kind: 'publication', total: 5 },
        { kind: 'publication', people: [{ name: 'Ben Thompson', role: 'author' }] }
      ),
      resolved(
        { name: 'PowerfulJRE', kind: 'channel', total: 2 },
        { kind: 'person', people: [{ name: 'Joe Rogan', role: 'owner' }] }
      ),
    ]);
    expect(people.map((person) => person.name).sort()).toEqual([
      'Andrew Sharp',
      'Ben Thompson',
      'Joe Rogan',
      'John Gruber',
    ]);
    const ben = people.find((person) => person.name === 'Ben Thompson')!;
    expect(ben.makes).toEqual([
      { creator: 'Dithering', role: 'host' },
      { creator: 'Sharp Tech with Ben Thompson', role: 'host' },
      { creator: 'Stratechery', role: 'maker' },
    ]);
    expect(ben.following).toBe(true);
    expect(people.find((person) => person.name === 'Joe Rogan')!.makes).toEqual([
      { creator: 'PowerfulJRE', role: 'maker' },
    ]);
  });

  it('never joins two people on a first name, and drops first-name hosts', () => {
    const show = (name: string, host: string) =>
      creatorFacts(
        creator({
          name,
          kind: 'show',
          samples: [1, 2, 3].map(() => ({ entities: [{ name: host, kind: 'person' }] })),
        })
      );
    expect(
      derivePeople([show('Two Shows A', 'Ben'), show('Two Shows B', 'Ben')]).map((p) => p.name)
    ).toEqual(['Two Shows A', 'Two Shows B']);
  });

  it('makes people of those named on two or more saves, joined to anyone of the same name', () => {
    const at = (day: number) => `2026-12-0${day}T00:00:00.000Z`;
    const person = (name: string) => ({ name, kind: 'person' });
    const mentions = mentionsOf([
      { itemId: 'i3', at: at(3), entities: [person('Carla Ruiz'), person('Ben')] },
      {
        itemId: 'i2',
        at: at(2),
        entities: [person('carla ruiz'), person('Carla Ruiz'), person('Ben')],
      },
      {
        itemId: 'i1',
        at: at(1),
        entities: [person('Carla Ruiz'), person('Once Only'), { name: 'Rust', kind: 'technology' }],
      },
      { itemId: 'i0', at: at(1), entities: [person('David Senra')] },
      { itemId: 'i4', at: at(4), entities: [person('Dr. David Senra')] },
    ]);
    // Full names only, each save once, under the spelling most saves use.
    expect(mentions.map((m) => [m.name, m.items, m.total])).toEqual([
      ['Carla Ruiz', ['i3', 'i2', 'i1'], 3],
      ['David Senra', ['i0', 'i4'], 2],
    ]);
    const people = derivePeople(
      [creatorFacts(creator({ name: 'David Senra', kind: 'channel' }))],
      emptyEdits(),
      mentions
    );
    const carla = people.find((p) => p.name === 'Carla Ruiz')!;
    expect(carla).toMatchObject({ key: 'm:carlaruiz', makes: [], total: 3, mentioned: 3 });
    // Someone who makes something keeps their own key and count.
    const senra = people.find((p) => p.name === 'David Senra')!;
    expect(senra).toMatchObject({ key: 'c:davidsenra', total: 3, mentioned: 2 });
    expect(senra.parts).toEqual(['c:davidsenra', 'm:davidsenra']);
  });
  it('joins the spellings names on saves come in: initials, quoted nicknames, handles, aliases', () => {
    expect(joinKey('Robert C. Martin')).toBe('robertmartin');
    expect(joinKey("Robert 'Uncle Bob' Martin")).toBe('robertmartin');
    expect(joinKey('Antonio G. Di Benedetto')).toBe(joinKey('Antonio Di Benedetto'));
    expect(joinKey("Conan O'Brien")).toBe('conanobrien');
    const at = '2026-12-01T00:00:00.000Z';
    const saves = (names: string[], n = 2) =>
      Array.from({ length: n }, (_, i) => ({
        itemId: `${names[0]}-${i}`,
        at,
        entities: names.map((name) => ({ name, kind: 'person' })),
      }));
    const mentions = mentionsOf([
      ...saves(['Robert C. Martin']),
      ...saves(["Robert 'Uncle Bob' Martin"], 3),
      ...saves(['Chris Willx'], 5),
      ...saves(['Chris Williamson']),
      ...saves(['Lil Dicky']),
      ...saves(['The Primeagen']),
      ...saves(['The author'], 4),
      ...saves(['Chris Williams']),
    ]);
    // The two Martins are one name on saves; "The author" is nobody.
    expect(mentions.map((m) => [m.name, m.total]).sort()).toEqual([
      ['Chris Williams', 2],
      ['Chris Williamson', 2],
      ['Chris Willx', 5],
      ['Lil Dicky', 2],
      ["Robert 'Uncle Bob' Martin", 5],
      ['The Primeagen', 2],
    ]);
    const social = (handle: string) => ({
      platform: 'x' as const,
      handle,
      url: `https://x.com/${handle}`,
      source: 'web' as const,
    });
    const people = derivePeople(
      [
        resolved(
          { name: 'Modern Wisdom', kind: 'show' },
          {
            kind: 'show',
            people: [{ name: 'Chris Williamson', role: 'host' }],
          }
        ),
        resolved(
          { name: 'Friends Keep Secrets', kind: 'show' },
          { kind: 'show', people: [{ name: 'Dave Burd', role: 'host' }] }
        ),
        resolved(
          { name: 'Latent Space', kind: 'show' },
          {
            kind: 'show',
            people: [
              { name: 'Alessio Fanelli', role: 'host' },
              { name: 'swyx', role: 'host' },
              { name: 'Ben', role: 'host' },
            ],
          }
        ),
        resolved(
          { name: 'The PrimeTime', kind: 'channel' },
          { kind: 'show', people: [{ name: 'ThePrimeagen', role: 'owner' }] }
        ),
      ].map((creator) => ({
        ...creator,
        resolution: {
          ...creator.resolution,
          people: creator.resolution.people.map((person) => ({
            ...person,
            socials:
              person.name === 'Chris Williamson'
                ? [social('chriswillx')]
                : person.name === 'Dave Burd'
                  ? [social('lildickytweets')]
                  : [],
          })),
        },
      })),
      emptyEdits(),
      mentions
    );
    const named = (name: string) => people.find((p) => p.name === name);
    // A handle read as a name joins its owner; a longer name that merely starts the same does not.
    expect(named('Chris Williamson')).toMatchObject({ mentioned: 7 });
    expect(named('Chris Williamson')?.mentionedIn).toHaveLength(7);
    expect(named('Chris Willx')).toBeUndefined();
    expect(named('Chris Williams')).toMatchObject({ makes: [] });
    expect(named('Dave Burd')).toMatchObject({ mentioned: 2 });
    // One-word aliases a resolver names are hosts; a bare first name still is not.
    expect(named('swyx')?.makes).toEqual([{ creator: 'Latent Space', role: 'host' }]);
    expect(named('Ben')).toBeUndefined();
    expect(named('ThePrimeagen')).toMatchObject({ mentioned: 2 });
    expect(named('The Primeagen')).toBeUndefined();
  });

  it('suggests a nickname or middle name of the same person as a likely duplicate', () => {
    const at = '2026-12-01T00:00:00.000Z';
    const mentions = mentionsOf(
      [
        'Jennifer Pattison Tuohy',
        'Jen Tuohy',
        'Nilay Patel',
        'Andy Hawkins',
        'Andrew Hawkins',
      ].flatMap((name) =>
        [1, 2].map((i) => ({ itemId: `${name}${i}`, at, entities: [{ name, kind: 'person' }] }))
      )
    );
    const people = derivePeople([], emptyEdits(), mentions);
    const jen = people.find((p) => p.name === 'Jen Tuohy')!;
    expect(sameNameSuggestions(jen, people, []).map((p) => p.name)).toEqual([
      'Jennifer Pattison Tuohy',
    ]);
    const andy = people.find((p) => p.name === 'Andy Hawkins')!;
    expect(sameNameSuggestions(andy, people, []).map((p) => p.name)).toEqual(['Andrew Hawkins']);
  });
});
