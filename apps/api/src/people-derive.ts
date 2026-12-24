/**
 * Working out the people behind an owner's library (docs/people.md). Pure: it takes the owner's
 * creators with a few recent items each and the owner's own corrections, and returns people.
 *
 * - A creator (a channel, show, publication or account, grouped by the name items show) whose
 *   recent items keep naming the same person or people is a show hosted by them; those people
 *   are its hosts. Any other creator is a person in their own right.
 * - Socials come from links in the creator's own items: a profile link that most of its recent
 *   items carry is the creator's own (a guest's link turns up once). A show's profile links go to
 *   the host whose name matches the handle.
 * - People with the same name, or the same social account, are one person.
 *
 * The owner's corrections are applied on top and outlive rebuilds: they are keyed by the stable
 * keys of the parts a person is made of (`c:<creator>` or `h:<host name>`), never by person id.
 */

import { jointAuthors } from './authors';

export type CreatorKind = 'channel' | 'show' | 'publication' | 'account' | null;
export type SocialPlatform =
  | 'x'
  | 'instagram'
  | 'threads'
  | 'linkedin'
  | 'tiktok'
  | 'bluesky'
  | 'mastodon'
  | 'blog';

export interface CreatorSample {
  title?: string | null;
  description?: string | null;
  links?: string[];
  entities?: { name: string; kind: string }[];
}
export interface CreatorInput {
  name: string;
  platform: string | null;
  kind: CreatorKind;
  url: string | null;
  /** Opaque image reference passed through to the person (the item image proxy input). */
  image: string | null;
  total: number;
  latestAt: string | null;
  following: boolean;
  samples: CreatorSample[];
}
/** A creator with the parts of it that are kept between rebuilds (no item text). */
export interface CreatorFacts {
  name: string;
  platform: string | null;
  kind: CreatorKind;
  url: string | null;
  image: string | null;
  total: number;
  inbox: number;
  latestAt: string | null;
  following: boolean;
  own: Social[];
  hosts: { key: string; name: string }[];
  /**
   * Who is behind the source, once resolved (`people-sources.ts`): its kind and the real people
   * who own or host it. Unresolved sources fall back to `hosts` and the creator's own name.
   */
  resolution?: SourceResolution | null;
}
export interface SourceResolution {
  kind: 'person' | 'show' | 'publication' | 'company' | 'other';
  people: {
    name: string;
    role: 'owner' | 'host' | 'cohost' | 'author';
    /** Their own socials, found on the web and backed by a retrieved page (`people-profiles.ts`). */
    socials?: Social[];
    /** A photo of them found on the web, as an image reference (`person:<key>:<hash>`). */
    photo?: string | null;
  }[];
}
/**
 * Who is behind a creator whose own name lists several people ("Bradley Hope, Tom Wright"): each
 * of them, whether or not the source is resolved yet, and beside anyone its resolution names. The
 * resolver has the last word only when it says the name is a company's.
 */
export function withJointAuthors<T extends SourceResolution>(
  creator: Pick<CreatorInput, 'name' | 'platform' | 'kind'>,
  resolution: T | null
): T | SourceResolution | null {
  const authors = jointAuthors(creator.name, creator.platform);
  if (!authors.length || resolution?.kind === 'company') return resolution;
  const people: SourceResolution['people'] = [...(resolution?.people ?? [])];
  const role = creator.kind === 'show' || creator.kind === 'channel' ? 'host' : 'author';
  for (const name of authors)
    if (!people.some((person) => joinKey(person.name) === joinKey(name)))
      people.push({ name, role });
  // Never `person`: that kind is one person's own account, and keeps only its owner.
  return { kind: !resolution || resolution.kind === 'person' ? 'other' : resolution.kind, people };
}
/** A full name: at least two words, so a bare first name never names or joins anyone. */
export const fullName = (name: string) => tokens(name).length >= 2;
export function creatorFacts(creator: CreatorInput & { inbox?: number }): CreatorFacts {
  return {
    name: creator.name,
    platform: creator.platform,
    kind: creator.kind,
    url: creator.url,
    image: creator.image,
    total: creator.total,
    inbox: creator.inbox ?? 0,
    latestAt: creator.latestAt,
    following: creator.following,
    own: ownProfiles(creator),
    hosts: hostsOf(creator),
  };
}
export interface Social {
  platform: SocialPlatform;
  handle: string;
  url: string;
  /**
   * `notes` (found in their items' descriptions and links), `account` (the creator is that
   * account), `web` (found by a web search, confirmed by a page it retrieved) or `owner`.
   */
  source: 'notes' | 'account' | 'web' | 'owner';
}
export interface PersonEdits {
  /** Pairs of part keys the owner merged. */
  merges: [string, string][];
  /** Pairs of part keys the owner said are not the same person. */
  splits: [string, string][];
  /** Part key → name the owner gave, or hidden. */
  people: Map<string, { name: string | null; hidden: boolean }>;
  /** Part key → creator names the owner linked (`add`) or unlinked (`remove`). */
  creators: { key: string; creator: string; action: 'add' | 'remove' }[];
  /** Part key → social links the owner added or removed. */
  links: { key: string; platform: SocialPlatform; handle: string; action: 'add' | 'remove' }[];
}
export interface Person {
  /** The key of the part that names this person; corrections are stored against it. */
  key: string;
  /** Every part this person is made of. */
  parts: string[];
  name: string;
  image: string | null;
  makes: { creator: string; role: 'maker' | 'host' }[];
  links: Social[];
  following: boolean;
  total: number;
  latestAt: string | null;
  /** Saves that name them (only people named on at least two), newest first, at most 24. */
  mentionedIn: string[];
  /** How many saves name them. */
  mentioned: number;
  /**
   * Every name its parts go by, as sources and saves wrote them (an owner's rename aside), so a
   * renamed or merged person still matches what was recorded under those names.
   */
  names?: string[];
}

