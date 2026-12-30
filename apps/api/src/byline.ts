import { creatorNameOf, jointAuthors } from './authors';
import { fullName, joinKey, normName, notAPerson, type Person } from './people-derive';

/**
 * Who a written piece is shown as being by, under its title (docs/people.md, "Under the title"): the
 * person when it is on their own site, or the site when they wrote it for someone else's. Pure.
 *
 * It errs towards the site: a person is only shown when something says the site is theirs. Where
 * nothing better is known than the stored creator line, there is no byline and that line stands.
 */
export type Byline<P = Person> =
  | { kind: 'person'; person: P }
  | { kind: 'site'; name: string; image: string | null };

type Author = Pick<Person, 'name' | 'names' | 'links' | 'makes'>;

const WRITTEN = new Set(['article', 'newsletter_issue']);
export const isWritten = (type: unknown) => WRITTEN.has(String(type));
/**
 * Hosts where the address says nothing about who publishes a piece: anyone has a page there. A
 * person's own page is still theirs, but the host is never shown as a publication.
 */
const SHARED_HOSTS = [
  'substack.com',
  'medium.com',
  'blogspot.com',
  'wordpress.com',
  'tumblr.com',
  'ghost.io',
  'github.io',
  'github.com',
  'gitlab.io',
  'netlify.app',
  'vercel.app',
  'pages.dev',
  'bearblog.dev',
  'notion.site',
  'write.as',
  'dev.to',
  'reddit.com',
  'x.com',
  'twitter.com',
  'linkedin.com',
  'facebook.com',
];

const under = (host: string, domain: string) => host === domain || host.endsWith(`.${domain}`);
const squash = (value: string) => value.toLowerCase().replace(/[^a-z0-9]/g, '');

function address(raw: string) {
  try {
    const url = new URL(raw);
    if (!['http:', 'https:'].includes(url.protocol)) return undefined;
    return {
      host: url.hostname.toLowerCase().replace(/^(?:www|m|mobile)\./, ''),
      path: url.pathname.toLowerCase().replace(/\/+$/, ''),
    };
  } catch {
    return undefined;
  }
}

/**
 * The words of an address a person's name could be in: its host's labels but the last, and on a
 * shared host the first part of its path ("medium.com/@jane").
 */
function labelsOf({ host, path }: { host: string; path: string }) {
  const shared = SHARED_HOSTS.find((domain) => under(host, domain));
  const labels = shared
    ? [...host.slice(0, -shared.length).split('.'), path.split('/')[1] ?? '']
    : host.split('.').slice(0, -1);
  return labels.map(squash).filter(Boolean);
}

/** Whether a site is named after someone: "Armin Ronacher", "Boris Cherny's Blog". */
function namedAfter(siteName: string, name: string) {
  const site = normName(siteName);
  const own = normName(name);
  return (
    !!own &&
    fullName(name) &&
    site.startsWith(own) &&
    /^(?:s?(?:personal)?(?:blog|website|site|homepage|weblog|newsletter|notes)?)$/.test(
      site.slice(own.length)
    )
  );
}

type Owner = Pick<Author, 'name' | 'names' | 'links'>;
/** What says a site is someone's. `sure` leaves out what is only telling of someone already named. */
type Marks = { sites: { host: string; path: string }[]; sure: Set<string>; likely: Set<string> };
function marksOf(person: Owner): Marks {
  // Their own blog, or the domain they go by on Bluesky.
  const sites = person.links
    .filter((link) => link.platform === 'blog' || link.platform === 'bluesky')
    .map((link) => address(link.platform === 'blog' ? link.url : `https://${link.handle}`))
    .filter((own) => own !== undefined)
    .filter((own) => !SHARED_HOSTS.includes(own.host));
  const sure = new Set<string>();
  const likely = new Set<string>();
  for (const name of [person.name, ...(person.names ?? [])]) {
    if (!fullName(name)) continue;
    sure.add(normName(name)).add(joinKey(name));
    const words = name.split(/\s+/).map(normName).filter(Boolean);
    const last = words[words.length - 1];
    // "ronacher.eu"; and "ghuntley.com", an initial and the surname.
    if (last.length >= 5) likely.add(last);
    if (last.length >= 4) likely.add(words[0][0] + last);
  }
  for (const link of person.links) {
    const handle = squash(link.handle);
    if (link.platform !== 'blog' && handle.length >= 5) likely.add(handle);
  }
  return { sites, sure, likely };
}
/** Kept per person, since a page of cards asks about everyone for each. */
const marks = new WeakMap<Owner, Marks>();

