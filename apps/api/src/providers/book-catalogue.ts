import { appleBookUrl, workUrl, type CatalogueLink } from '../book-links';
import type { ContributionInput } from '../enrichment';
import { fetchPublic, ProviderError } from '../remote';
import type { Extraction } from './web';

/**
 * Book catalogues, both public and without a key: Apple Books' search first (its covers are the
 * publishers' own), then Open Library, which knows older and out-of-print books.
 */
export interface CatalogueBook {
  /** `apple:{id}` or `openlibrary:{work}` */
  id: string;
  title: string;
  author: string;
  cover: string | null;
  /** The book's page there, which is what a save of it links to. */
  url: string;
  publishedAt: string | null;
  description: string | null;
}

/** Letters and digits only, without case or accents. */
export const bookWords = (value: string) =>
  value
    .normalize('NFKD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/['’]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
/** A title without its subtitle, edition or series. */
const shortTitle = (title: string) =>
  bookWords(title.replace(/\s*(?:[:([]|\s[-–—]\s).*$/s, '')) || bookWords(title);
const people = (author: string) =>
  author
    .split(/,|;|&|\band\b/)
    .map(bookWords)
    .filter(Boolean);

/**
 * Whether two descriptions are of one book, whatever the edition: the same title before any
 * subtitle, and an author in common by surname when both name one.
 */
export function sameBook(
  a: { title: string; author?: string | null },
  b: { title: string; author?: string | null }
) {
  if (shortTitle(a.title) !== shortTitle(b.title)) return false;
  const [mine, theirs] = [people(a.author ?? ''), people(b.author ?? '')];
  if (!mine.length || !theirs.length) return true;
  const surname = (name: string) => name.split(' ').at(-1);
  return mine.some((name) => theirs.some((other) => surname(name) === surname(other)));
}

const text = (value: unknown) =>
  typeof value === 'string' && value.trim() ? value.trim() : undefined;
const plain = (value: unknown) =>
  text(value)
    ?.replace(/<br\s*\/?>|<\/p>/gi, '\n')
    .replace(/<[^>]+>/g, '')
    .replace(/&#(\d+);/g, (_, code: string) => String.fromCodePoint(Number(code)))
    .replace(/&quot;/g, '"')
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/[ \t]+/g, ' ')
    .replace(/\n\s*\n+/g, '\n\n')
    .trim() || null;

async function json(url: string): Promise<Record<string, unknown>> {
  const response = await fetchPublic(url, { accept: 'application/json' });
  try {
    return JSON.parse(response.text) as Record<string, unknown>;
  } catch {
    throw new ProviderError('book_catalogue_unreadable', true);
  }
}

// MARK: Apple Books

function appleBook(entry: Record<string, unknown>): CatalogueBook | undefined {
  const title = text(entry.trackName);
  const author = text(entry.artistName);
  const id = Number(entry.trackId);
  if (entry.kind !== 'ebook' || !title || !author || !Number.isSafeInteger(id)) return undefined;
  return {
    id: `apple:${id}`,
    title,
    author: author.replace(/\s*&\s*/g, ', '),
    cover: text(entry.artworkUrl100)?.replace(/\/\d+x\d+(bb)?(\.\w+)$/, '/600x600bb$2') ?? null,
    url: appleBookUrl(id),
    publishedAt: text(entry.releaseDate) ?? null,
    description: plain(entry.description),
  };
}
async function apple(path: string, query: Record<string, string>) {
  const found = await json(
    `https://itunes.apple.com/${path}?${new URLSearchParams({ country: 'US', ...query })}`
  );
  return (Array.isArray(found.results) ? found.results : [])
    .map((entry) => appleBook(entry as Record<string, unknown>))
    .filter((book) => !!book);
}

// MARK: Open Library

function libraryBook(entry: Record<string, unknown>): CatalogueBook | undefined {
  const work = text(entry.key)?.match(/OL\d+W$/)?.[0];
  const title = text(entry.title);
  const authors = Array.isArray(entry.author_name) ? entry.author_name.filter(text) : [];
  if (!work || !title || !authors.length) return undefined;
  const year = Number(entry.first_publish_year);
  return {
    id: `openlibrary:${work}`,
    title,
    author: authors.slice(0, 4).join(', '),
    cover:
      Number(entry.cover_i) > 0
        ? `https://covers.openlibrary.org/b/id/${Number(entry.cover_i)}-L.jpg`
        : null,
    url: workUrl(work),
    publishedAt: year > 1000 && year < 3000 ? `${year}-01-01T00:00:00.000Z` : null,
    description: null,
  };
}
async function openLibrary(query: Record<string, string>) {
  const found = await json(
    `https://openlibrary.org/search.json?${new URLSearchParams({
      ...query,
      limit: '10',
      fields: 'key,title,author_name,cover_i,first_publish_year',
    })}`
  );
  return (Array.isArray(found.docs) ? found.docs : [])
    .map((entry) => libraryBook(entry as Record<string, unknown>))
    .filter((book) => !!book);
}

// MARK: Asking them

/** Asks each in turn until one has an answer; an outage of one is not a "no". */
async function firstAnswer(asks: (() => Promise<CatalogueBook[]>)[]) {
  let failure: unknown;
  for (const ask of asks) {
    try {
      const books = await ask();
      if (books.length) return books;
    } catch (error) {
      failure = error;
    }
  }
  if (failure) throw failure;
  return [];
}

/** Several editions of one book are one answer. */
function distinct(books: CatalogueBook[]) {
  return books.filter((book, index) => books.findIndex((other) => sameBook(book, other)) === index);
}

/** "Summary of …", "Workbook for …": someone else's digest of a book, not the book. */
const isDigest = (book: CatalogueBook) =>
  /^(?:an? )?(?:summary|analysis|study guide|workbook)(?: and \w+)? (?:of|for|to)\b/.test(
    bookWords(book.title)
  );

export async function searchCatalogue(query: string) {
  const books = distinct(
    await firstAnswer([
      () => apple('search', { media: 'ebook', entity: 'ebook', term: query, limit: '20' }),
      () => openLibrary({ q: query }),
    ])
  );
  // Shops sell digests under the name of the book, so they go below the books themselves.
  return [...books.filter((book) => !isDigest(book)), ...books.filter(isDigest)];
}
/** One book by the title and author something gave it, or nothing when neither has that book. */
export async function findBook(wanted: { title: string; author?: string }) {
  const matching = (books: CatalogueBook[]) => books.filter((book) => sameBook(book, wanted));
  const term = [wanted.title, wanted.author].filter(Boolean).join(' ');
  const [found] = await firstAnswer([
    async () =>
      matching(await apple('search', { media: 'ebook', entity: 'ebook', term, limit: '10' })),
    async () =>
      matching(
        await openLibrary({
          title: wanted.title,
          ...(wanted.author ? { author: wanted.author } : {}),
        })
      ),
  ]);
  return found;
}

/** ISBN-10 (which a printed book's ASIN is) as ISBN-13. */
export function isbn13(isbn10: string) {
  if (!/^\d{9}[\dX]$/.test(isbn10)) return undefined;
  const digits = `978${isbn10.slice(0, 9)}`;
  const sum = [...digits].reduce(
    (total, digit, index) => total + Number(digit) * (index % 2 ? 3 : 1),
    0
  );
  return digits + ((10 - (sum % 10)) % 10);
}
/** The book an Amazon product is, for when Amazon does not answer. */
export async function bookByAsin(asin: string) {
  const isbn = isbn13(asin);
  const [found] = await firstAnswer(
    isbn
      ? [() => apple('lookup', { isbn }), () => openLibrary({ q: `isbn:${isbn}` })]
      : [() => openLibrary({ q: `id_amazon:${asin}` })]
  );
  return found;
}

// MARK: Their own links

export function catalogueContributions(book: CatalogueBook): ContributionInput[] {
  const provenance = { sourceUrl: book.url, method: 'book-catalogue', inputContributionIds: [] };
  const values: [ContributionInput['field'], unknown][] = [
    ['type', 'book'],
    ['title', book.title],
    ['creator', book.author],
    ['thumbnail', book.cover],
    ['description', book.description],
    ['publishedAt', book.publishedAt],
  ];
  return values
    .filter(([, value]) => !!value)
    .map(([field, value]) => ({ field, value, category: 'source', provenance }));
}
export async function extractCatalogueLink(link: CatalogueLink): Promise<Extraction | undefined> {
  const [book] = link.appleId
    ? await apple('lookup', { id: link.appleId })
    : await openLibrary({ q: `key:/works/${link.work}` });
  return (
    book && {
      resolvedUrl: link.url,
      contributions: catalogueContributions(book),
      components: [{ component: 'metadata', status: 'available' }],
      feedUrls: [],
    }
  );
}