const TITLED = /^\s*(dr|prof|mr|mrs|ms|sir)\b/i;
const later = (a: string | null, b: string | null) => (!a ? b : !b ? a : a > b ? a : b);

/** Someone named on the owner's saves (`mentionsOf`). */
export interface Mention {
  name: string;
  /** The saves that name them, newest first, at most 24. */
  items: string[];
  total: number;
  latestAt: string | null;
}

/** How many saves must name someone before they are a person of their own. */
export const MENTION_MINIMUM = 2;
const MENTION_ITEMS = 24;

/**
 * The people named on at least two saves, by full name (case, accents and titles aside), each
 * under the spelling most saves use. Items come newest first.
 */
export function mentionsOf(
  items: { itemId: string; at: string | null; entities: { name: string; kind: string }[] }[]
): Mention[] {
  const found = new Map<
    string,
    { spellings: Map<string, number>; items: string[]; latestAt: string | null }
  >();
  for (const item of items) {
    const seen = new Set<string>();
    for (const entity of item.entities) {
      if (entity.kind.trim().toLowerCase() !== 'person') continue;
      const name = entity.name.trim().replace(/\s+/g, ' ');
      const key = joinKey(name);
      if (!key || !fullName(name) || notAPerson(name) || seen.has(key)) continue;
      seen.add(key);
      const entry = found.get(key) ?? {
        spellings: new Map<string, number>(),
        items: [] as string[],
        latestAt: null as string | null,
      };
      entry.spellings.set(name, (entry.spellings.get(name) ?? 0) + 1);
      entry.items.push(item.itemId);
      entry.latestAt = later(entry.latestAt, item.at);
      found.set(key, entry);
    }
  }
  return [...found.values()]
    .filter((entry) => entry.items.length >= MENTION_MINIMUM)
    .map((entry) => ({
      name: [...entry.spellings.entries()].sort(
        (a, b) =>
          b[1] - a[1] ||
          Number(TITLED.test(a[0])) - Number(TITLED.test(b[0])) ||
          (a[0] < b[0] ? -1 : 1)
      )[0][0],
      items: entry.items.slice(0, MENTION_ITEMS),
      total: entry.items.length,
      latestAt: entry.latestAt,
    }));
}

export const emptyEdits = (): PersonEdits => ({
  merges: [],
  splits: [],
  people: new Map(),
  creators: [],
  links: [],
});

/** Lowercase letters and digits only, titles and honorifics dropped. */
export function normName(name: string) {
  return name
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/\b(dr|prof|mr|mrs|ms|sir)\b\.?/g, ' ')
    .replace(/[^a-z0-9]+/g, '');
}
const tokens = (name: string) =>
  name
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/\b(dr|prof|mr|mrs|ms|sir)\b\.?/g, ' ')
    .split(/[^a-z0-9]+/)
    .filter(Boolean);

/**
 * The key names join on: `normName` once a quoted nickname ("Robert 'Uncle Bob' Martin") and
 * single-letter middle initials ("Antonio G. Di Benedetto") are set aside, so those spellings are
 * one person. A name with nothing else to it keeps its plain key.
 */