/**
 * Whether the page at `url` is on this person's own site. `strict` leaves out what is only telling
 * of someone the page already names: a surname, an initial or a handle in the address.
 */
export const ownsSite = (person: Owner, url: string, siteName?: string, strict = false) =>
  ownersOf([person], url, siteName, strict).length > 0;

/** Those of these people whose own site the page at `url` is on. */
function ownersOf<P extends Owner>(people: P[], url: string, siteName?: string, strict = false) {
  const page = address(url);
  if (!page) return [];
  const labels = labelsOf(page);
  return people.filter((person) => {
    let own = marks.get(person);
    if (!own) marks.set(person, (own = marksOf(person)));
    const { sites, sure, likely } = own;
    return (
      sites.some(
        ({ host, path }) =>
          under(page.host, host) &&
          (!path || page.path === path || page.path.startsWith(`${path}/`))
      ) ||
      labels.some((label) => sure.has(label) || (!strict && likely.has(label))) ||
      (!!siteName &&
        [person.name, ...(person.names ?? [])].some((name) => namedAfter(siteName, name)))
    );
  });
}

type Json = Record<string, unknown>;
const objectOf = (value: unknown): Json | undefined =>
  value && typeof value === 'object' && !Array.isArray(value) ? (value as Json) : undefined;
const list = (value: unknown): unknown[] =>
  Array.isArray(value) ? value : value === undefined || value === null ? [] : [value];
const nameOf = (value: unknown) => {
  const name = typeof value === 'string' ? value : objectOf(value)?.name;
  return typeof name === 'string' && name.trim() && name.trim().length <= 80
    ? name.trim().replace(/\s+/g, ' ')
    : undefined;
};

/** The article a page's JSON-LD describes. */
function articleOf(structuredData: unknown) {
  const top = list(structuredData).flatMap((value) => [
    value,
    ...list(objectOf(value)?.['@graph']),
  ]);
  return top
    .map(objectOf)
    .find((value) =>
      list(value?.['@type']).some((type) => /^(?:\w*Article|BlogPosting)$/.test(String(type)))
    );
}

/** What a page's JSON-LD says of its site: what it calls itself, and its authors' photos. */
export type PageFacts = { siteName?: string; authorImages: string[] };
export function pageFactsOf(structuredData: unknown): PageFacts {
  const article = articleOf(structuredData);
  return {
    siteName: nameOf(article?.publisher) ?? nameOf(article?.isPartOf),
    authorImages: list(article?.author)
      .flatMap((author) => list(objectOf(author)?.image))
      .flatMap((value) => [value, objectOf(value)?.url, objectOf(value)?.contentUrl])
      .filter((value) => typeof value === 'string'),
  };
}

/** What a site calls itself: as stored with the item, else as its page says. */
export function siteNameOf(source: unknown, page: PageFacts): string | undefined {
  const stored = nameOf(objectOf(source)?.name);
  // A source stored without a name of its own has its host for one.
  return stored && !/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(stored) ? stored : page.siteName;
}

/** A person's names as people are joined; kept, since a page of cards asks for everyone's each time. */
const joinKeys = new WeakMap<Author, string[]>();
function joinKeysOf(person: Author) {
  const kept = joinKeys.get(person);
  if (kept) return kept;
  const keys = [person.name, ...(person.names ?? [])].map(joinKey);
  joinKeys.set(person, keys);
  return keys;
}

