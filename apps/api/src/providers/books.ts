import { parseHTML } from 'linkedom';
import { amazonCover, amazonProduct, amazonShortLink, type AmazonProduct } from '../amazon';
import { bookByAsin } from './book-catalogue';
import type { ContributionInput } from '../enrichment';
import { creatorImageReference } from '../identity';
import { fetchPublic, ProviderError } from '../remote';
import type { Extraction } from './web';

/**
 * Pages about one book: a shop's, a publisher's or a catalogue's. They become saves of type
 * `book` with the book's own title, author and cover, and never article text: a shop page's
 * reviews and menus are not something to read. A page counts only when it says so itself.
 */
export interface BookPage {
  title: string;
  author?: string;
  cover?: string;
  description?: string;
  language?: string;
  /** What the page states about the edition, kept as `structuredData`. */
  edition: Record<string, unknown>;
}
type Page = ReturnType<typeof parseHTML>['document'];

const clean = (value: string | null | undefined) => value?.replace(/\s+/g, ' ').trim() || undefined;
/** Shops escape their JSON-LD strings as if they were HTML. */
const decoded = (value: unknown) =>
  typeof value !== 'string'
    ? undefined
    : clean(
        /&(?:#\d+|#x[\da-f]+|[a-z]+);/i.test(value)
          ? parseHTML(`<html><body>${value.replace(/</g, '&lt;')}</body></html>`).document.body
              .textContent
          : value
      );

export function bookPage(document: Page, pageUrl: string): BookPage | undefined {
  const product = amazonProduct(pageUrl);
  const page = product ? amazonBook(document, product) : statedBook(document, pageUrl);
  return page && { language: clean(document.documentElement?.lang), ...page };
}

export function bookExtraction(page: BookPage, sourceUrl: string): Extraction {
  const provenance = { sourceUrl, method: 'web-extraction', inputContributionIds: [] };
  const values: [ContributionInput['field'], unknown][] = [
    ['type', 'book'],
    ['title', page.title],
    ['creator', page.author],
    ['thumbnail', page.cover],
    ['description', page.description],
    ['language', page.language],
    ['structuredData', [page.edition]],
  ];
  return {
    resolvedUrl: sourceUrl,
    contributions: values
      .filter(([, value]) => value !== undefined)
      .map(([field, value]) => ({ field, value, category: 'source', provenance })),
    components: [{ component: 'metadata', status: 'available' }],
    feedUrls: [],
  };
}

// MARK: Any site

const typesOf = (value: Record<string, unknown>) =>
  (Array.isArray(value['@type']) ? value['@type'] : [value['@type']])
    .filter((type): type is string => typeof type === 'string')
    .map((type) => type.replace(/^.*[/#]/, ''));

/** What a page's JSON-LD is about: its top objects and their `mainEntity`, never deeper. */
function subjects(value: unknown, depth = 0): Record<string, unknown>[] {
  if (depth > 3) return [];
  if (Array.isArray(value)) return value.flatMap((entry) => subjects(entry, depth + 1));
  if (!value || typeof value !== 'object') return [];
  const object = value as Record<string, unknown>;
  return [
    object,
    ...subjects(object['@graph'], depth + 1),
    ...subjects(object.mainEntity, depth + 1),
  ];
}
function names(value: unknown): string | undefined {
  if (Array.isArray(value))
    return [...new Set(value.map(names).filter(Boolean))].slice(0, 6).join(', ') || undefined;
  if (value && typeof value === 'object') return decoded((value as { name?: unknown }).name);
  return decoded(value);
}
function picture(value: unknown, base: string): string | undefined {
  const found = Array.isArray(value) ? value[0] : value;
  const address =
    found && typeof found === 'object'
      ? ((found as Record<string, unknown>).url ?? (found as Record<string, unknown>).contentUrl)
      : found;
  if (typeof address !== 'string' || !address) return undefined;
  try {
    return creatorImageReference(new URL(address, base).toString());
  } catch {
    return undefined;
  }
}

/**
 * A JSON-LD `Book` or `og:type` book that the page itself is about. An article that reviews a
 * book states the book inside its own object, or beside an Article, and stays an article.
 */
function statedBook(document: Page, pageUrl: string): BookPage | undefined {
  const meta = (name: string) =>
    clean(
      document
        .querySelector(`meta[property="${name}"],meta[name="${name}"]`)
        ?.getAttribute('content')
    );
  const stated = [...document.querySelectorAll('script[type="application/ld+json"]')].flatMap(
    (script) => {
      try {
        return subjects(JSON.parse(script.textContent ?? ''));
      } catch {
        return [];
      }
    }
  );
  if (
    stated.some((value) => typesOf(value).some((type) => /(?:Article|Posting|Review)$/.test(type)))
  )
    return undefined;
  const books = stated.filter((value) => typesOf(value).includes('Book'));
  // Several different books are a list, not a page about one.
  if (new Set(books.map((value) => decoded(value.name))).size > 1) return undefined;
  const book = books[0];
  const social = /^(?:books?|books\.book)$/i.test(meta('og:type') ?? '');
  if (!book && !social) return undefined;
  const title = decoded(book?.name) ?? meta('og:title');
  if (!title) return undefined;
  const person = (value: string | undefined) =>
    value && !/^https?:/.test(value) ? value : undefined;
  const author =
    names(book?.author) ??
    person(meta('book:author')) ??
    person(meta('books:author')) ??
    person(meta('author'));
  const isbn = clean(typeof book?.isbn === 'string' ? book.isbn : meta('book:isbn'));
  return {
    title,
    author,
    cover: picture(book?.image, pageUrl) ?? picture(meta('og:image'), pageUrl),
    description: decoded(book?.description) ?? meta('og:description') ?? meta('description'),
    edition: {
      '@type': 'Book',
      name: title,
      ...(author ? { author } : {}),
      ...(isbn ? { isbn } : {}),
      ...(Number(book?.numberOfPages) > 0 ? { numberOfPages: Number(book?.numberOfPages) } : {}),
      ...(names(book?.publisher) ? { publisher: names(book?.publisher) } : {}),
    },
  };
}

// MARK: Amazon

/** "Talbot, David" -> "David Talbot"; "Soni, Jimmy, Goodman, Rob" -> "Jimmy Soni, Rob Goodman". */
function catalogueNames(value: string) {
  const parts = value.split(',').map((part) => part.trim());
  if (parts.length < 2 || parts.length % 2) return value.trim();
  const people: string[] = [];
  for (let i = 0; i < parts.length; i += 2) people.push(`${parts[i + 1]} ${parts[i]}`);
  return people.join(', ');
}

/** Amazon describes a product page by its department, with the author in catalogue order. */
export function amazonDescription(value: string | undefined) {
  const text = clean(value)?.replace(/^Amazon\.[a-z.]+:\s*/i, '');
  const kindle = text?.match(
    /^(.+?)\s+eBook\s*:\s*(.+?)\s*:\s*(?:Amazon\.[a-z.]+:\s*)?Kindle Store$/i
  );
  const print = text?.match(
    /^(.+?)\s*:\s*([^:]+?)\s*:\s*(?:97[89]\d{10}|\d{9}[\dX])\s*:\s*(?:Amazon\.[a-z.]+:\s*)?Books$/i
  );
  const found = kindle ?? print;
  return found ? { title: found[1].trim(), author: catalogueNames(found[2]) } : undefined;
}

function amazonBook(document: Page, product: AmazonProduct): BookPage | undefined {
  const text = (selector: string) => clean(document.querySelector(selector)?.textContent);
  const description = document.querySelector('meta[name="description"]')?.getAttribute('content');
  const described = amazonDescription(description ?? undefined);
  const evidence =
    described ??
    document.querySelector(
      '#ebooksProductTitle,#imgBlkFront,#ebooksImgBlkFront,#bookDescription_feature_div,#rpi-attribute-book_details-isbn13,#rpi-attribute-book_details-ebook_pages'
    );
  const title = text('#ebooksProductTitle') ?? text('#productTitle') ?? described?.title;
  if (!evidence || !title) return undefined;
  const authors = [...document.querySelectorAll('#bylineInfo .author')]
    .filter((node) => {
      const role = clean(node.querySelector('.contribution')?.textContent);
      return !role || /author/i.test(role);
    })
    .map((node) => clean(node.querySelector('a')?.textContent))
    .filter((name): name is string => !!name);
  const author = [...new Set(authors)].slice(0, 6).join(', ') || described?.author;
  const image = document.querySelector('#ebooksImgBlkFront,#imgBlkFront,#landingImage');
  const cover = [image?.getAttribute('data-old-hires'), image?.getAttribute('src')].find((value) =>
    value?.startsWith('https://')
  );
  const synopsis = document.querySelector(
    '#bookDescription_feature_div .a-expander-content,#bookDescription_feature_div'
  );
  const paragraphs = [...(synopsis?.querySelectorAll('p,li') ?? [])]
    .map((node) => clean(node.textContent))
    .filter(Boolean);
  const pages = Number(
    text('#rpi-attribute-book_details-fiona_pages .rpi-attribute-value')?.match(/\d+/)?.[0] ??
      text('#rpi-attribute-book_details-ebook_pages .rpi-attribute-value')?.match(/\d+/)?.[0]
  );
  const isbn =
    text('#rpi-attribute-book_details-isbn13 .rpi-attribute-value')?.replace(/-/g, '') ??
    // A printed book's ASIN is its ISBN-10.
    (/^\d{9}[\dX]$/.test(product.asin) ? product.asin : undefined);
  return {
    title,
    author,
    cover: creatorImageReference(cover) ?? amazonCover(product),
    description: paragraphs.join('\n\n') || clean(synopsis?.textContent),
    edition: {
      '@type': 'Book',
      name: title,
      ...(author ? { author } : {}),
      asin: product.asin,
      ...(isbn ? { isbn } : {}),
      ...(pages > 0 ? { numberOfPages: pages } : {}),
    },
  };
}

/** Where a share link leads, stopping at the product: past it, Kindle's links ask for a sign-in. */
export async function resolveAmazonShortLink(url: string): Promise<AmazonProduct | undefined> {
  if (!amazonShortLink(url)) return undefined;
  const response = await fetchPublic(url, { stopAt: (next) => !!amazonProduct(next) });
  return amazonProduct(response.url);
}

const BROWSER =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

/**
 * Reads a product page. Amazon sometimes answers a server with an error or a "Continue shopping"
 * page; the phone page is then tried, and failing both the save keeps its link and tries later.
 */
export async function extractAmazonProduct(
  product: AmazonProduct,
  readDocument: (response: { url: string; headers: Headers; text: string }) => Extraction
): Promise<Extraction> {
  let failure: unknown;
  for (const [url, headers] of [
    [product.url, undefined],
    [`https://www.${product.host}/gp/aw/d/${product.asin}`, { 'user-agent': BROWSER }],
  ] as const) {
    try {
      const response = await fetchPublic(url, { headers });
      // A redirect elsewhere (a sign-in, another edition) says nothing about this product.
      if (amazonProduct(response.url)?.url !== product.url) continue;
      const { document } = parseHTML(response.text);
      if (!bookPage(document, product.url) && !document.querySelector('#productTitle')) continue;
      return { ...readDocument({ ...response, url: product.url }), resolvedUrl: product.url };
    } catch (error) {
      failure = error;
    }
  }
  // Amazon says nothing: a book catalogue may know the product by its number.
  const known = await bookByAsin(product.asin).catch(() => undefined);
  if (known)
    return {
      ...bookExtraction(
        {
          title: known.title,
          author: known.author,
          cover: known.cover ?? amazonCover(product),
          description: known.description ?? undefined,
          edition: { '@type': 'Book', name: known.title, author: known.author, asin: product.asin },
        },
        product.url
      ),
      resolvedUrl: product.url,
    };
  if (failure instanceof ProviderError && failure.code === 'source_not_found') throw failure;
  throw new ProviderError('source_access_restricted', true, 900);
}
