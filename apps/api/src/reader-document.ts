import { acquireBudget, budgetScope, releaseBudget } from './budgets';
import { readingMinutes } from './reading-time';
import { getItem } from './items';
import { id } from './lib';
import { ProviderError, rateLimitSeconds } from './remote';
import { extractWeb } from './providers/web';
import { readerBlocksSchema, type ReaderBlock } from './reader';
import type { Env } from './types';

export type ReaderDocument = {
  itemId: string;
  url: string;
  title?: string;
  creator?: string;
  /** The author's picture, else their publication's; missing when neither is known. */
  creatorImageUrl?: string;
  publishedAt?: string;
  readMinutes?: number;
  status: 'available' | 'unavailable';
  /** Why there is no reader version, when `status` is `unavailable`. */
  reasonCode?: string;
  /** `saved`: from the article kept at save time. `fetched`: read from the source just now. */
  source?: 'saved' | 'fetched';
  coverage?: 'complete' | 'partial' | 'unknown';
  blocks: ReaderBlock[];
};

type Article = { text?: string; blocks?: unknown; coverage?: ReaderDocument['coverage'] };

/** Platforms whose pages are never articles; their items open where they live. */
const NOT_ARTICLES = new Set(['youtube', 'spotify', 'x']);

/**
 * The reader version of an item: the article's typed blocks (`src/reader.ts`).
 *
 * Saves made since blocks were kept carry them in their article. For an older save the
 * source is read again now, under the host's provider budget, and the blocks are returned
 * without being stored: the client keeps its own copy, and nothing private is written.
 */
export async function readerDocument(
  env: Env,
  owner: string,
  itemId: string,
  options: {
    waitUntil: (promise: Promise<unknown>) => void;
    timeoutMs?: number;
    /** Finds `creatorImageUrl` for a readable article. */
    authorPicture?: (
      itemId: string,
      content: Record<string, unknown>
    ) => Promise<string | undefined>;
  }
): Promise<ReaderDocument> {
  const item = await getItem(env, owner, itemId, ['article']);
  const content = item.content as Record<string, unknown>;
  const creator = content.creator;
  const base = {
    itemId: item.id as string,
    url: content.url as string,
    ...(typeof content.title === 'string' ? { title: content.title } : {}),
    ...(typeof creator === 'string'
      ? { creator }
      : creator &&
          typeof creator === 'object' &&
          typeof (creator as { name?: unknown }).name === 'string'
        ? { creator: (creator as { name: string }).name }
        : {}),
    ...(typeof content.publishedAt === 'string' ? { publishedAt: content.publishedAt } : {}),
  };
  const unavailable = (reasonCode: string): ReaderDocument => ({
    ...base,
    status: 'unavailable',
    reasonCode,
    blocks: [],
  });
  if (NOT_ARTICLES.has(String(content.platform))) return unavailable('not_an_article');

  const saved = content.article as Article | undefined;
  const savedBlocks = readerBlocksSchema.safeParse(saved?.blocks);
  const withPicture = async (document: ReaderDocument): Promise<ReaderDocument> => {
    const creatorImageUrl = await options.authorPicture?.(base.itemId, content);
    return creatorImageUrl ? { ...document, creatorImageUrl } : document;
  };
  if (savedBlocks.success && savedBlocks.data.length)
    return withPicture(available(base, content.type, saved, savedBlocks.data, 'saved'));

  const fetched = await fetchArticle(env, base.url, options);
  if ('reasonCode' in fetched) return unavailable(fetched.reasonCode);
  return withPicture(available(base, content.type, fetched.article, fetched.blocks, 'fetched'));
}

function available(
  base: Omit<ReaderDocument, 'status' | 'blocks'>,
  type: unknown,
  article: Article | undefined,
  blocks: ReaderBlock[],
  source: 'saved' | 'fetched'
): ReaderDocument {
  const readMinutes = readingMinutes(type === 'unknown' ? 'article' : type, article);
  return {
    ...base,
    ...(readMinutes ? { readMinutes } : {}),
    status: 'available',
    source,
    coverage: article?.coverage ?? 'unknown',
    blocks,
  };
}

async function fetchArticle(
  env: Env,
  url: string,
  options: { waitUntil: (promise: Promise<unknown>) => void; timeoutMs?: number }
): Promise<{ article: Article; blocks: ReaderBlock[] } | { reasonCode: string }> {
  let scope: string;
  try {
    scope = budgetScope(url);
  } catch {
    return { reasonCode: 'source_unreadable' };
  }
  const lease = id('readerlease');
  const budget = await acquireBudget(env, scope, lease);
  if (!budget.acquired) return { reasonCode: 'source_busy' };
  const work = extractWeb(url).then(
    async (extraction) => {
      await releaseBudget(env, scope, lease, rateLimitSeconds(extraction.incomplete));
      const article = extraction.contributions.find((value) => value.field === 'article')?.value as
        | Article
        | undefined;
      const blocks = readerBlocksSchema.safeParse(article?.blocks);
      if (article && blocks.success && blocks.data.length) return { article, blocks: blocks.data };
      const component = extraction.components.find((value) => value.component === 'article');
      return { reasonCode: component?.reasonCode ?? 'readable_text_not_available' };
    },
    async (error: unknown) => {
      await releaseBudget(
        env,
        scope,
        lease,
        error instanceof ProviderError && error.code === 'rate_limited'
          ? error.retryAfterSeconds
          : undefined
      );
      return {
        reasonCode:
          error instanceof ProviderError && error.code === 'source_access_restricted'
            ? 'source_access_restricted'
            : 'source_unreadable',
      };
    }
  );
  // The lease is released when the fetch settles, even after the response has been sent.
  options.waitUntil(work);
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      work,
      new Promise<{ reasonCode: string }>((resolve) => {
        timer = setTimeout(
          () => resolve({ reasonCode: 'source_slow' }),
          options.timeoutMs ?? 12000
        );
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}