/** Whether a creator line names this person, by any of their names. */
export const isBy = (creator: string, person: Author) =>
  joinKeysOf(person).some((key) => key === joinKey(creator));

/** The known people behind a creator line, and whether the line itself names one of them. */
function authorsOf<P extends Author>(creator: string, people: P[]) {
  const named = new Set([creator, ...jointAuthors(creator)].map(joinKey));
  const isNamed = (person: P) => joinKeysOf(person).some((key) => named.has(key));
  const authors = people.filter(
    (person) => person.makes.some((make) => make.creator === creator) || isNamed(person)
  );
  return { authors, isNamed };
}

/** Whether an item without a byline could get one once its page says what its site is called. */
export function mayAsk(content: Json, people: Author[]) {
  const creator = creatorNameOf(content.creator);
  return !creator || authorsOf(creator, people).authors.length > 0;
}

/** The byline of an item, from the people an owner's library knows. */
export function bylineOf<P extends Author>(
  content: Json,
  people: P[],
  facts: PageFacts = pageFactsOf(content.structuredData)
): Byline<P> | null {
  if (typeof content.url !== 'string' || !isWritten(content.type)) return null;
  const url = content.url;
  const page = address(url);
  if (!page) return null;
  const siteName = siteNameOf(content.source, facts);
  const creator = creatorNameOf(content.creator);
  if (!creator) {
    // The page names nobody: someone whose own site it is wrote it.
    const owners = ownersOf(people, url, siteName, true);
    return owners.length === 1 ? { kind: 'person', person: owners[0] } : null;
  }
  const { authors, isNamed } = authorsOf(creator, people);
  const owners = ownersOf(authors, url, siteName);
  if (owners.length) {
    // One of several authors on their own site: the line names them all, and stands.
    return owners.length === 1 && jointAuthors(creator).length === 0
      ? { kind: 'person', person: owners[0] }
      : null;
  }
  // Only when the line names people: "Stratechery by Ben Thompson" is the publication already.
  const writes = authors.some(
    (person) => isNamed(person) && fullName(person.name) && !notAPerson(person.name)
  );
  if (!writes) return null;
  const shared = SHARED_HOSTS.some((domain) => under(page.host, domain));
  const name = siteName ?? (shared ? undefined : page.host);
  if (!name) return null;
  const image = typeof content.creatorImageUrl === 'string' ? content.creatorImageUrl : null;
  return {
    kind: 'site',
    name,
    image: image && !facts.authorImages.includes(image) ? image : null,
  };
}

/**
 * The picture beside the author's name in the reader, whose line keeps the writer even on someone
 * else's site: `avatar` (their X picture) first, then their People picture. That one can be the icon
 * of the site they wrote for, which is not shown as them. A creator line that is a publication
 * keeps the item's own picture, as under the title, and one naming several people has none.
 */
export function authorPictureOf<P extends Author & Pick<Person, 'image'>>(
  content: Json,
  people: P[],
  avatarOf: (person: P) => string | undefined,
  facts: PageFacts = pageFactsOf(content.structuredData)
): string | null {
  const creator = creatorNameOf(content.creator);
  if (!creator || jointAuthors(creator).length) return null;
  const stored = typeof content.creatorImageUrl === 'string' ? content.creatorImageUrl : null;
  const { authors, isNamed } = authorsOf(creator, people);
  const person = authors.find(isNamed);
  const avatar = person && avatarOf(person);
  if (avatar) return avatar;
  if (!person || !fullName(person.name) || notAPerson(person.name)) return stored;
  const theirs =
    !stored ||
    facts.authorImages.includes(stored) ||
    ownsSite(person, String(content.url), siteNameOf(content.source, facts));
  return !theirs && person.image?.endsWith(`\n${stored}`) ? null : person.image;
}