export function joinKey(name: string) {
  const unquoted = name.replace(/["“”]([^"“”]+)["“”]|(^|\s)['‘’]([^'‘’]+)['‘’](?=\s|$)/g, ' ');
  // Words as written, so "O'Brien" stays one word and only a lone letter is an initial.
  const parts = unquoted.split(/\s+/).map(normName).filter(Boolean);
  const kept = parts.filter((part, i) => i === 0 || i === parts.length - 1 || part.length > 1);
  return kept.length >= 2 ? kept.join('') : normName(name);
}
/**
 * The full names a person goes by, for finding them in titles: their shown name, and the names
 * their parts were written with (kept through an owner's rename or merge).
 */
export function personNames(person: Pick<Person, 'name' | 'parts' | 'names'>) {
  return [
    ...new Set([
      person.name,
      ...(person.names ?? []),
      ...person.parts.filter((part) => /^[hm]:/.test(part)).map((part) => part.slice(2)),
    ]),
  ].filter((name) => fullName(name) && !notAPerson(name));
}

/**
 * Every key a person's records can be under (`joinKey` of each name in `personNames`, and the
 * normalized names their `h:` and `m:` parts were keyed by), so whatever was recorded under an
 * original spelling still finds them after a rename or merge.
 */
export function identityKeys(person: Pick<Person, 'name' | 'parts' | 'names'>) {
  const keys = new Set<string>();
  for (const name of personNames(person)) keys.add(joinKey(name)).add(normName(name));
  for (const part of person.parts) if (/^[hm]:/.test(part)) keys.add(normName(part.slice(2)));
  keys.delete('');
  return keys;
}

/**
 * A one-word name that is plainly an alias, not a bare first name: all lower case ("swyx"), run
 * together in camel case ("ThePrimeagen") or with digits. A show's resolver names such hosts.
 */
export const aliasName = (name: string) => {
  const trimmed = name.trim();
  return (
    tokens(trimmed).length === 1 &&
    normName(trimmed).length >= 4 &&
    !/\s/.test(trimmed) &&
    (/^[a-z0-9_.]+$/.test(trimmed) || /[a-z][A-Z]/.test(trimmed) || /\d/.test(trimmed))
  );
};
/** The handles a name run together is usually spelled as. */
const HANDLE_FORMS = (name: string) => [
  name,
  `real${name}`,
  `the${name}`,
  `its${name}`,
  ...['tweets', 'gram', 'official', 'ig', 'hq', 'tv', 'yt', 'pod', 'x'].map((end) => name + end),
];
/** Generic words extraction sometimes takes for a person ("the author"). */
const NOT_PEOPLE = new Set([
  'theauthor',
  'author',
  'thehost',
  'thehosts',
  'host',
  'theguest',
  'guest',
  'thenarrator',
  'narrator',
  'thewriter',
  'thespeaker',
  'speaker',
  'unknown',
  'anonymous',
]);
export const notAPerson = (name: string) => NOT_PEOPLE.has(normName(name));

/** Whether a social handle plausibly belongs to someone with this name. */
export function handleMatches(handle: string, name: string) {
  const h = handle.toLowerCase().replace(/[^a-z0-9]/g, '');
  const parts = tokens(name);
  if (!h || !parts.length) return false;
  if (h.includes(parts.join('')) || parts.includes(h)) return true;
  // A surname at either end ("friedberg", "realfriedberg"); a first name only on its own, since
  // co-hosts often share one.
  const last = parts[parts.length - 1];
  return parts.length > 1 && last.length >= 4 && (h.startsWith(last) || h.endsWith(last));
}

const RESERVED = new Set([
  'home',
  'share',
  'intent',
  'search',
  'hashtag',
  'i',
  'explore',
  'p',
  'reel',
  'reels',
  'stories',
  'tv',
  'company',
  'school',
  'login',
  'signup',
  'settings',
  'about',
]);
/**
 * Sites that are never a Mastodon instance or someone's own blog: big platforms whose `/@name`
 * pages are channels or profiles of their own.
 */
const NOT_OWN_SITES = [
  'x.com',
  'twitter.com',
  'instagram.com',
  'threads.net',
  'threads.com',
  'linkedin.com',
  'tiktok.com',
  'youtube.com',
  'youtu.be',
  'bsky.app',
  'facebook.com',
  'medium.com',
  'github.com',
  'spotify.com',
  'apple.com',
  'wikipedia.org',
  'wikidata.org',
  'reddit.com',
  'google.com',
  'amazon.com',
  'patreon.com',
  'linktr.ee',
];
const ownSite = (host: string) =>
  !NOT_OWN_SITES.some((site) => host === site || host.endsWith(`.${site}`)) &&
  /^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(host) &&
  !/^\d+(\.\d+){3}$/.test(host);
/** A Bluesky handle: a domain name (`name.bsky.social` or their own domain). */
const BLUESKY_HANDLE =
  /^(?=.{3,253}$)[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/;

/**
 * The profile a URL points at, if it is a profile page (not a post, company page or search).
 * Mastodon profiles (`https://<instance>/@user`) and blogs (any site's home) look like too many
 * other things to be read from show notes: they are parsed only when `claimed` says that is what
 * the URL is meant to be (the web lookup names the platform of each profile it reports).
 */
export function socialProfile(raw: string, claimed?: SocialPlatform): Social | null {
  let url: URL;
  try {
    url = new URL(raw.trim());
  } catch {
    return null;
  }
  const host = url.hostname.toLowerCase().replace(/^(www\.|m\.|mobile\.)/, '');
  const path = url.pathname.split('/').filter(Boolean);
  const clean = (value: string | undefined) =>
    value && /^@?[A-Za-z0-9_.]{2,30}$/.test(value) ? value.replace(/^@/, '') : null;
  const make = (platform: SocialPlatform, handle: string | null, href: (h: string) => string) =>
    handle && !RESERVED.has(handle.toLowerCase())
      ? { platform, handle: handle.toLowerCase(), url: href(handle), source: 'notes' as const }
      : null;
  if (host === 'x.com' || host === 'twitter.com') {
    if (path.length !== 1) return null;
    return make('x', clean(path[0]), (h) => `https://x.com/${h}`);
  }
  if (host === 'instagram.com') {
    if (path.length !== 1) return null;
    return make('instagram', clean(path[0]), (h) => `https://www.instagram.com/${h}`);
  }
  if (host === 'threads.net' || host === 'threads.com') {
    if (path.length !== 1 || !path[0].startsWith('@')) return null;
    return make('threads', clean(path[0]), (h) => `https://www.threads.com/@${h}`);
  }
  if (host === 'linkedin.com') {
    if (path.length !== 2 || path[0] !== 'in') return null;
    const handle = /^[A-Za-z0-9-]{3,60}$/.test(path[1]) ? path[1] : null;
    return make('linkedin', handle, (h) => `https://www.linkedin.com/in/${h}`);
  }
  if (host === 'tiktok.com') {
    if (path.length !== 1 || !path[0].startsWith('@')) return null;
    return make('tiktok', clean(path[0]), (h) => `https://www.tiktok.com/@${h}`);
  }
  if (host === 'bsky.app') {
    if (path.length !== 2 || path[0] !== 'profile') return null;
    const handle = path[1].toLowerCase().replace(/^@/, '');
    if (!BLUESKY_HANDLE.test(handle)) return null;
    return { platform: 'bluesky', handle, url: socialUrl('bluesky', handle), source: 'notes' };
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
  if (claimed === 'mastodon') {
    if (path.length !== 1 || !ownSite(host)) return null;
    const user = /^@([A-Za-z0-9_]{1,30})$/.exec(path[0])?.[1];
    if (!user) return null;
    const handle = `${user.toLowerCase()}@${host}`;
    return { platform: 'mastodon', handle, url: socialUrl('mastodon', handle), source: 'notes' };
  }
  if (claimed === 'blog') {
    // A site's home, or a blog's home under one path segment or two ("/blog", "/en/blog").
    if (path.length > 2 || url.search || !ownSite(host)) return null;
    if (path.some((segment) => !/^[A-Za-z0-9._~-]{1,60}$/.test(segment) || segment.startsWith('@')))
      return null;
    const handle = [host, ...path].join('/').toLowerCase();
    return { platform: 'blog', handle, url: socialUrl('blog', handle), source: 'notes' };
  }
  return null;
}

const URL_IN_TEXT = /https?:\/\/[^\s<>"')\]]+/g;
function sampleProfiles(sample: CreatorSample) {
  const found = new Map<string, Social>();
  const urls = [...(sample.links ?? []), ...(sample.description?.match(URL_IN_TEXT) ?? [])];
  for (const url of urls) {
    const profile = socialProfile(url.replace(/[.,;:!?]+$/, ''));
    if (profile) found.set(`${profile.platform}:${profile.handle}`, profile);
  }
  return [...found.values()];
}

/** Profile links most of a creator's recent items carry: theirs, not a guest's. */
export function ownProfiles(creator: CreatorInput) {
  const counts = new Map<string, { social: Social; n: number }>();
  for (const sample of creator.samples)
    for (const social of sampleProfiles(sample)) {
      const key = `${social.platform}:${social.handle}`;
      const entry = counts.get(key) ?? { social, n: 0 };
      entry.n++;
      counts.set(key, entry);
    }
  const n = creator.samples.length;
  const own = [...counts.values()]
    .filter(
      ({ social, n: seen }) =>
        (seen >= 2 && seen >= n / 2) || (n <= 2 && handleMatches(social.handle, creator.name))
    )
    .map(({ social }) => social);
  // An X account is its own profile.
  const account = creator.url ? socialProfile(creator.url) : null;
  if (account && creator.platform === 'x') own.unshift({ ...account, source: 'account' as const });
  return dedupe(own);
}
function dedupe(socials: Social[]) {
  const seen = new Set<string>();
  return socials.filter((social) => {
    const key = `${social.platform}:${social.handle}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

/** People the creator's recent items keep naming: a show's hosts. */
export function hostsOf(creator: CreatorInput) {
  const n = creator.samples.length;
  if (n < 3) return [];
  const counts = new Map<string, { names: Map<string, number>; n: number }>();
  for (const sample of creator.samples) {
    const seen = new Set<string>();
    for (const entity of sample.entities ?? []) {
      if (entity.kind.toLowerCase() !== 'person') continue;
      const key = normName(entity.name);
      if (key.length < 3 || seen.has(key)) continue;
      seen.add(key);
      const entry = counts.get(key) ?? { names: new Map(), n: 0 };
      entry.n++;
      entry.names.set(entity.name, (entry.names.get(entity.name) ?? 0) + 1);
      counts.set(key, entry);
    }
  }
  const creatorKey = normName(creator.name);
  return [...counts.entries()]
    .filter(([key, entry]) => entry.n >= Math.max(3, Math.ceil(n * 0.6)) && key !== creatorKey)
    .map(([key, entry]) => ({ key, name: bestName([...entry.names.entries()]) }))
    .filter((host) => fullName(host.name))
    .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
}
/** The most used spelling, preferring one with a space ("David Sacks" over "DavidSacks"). */
function bestName(names: [string, number][]) {
  return names.sort(
    (a, b) =>
      Number(b[0].includes(' ')) - Number(a[0].includes(' ')) ||
      b[1] - a[1] ||
      (a[0] < b[0] ? -1 : 1)
  )[0][0];
}

type Part = {
  key: string;
  name: string;
  /** Host parts name people; creator parts are a channel or account standing for a person. */
  host: boolean;
  image: string | null;
  /** How surely `image` shows them: see `PICTURE`. */
  picture: number;
  makes: { creator: string; role: 'maker' | 'host' }[];
  links: Social[];
  following: boolean;
  total: number;
  latestAt: string | null;
  kind: CreatorKind;
  /** A mention part: saves that name them. */
  mention?: Mention;
};

/**
 * How surely a part's picture shows the person, best first: their own channel or account picture,
 * then a photo of them found on the web, then the picture of a channel we only guess is theirs,
 * then a show's artwork lent to its one host. A person's picture is their best part's, so a show
 * logo never covers their own face from another source.
 */
const PICTURE = { own: 4, photo: 3, unresolved: 2, show: 1, none: 0 } as const;

/** The people behind the owner's creators, with the owner's corrections applied. */
export function derivePeople(
  creators: CreatorFacts[],
  input: PersonEdits = emptyEdits(),
  mentions: Mention[] = []
) {
  return derivePeopleAndHidden(creators, input, mentions).people;
}

/**
 * `derivePeople`, and the names of the people the owner hid (every name their parts go by, such
 * as a resolved channel's real owner), so what is recorded under those names can be left out too.
 */
export function derivePeopleAndHidden(
  creators: CreatorFacts[],
  input: PersonEdits = emptyEdits(),
  mentions: Mention[] = []
) {
  const edits = { ...input, merges: [...input.merges], splits: [...input.splits] };
  const parts = new Map<string, Part>();
  const byCreator = new Map(creators.map((creator) => [creator.name, creator]));
  const addPart = (part: Part) => {
    const existing = parts.get(part.key);
    if (!existing) return parts.set(part.key, part);
    if (TITLED.test(existing.name) && !TITLED.test(part.name)) existing.name = part.name;
    existing.makes.push(...part.makes);
    existing.links = dedupe([...existing.links, ...part.links]);
    existing.following ||= part.following;
    existing.total += part.total;
    existing.latestAt = later(existing.latestAt, part.latestAt);
    if (part.picture > existing.picture) {
      existing.image = part.image;
      existing.picture = part.picture;
    }
  };
  for (const creator of creators) {
    const own = creator.own;
    const resolved = creator.resolution;
    if (resolved) {
      // Resolved: only the real people named for it; a brand with nobody named adds no one.
      // Full names, and one-word aliases ("swyx", "ThePrimeagen") the resolver named.
      const named = resolved.people.filter(
        (person) => fullName(person.name) || aliasName(person.name)
      );
      if (resolved.kind === 'person') {
        const self = named.find((person) => person.role === 'owner') ?? named[0];
        if (self)
          addPart({
            key: `c:${normName(creator.name) || creator.name}`,
            name: self.name,
            host: false,
            // Their own channel or account picture is them; a photo from the web fills a gap.
            image: creator.image ?? self.photo ?? null,
            picture: creator.image ? PICTURE.own : self.photo ? PICTURE.photo : PICTURE.none,
            makes: [{ creator: creator.name, role: 'maker' }],
            links: dedupe([...own, ...(self.socials ?? [])]),
            following: creator.following,
            total: creator.total,
            latestAt: creator.latestAt,
            kind: creator.kind ?? 'account',
          });
        continue;
      }
      for (const person of named)
        addPart({
          key: `h:${normName(person.name)}`,
          name: person.name,
          host: true,
          // A host's own photo beats show artwork; a show with one host otherwise lends its own.
          image: person.photo ?? (named.length === 1 ? creator.image : null),
          picture: person.photo
            ? PICTURE.photo
            : named.length === 1 && creator.image
              ? PICTURE.show
              : PICTURE.none,
          makes: [
            {
              creator: creator.name,
              role: person.role === 'owner' || person.role === 'author' ? 'maker' : 'host',
            },
          ],
          links: dedupe([
            ...own.filter((social) => handleMatches(social.handle, person.name)),
            ...(person.socials ?? []),
          ]),
          following: creator.following,
          total: creator.total,
          latestAt: creator.latestAt,
          kind: null,
        });
      continue;
    }
    const hosts = creator.hosts;
    if (!hosts.length) {
      addPart({
        key: `c:${normName(creator.name) || creator.name}`,
        name: creator.name,
        host: false,
        image: creator.image,
        picture: creator.image ? PICTURE.unresolved : PICTURE.none,
        makes: [{ creator: creator.name, role: 'maker' }],
        links: own,
        following: creator.following,
        total: creator.total,
        latestAt: creator.latestAt,
        kind: creator.kind,
      });
      continue;
    }
    for (const host of hosts)
      addPart({
        key: `h:${host.key}`,
        name: host.name,
        host: true,
        // A show with one host: its picture is usually theirs.
        image: hosts.length === 1 ? creator.image : null,
        picture: hosts.length === 1 && creator.image ? PICTURE.show : PICTURE.none,
        makes: [{ creator: creator.name, role: 'host' }],
        links: own.filter((social) => handleMatches(social.handle, host.name)),
        following: creator.following,
        total: creator.total,
        latestAt: creator.latestAt,
        kind: null,
      });
  }

  // People named on saves: a part `m:<name>` each, which joins whoever has the same full name.
  for (const mention of mentions)
    addPart({
      key: `m:${normName(mention.name)}`,
      name: mention.name,
      host: false,
      image: null,
      picture: PICTURE.none,
      makes: [],
      links: [],
      following: false,
      total: 0,
      latestAt: mention.latestAt,
      kind: null,
      mention,
    });

  // The owner's last word on each person and creator wins.
  const latest = new Map<string, PersonEdits['creators'][number]>();
  for (const edit of edits.creators) latest.set(`${edit.key}\n${edit.creator}`, edit);
  const creatorEdits = [...latest.values()];
  // Owner links: a creator added to someone becomes theirs as a host when it is not a person.
  for (const edit of creatorEdits) {
    if (edit.action !== 'add' || !parts.has(edit.key)) continue;
    const creatorKey = `c:${normName(edit.creator) || edit.creator}`;
    if (parts.has(creatorKey)) edits.merges.push([edit.key, creatorKey]);
    else {
      const part = parts.get(edit.key)!;
      const creator = byCreator.get(edit.creator);
      if (!creator || part.makes.some((make) => make.creator === edit.creator)) continue;
      part.makes.push({ creator: edit.creator, role: 'host' });
      part.following ||= creator.following;
      part.total += creator.total;
      part.latestAt = later(part.latestAt, creator.latestAt);
    }
  }
  for (const edit of creatorEdits) {
    if (edit.action !== 'remove' || !parts.has(edit.key)) continue;
    const creatorKey = `c:${normName(edit.creator) || edit.creator}`;
    if (creatorKey !== edit.key && parts.has(creatorKey)) edits.splits.push([edit.key, creatorKey]);
    const part = parts.get(edit.key)!;
    const creator = byCreator.get(edit.creator);
    if (part.host && part.makes.some((make) => make.creator === edit.creator)) {
      part.makes = part.makes.filter((make) => make.creator !== edit.creator);
      if (creator) part.total = Math.max(0, part.total - creator.total);
      part.following = part.makes.some((make) => byCreator.get(make.creator)?.following);
    }
  }

  // Union: owner merges first, then same name or same account, never across an owner split.
  const parent = new Map([...parts.keys()].map((key) => [key, key]));
  const find = (key: string): string => {
    let root = key;
    while (parent.get(root) !== root) root = parent.get(root)!;
    parent.set(key, root);
    return root;
  };
  const members = (root: string) => [...parts.keys()].filter((key) => find(key) === root);
  const split = new Set(edits.splits.map(([a, b]) => [a, b].sort().join('|')));
  const blocked = (a: string, b: string) => {
    const left = members(find(a));
    const right = members(find(b));
    return left.some((x) => right.some((y) => split.has([x, y].sort().join('|'))));
  };
  const union = (a: string, b: string, forced: boolean) => {
    if (!parts.has(a) || !parts.has(b)) return;
    const ra = find(a);
    const rb = find(b);
    if (ra === rb || (!forced && blocked(a, b))) return;
    parent.set(rb, ra);
  };
  for (const [a, b] of edits.merges) union(a, b, true);
  const byName = new Map<string, string>();
  const byAccount = new Map<string, string>();
  for (const part of parts.values()) {
    // Only full names (or plain aliases) join: two shows whose host is just "Ben" are not the
    // same Ben. Middle initials and quoted nicknames are set aside (`joinKey`); an alias joins
    // the same letters spelled as words ("ThePrimeagen", "The Primeagen").
    const name = aliasName(part.name) ? normName(part.name) : joinKey(part.name);
    if (fullName(part.name) || aliasName(part.name)) {
      if (byName.has(name)) union(byName.get(name)!, part.key, false);
      else byName.set(name, part.key);
      const plain = normName(part.name);
      if (plain !== name && byName.has(plain)) union(byName.get(plain)!, part.key, false);
    }
    for (const social of part.links) {
      const account = `${social.platform}:${social.handle}`;
      if (byAccount.has(account)) union(byAccount.get(account)!, part.key, false);
      else byAccount.set(account, part.key);
    }
  }
  // A name on saves that is really someone's handle ("Chris Willx" for @chriswillx, "Lil Dicky"
  // for @lildickytweets) is them: the handle is the name run together, give or take a usual
  // handle word ("real…", "…tweets", "…official"), never just any longer name.
  const handles = new Map<string, string>();
  for (const part of parts.values())
    if (!part.mention)
      for (const social of part.links) {
        const handle = social.handle.toLowerCase().replace(/[^a-z0-9]/g, '');
        if (handle.length >= 6 && !handles.has(handle)) handles.set(handle, part.key);
      }
  for (const part of parts.values()) {
    if (!part.mention) continue;
    const name = normName(part.name);
    if (name.length < 6) continue;
    const key = HANDLE_FORMS(name)
      .map((form) => handles.get(form))
      .find(Boolean);
    if (key) union(key, part.key, false);
  }

  const groups = new Map<string, Part[]>();
  for (const part of parts.values()) {
    const root = find(part.key);
    groups.set(root, [...(groups.get(root) ?? []), part]);
  }
  const people: Person[] = [];
  const hidden: string[] = [];
  for (const group of groups.values()) {
    // The part that names the person: a host (a named person), else a channel or account, else
    // the creator with the most items.
    const rank = (part: Part) =>
      (part.host ? 4 : 0) +
      (part.kind === 'channel' || part.kind === 'account' ? 2 : 0) -
      (TITLED.test(part.name) ? 3 : 0) -
      // A mention names someone only when nothing they make does, so their id stays put.
      (part.mention ? 10 : 0);
    group.sort((a, b) => rank(b) - rank(a) || b.total - a.total || (a.key < b.key ? -1 : 1));
    const lead = group[0];
    const edit = group.map((part) => edits.people.get(part.key)).find(Boolean);
    if (edit?.hidden) {
      hidden.push(...group.map((part) => part.name));
      continue;
    }
    let links = dedupe(group.flatMap((part) => part.links));
    const keys = new Set(group.map((part) => part.key));
    for (const change of edits.links)
      if (keys.has(change.key)) {
        links = links.filter(
          (social) => !(social.platform === change.platform && social.handle === change.handle)
        );
        if (change.action === 'add') {
          const url = socialUrl(change.platform, change.handle);
          links.push({ platform: change.platform, handle: change.handle, url, source: 'owner' });
        }
      }
    // Every spelling's saves, once each: a handle or alias can join a name saves also use.
    const spellings = group.flatMap((part) => (part.mention ? [part.mention] : []));
    const named = [...new Set(spellings.flatMap((m) => m.items))];
    const mention = spellings.length
      ? {
          items: named.slice(0, MENTION_ITEMS),
          // Saves named under two spellings count once where both lists show it.
          total:
            spellings.reduce((sum, m) => sum + m.total, 0) -
            (spellings.reduce((sum, m) => sum + m.items.length, 0) - named.length),
        }
      : undefined;
    const makes = new Map<string, 'maker' | 'host'>();
    for (const part of group)
      for (const make of part.makes)
        if (!makes.has(make.creator) || make.role === 'maker') makes.set(make.creator, make.role);
    people.push({
      key: lead.key,
      parts: group.map((part) => part.key).sort(),
      name: edit?.name || lead.name,
      // Their best picture from any part, not whichever part names them.
      image:
        group.reduce<Part | null>(
          (best, part) => (part.image && part.picture > (best?.picture ?? 0) ? part : best),
          null
        )?.image ?? null,
      makes: [...makes.entries()]
        .map(([creator, role]) => ({ creator, role }))
        .sort(
          (a, b) =>
            (byCreator.get(b.creator)?.total ?? 0) - (byCreator.get(a.creator)?.total ?? 0) ||
            (a.creator < b.creator ? -1 : 1)
        ),
      links,
      following: group.some((part) => part.following),
      total: group.reduce((sum, part) => sum + part.total, 0),
      latestAt: group.reduce<string | null>((at, part) => later(at, part.latestAt), null),
      mentionedIn: mention?.items ?? [],
      mentioned: mention?.total ?? 0,
      names: [...new Set(group.map((part) => part.name))],
    });
    // Someone only named on saves counts those saves.
    if (!makes.size) people[people.length - 1].total = mention?.total ?? 0;
  }
  return {
    people: people.filter((person) => person.makes.length > 0 || person.mentioned > 0),
    hidden: [...new Set(hidden)],
  };
}

export function socialUrl(platform: SocialPlatform, handle: string) {
  switch (platform) {
    case 'x':
      return `https://x.com/${handle}`;
    case 'instagram':
      return `https://www.instagram.com/${handle}`;
    case 'threads':
      return `https://www.threads.com/@${handle}`;
    case 'linkedin':
      return `https://www.linkedin.com/in/${handle}`;
    case 'tiktok':
      return `https://www.tiktok.com/@${handle}`;
    case 'bluesky':
      return `https://bsky.app/profile/${handle}`;
    case 'mastodon': {
      // `user@instance`.
      const [user, instance] = handle.split('@');
      return `https://${instance}/@${user}`;
    }
    case 'blog':
      return `https://${handle}`;
  }
}

/** Likely duplicates of a person among the others: the same name once titles and order are set aside. */
export function sameNameSuggestions(person: Person, people: Person[], splits: [string, string][]) {
  const split = new Set(splits.map(([a, b]) => [a, b].sort().join('|')));
  const mine = new Set(tokens(person.name));
  return people.filter((other) => {
    if (other.key === person.key) return false;
    if (person.parts.some((a) => other.parts.some((b) => split.has([a, b].sort().join('|')))))
      return false;
    const theirs = tokens(other.name);
    if (theirs.length < 2 || mine.size < 2) return false;
    const shared = theirs.filter((token) => mine.has(token));
    const own = tokens(person.name);
    // A nickname or a middle name: "Jen Tuohy" and "Jennifer Pattison Tuohy".
    const nickname =
      own.at(-1) === theirs.at(-1) && (own.at(-1)?.length ?? 0) >= 4 && own[0][0] === theirs[0][0];
    return (
      shared.length >= 2 ||
      (shared.length === 1 && normName(other.name) === normName(person.name)) ||
      nickname
    );
  });
}
