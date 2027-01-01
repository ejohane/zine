import type { Item } from './items';

const words = (text: string) => text.split(/\s+/).filter(Boolean).length;
/** Minutes to read a fully retained article; undefined for other types or partial text. */
export function readingMinutes(
  type: unknown,
  article: { text?: string; coverage?: string } | undefined
) {
  return type === 'article' && article?.text && article.coverage !== 'partial'
    ? Math.max(1, Math.ceil(words(article.text) / 230))
    : undefined;
}

/** An item read with its `article`, as a list returns it: `content.readMinutes` in, the text out. */
export function withReadMinutes(item: Item): Item {
  const { article, ...rest } = item.content as Record<string, unknown>;
  const readMinutes = readingMinutes(
    rest.type,
    article as { text?: string; coverage?: string } | undefined
  );
  const content = readMinutes ? { ...rest, readMinutes } : rest;
  return { ...item, content: content as Item['content'] };
}
