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

/**
 * Whether the page at `url` is on this person's own site. `strict` leaves out what is only telling
 * of someone the page already names: a surname, an initial or a handle in the address.
 */
export function ownsSite(
  person: Pick<Author, 'name' | 'names' | 'links'>,
  url: string,
  siteName?: string,
  strict = false
) {
  const page = address(url);
  if (!page) return false;
  const names = [person.name, ...(person.names ?? [])];
  // Their own blog, or the domain they go by on Bluesky.
  for (const link of person.links) {
    if (link.platform !== 'blog' && link.platform !== 'bluesky') continue;
    const own = address(link.platform === 'blog' ? link.url : `https://${link.handle}`);
    if (!own || SHARED_HOSTS.includes(own.host) || !under(page.host, own.host)) continue;
    if (!own.path || page.path === own.path || page.path.startsWith(`${own.path}/`)) return true;
  }
  if (siteName && names.some((name) => namedAfter(siteName, name))) return true;
  const labels = labelsOf(page);
  const forms = new Set<string>();
  for (const name of names) {
    if (!fullName(name)) continue;
    forms.add(normName(name)).add(joinKey(name));
    if (strict) continue;
    const words = name.split(/\s+/).map(normName).filter(Boolean);
    const last = words[words.length - 1];
    // "ronacher.eu"; and "ghuntley.com", an initial and the surname.
    if (last.length >= 5) forms.add(last);
    if (last.length >= 4) forms.add(words[0][0] + last);
  }
  for (const link of strict ? [] : person.links) {
    const handle = squash(link.handle);
    if (link.platform !== 'blog' && handle.length >= 5) forms.add(handle);
  }
  return labels.some((label) => forms.has(label));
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

/** What a site calls itself: as stored with the item, else as its page's JSON-LD says. */
export function siteNameOf(source: unknown, structuredData: unknown): string | undefined {
  const stored = nameOf(objectOf(source)?.name);
  // A source stored without a name of its own has its host for one.
  if (stored && !/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/.test(stored)) return stored;
  const article = articleOf(structuredData);
  return nameOf(article?.publisher) ?? nameOf(article?.isPartOf);
}

/** Whether the item's creator picture is the author's photo, as the page states it, not an icon. */
function isAuthorPhoto(image: string, structuredData: unknown) {
  return list(articleOf(structuredData)?.author).some((author) =>
    list(objectOf(author)?.image).some((value) => {
      const picture = objectOf(value);
      return [value, picture?.url, picture?.contentUrl].includes(image);
    })
  );
}

/** The byline of an item, from the people an owner's library knows. */
export function bylineOf<P extends Author>(content: Json, people: P[]): Byline<P> | null {
  if (typeof content.url !== 'string' || !WRITTEN.has(String(content.type))) return null;
  const url = content.url;
  const page = address(url);
  if (!page) return null;
  const siteName = siteNameOf(content.source, content.structuredData);
  const creator = creatorNameOf(content.creator);
  if (!creator) {
    // The page names nobody: someone whose own site it is wrote it.
    const owners = people.filter((person) => ownsSite(person, url, siteName, true));
    return owners.length === 1 ? { kind: 'person', person: owners[0] } : null;
  }
  const named = new Set([creator, ...jointAuthors(creator)].map(joinKey));
  const names = (person: P) => [person.name, ...(person.names ?? [])].map(joinKey);
  const isNamed = (person: P) => names(person).some((name) => named.has(name));
  const authors = people.filter(
    (person) => person.makes.some((make) => make.creator === creator) || isNamed(person)
  );
  const owners = authors.filter((person) => ownsSite(person, url, siteName));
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
    image: image && !isAuthorPhoto(image, content.structuredData) ? image : null,
  };
}
