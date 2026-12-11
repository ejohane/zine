import { parseHTML } from 'linkedom';
import { z } from 'zod4';

/**
 * Reader blocks: an article's structure as typed JSON, so a native client can lay out a
 * full-screen reader without rendering publisher HTML. Built from Readability's cleaned
 * content; only text, emphasis, links (http/https) and images (https) survive.
 */
export const readerSpanSchema = z
  .object({
    text: z.string().min(1).max(100000),
    em: z.literal(true).optional(),
    strong: z.literal(true).optional(),
    code: z.literal(true).optional(),
    href: z.string().max(8192).optional(),
  })
  .strict();
const spans = z.array(readerSpanSchema).min(1).max(2000);
export const readerBlockSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('heading'), level: z.number().int().min(1).max(3), spans }).strict(),
  z.object({ kind: z.literal('paragraph'), spans }).strict(),
  z.object({ kind: z.literal('quote'), spans }).strict(),
  z
    .object({
      kind: z.literal('list'),
      ordered: z.boolean(),
      items: z.array(spans).min(1).max(1000),
    })
    .strict(),
  z
    .object({
      kind: z.literal('image'),
      url: z.string().max(8192),
      caption: z.string().max(4000).optional(),
    })
    .strict(),
  z.object({ kind: z.literal('code'), text: z.string().min(1).max(100000) }).strict(),
  z.object({ kind: z.literal('rule') }).strict(),
]);
export const readerBlocksSchema = z.array(readerBlockSchema).max(5000);
export type ReaderSpan = z.infer<typeof readerSpanSchema>;
export type ReaderBlock = z.infer<typeof readerBlockSchema>;

/** Version of the block builder; cached reader documents from an older one are rebuilt. */
export const READER_VERSION = 1;
const MAX_BLOCKS = 5000;
/** A `<br>` while runs collapse whitespace; `splitLines` turns it into "\n". */
const LINE_BREAK = '\uE000';

interface Style {
  em?: true;
  strong?: true;
  code?: true;
  href?: string;
}
interface DomNode {
  nodeType: number;
  nodeName: string;
  textContent: string | null;
  childNodes: ArrayLike<DomNode>;
  getAttribute?(name: string): string | null;
}

const BLOCK = new Set([
  'ADDRESS',
  'ARTICLE',
  'ASIDE',
  'BLOCKQUOTE',
  'DETAILS',
  'DIV',
  'DL',
  'DD',
  'DT',
  'FIGURE',
  'FIGCAPTION',
  'FOOTER',
  'FORM',
  'H1',
  'H2',
  'H3',
  'H4',
  'H5',
  'H6',
  'HEADER',
  'HR',
  'LI',
  'MAIN',
  'NAV',
  'OL',
  'P',
  'PICTURE',
  'PRE',
  'SECTION',
  'SUMMARY',
  'TABLE',
  'TBODY',
  'THEAD',
  'TFOOT',
  'TR',
  'TD',
  'TH',
  'UL',
]);
const SKIP = new Set([
  'SCRIPT',
  'STYLE',
  'NOSCRIPT',
  'TEMPLATE',
  'IFRAME',
  'OBJECT',
  'EMBED',
  'SVG',
  'CANVAS',
  'BUTTON',
  'INPUT',
  'SELECT',
  'TEXTAREA',
  'VIDEO',
  'AUDIO',
  'SOURCE',
  'TRACK',
  'MATH',
]);

function element(node: DomNode): node is DomNode & { getAttribute(name: string): string | null } {
  return node.nodeType === 1 && typeof node.getAttribute === 'function';
}
function children(node: DomNode): DomNode[] {
  return Array.from(node.childNodes);
}
function hasBlockChild(node: DomNode): boolean {
  return children(node).some(
    (child) =>
      element(child) &&
      !SKIP.has(child.nodeName) &&
      (BLOCK.has(child.nodeName) || child.nodeName === 'IMG' || hasBlockChild(child))
  );
}

function link(value: string | null, base: string): string | undefined {
  if (!value) return undefined;
  try {
    const url = new URL(value, base);
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password)
      return undefined;
    return url.toString();
  } catch {
    return undefined;
  }
}
function largestSrcset(srcset: string | null): string | undefined {
  let best: { url: string; size: number } | undefined;
  for (const candidate of (srcset ?? '').split(/,\s+/)) {
    const [url, descriptor] = candidate.trim().split(/\s+/);
    if (!url) continue;
    const size = parseFloat(descriptor ?? '1') || 1;
    if (!best || size > best.size) best = { url, size };
  }
  return best?.url;
}
function imageUrl(node: { getAttribute(name: string): string | null }, base: string) {
  for (const side of ['width', 'height']) {
    const size = node.getAttribute(side);
    if (size && /^\d+(\.\d+)?(px)?$/i.test(size.trim()) && parseFloat(size) < 48) return undefined;
  }
  const src =
    largestSrcset(node.getAttribute('srcset') ?? node.getAttribute('data-srcset')) ??
    node.getAttribute('src') ??
    node.getAttribute('data-src');
  if (!src || /^data:/i.test(src)) return undefined;
  const url = link(src, base);
  // Clients load images directly, so only HTTPS images are kept.
  return url?.startsWith('https://') ? url : undefined;
}

/** Inline runs: collapses whitespace, merges neighbouring spans of the same style. */
class Runs {
  spans: ReaderSpan[] = [];
  constructor(private readonly preserve = false) {}
  add(text: string, style: Style) {
    const value = this.preserve ? text : text.replace(/\s+/g, ' ');
    if (!value) return;
    const last = this.spans.at(-1);
    if (
      last &&
      last.em === style.em &&
      last.strong === style.strong &&
      last.code === style.code &&
      last.href === style.href
    ) {
      last.text += value;
      return;
    }
    this.spans.push({ text: value, ...style });
  }
  /** Trimmed spans, or undefined when nothing but whitespace remains. */
  take(): ReaderSpan[] | undefined {
    const spans = this.spans;
    this.spans = [];
    if (!this.preserve) {
      for (let index = 0; index < spans.length; index++) {
        const span = spans[index];
        const previous = spans[index - 1];
        // One space between runs: a run that starts with one after a run that ended with one.
        if (previous && /\s$/.test(previous.text)) span.text = span.text.replace(/^\s+/, '');
      }
      if (spans[0]) spans[0].text = spans[0].text.replace(/^\s+/, '');
      const last = spans.at(-1);
      if (last) last.text = last.text.replace(/\s+$/, '');
    }
    const kept = spans
      .filter((span) => span.text.length > 0)
      .map((span) => Object.fromEntries(Object.entries(span).filter(([, v]) => v !== undefined)));
    const lines = this.preserve ? (kept as ReaderSpan[]) : splitLines(kept as ReaderSpan[]);
    return lines.some((span) => span.text.trim()) ? lines : undefined;
  }
}

function inline(node: DomNode, runs: Runs, style: Style, base: string) {
  if (node.nodeType === 3) {
    runs.add(node.textContent ?? '', style);
    return;
  }
  if (!element(node) || SKIP.has(node.nodeName)) return;
  const name = node.nodeName;
  if (name === 'BR') {
    runs.add(LINE_BREAK, style);
    return;
  }
  if (name === 'IMG') return;
  const next: Style = { ...style };
  if (name === 'EM' || name === 'I' || name === 'CITE' || name === 'DFN') next.em = true;
  if (name === 'STRONG' || name === 'B') next.strong = true;
  if (name === 'CODE' || name === 'KBD' || name === 'SAMP') next.code = true;
  if (name === 'A') {
    const href = link(node.getAttribute('href'), base);
    if (href) next.href = href;
  }
  for (const child of children(node)) inline(child, runs, next, base);
}

function textOf(node: DomNode) {
  return (node.textContent ?? '').replace(/\s+/g, ' ').trim();
}

class Builder {
  blocks: ReaderBlock[] = [];
  constructor(private readonly base: string) {}

  push(block: ReaderBlock) {
    if (this.blocks.length < MAX_BLOCKS) this.blocks.push(block);
  }

  /** Walks a container, gathering loose inline content into paragraphs between blocks. */
  container(node: DomNode, wrap: 'paragraph' | 'quote' = 'paragraph') {
    const runs = new Runs();
    const flush = () => {
      const spans = runs.take();
      if (spans) this.push({ kind: wrap, spans: splitLines(spans) });
    };
    for (const child of children(node)) {
      if (child.nodeType === 3) {
        runs.add(child.textContent ?? '', {});
        continue;
      }
      if (!element(child) || SKIP.has(child.nodeName)) continue;
      if (BLOCK.has(child.nodeName) || child.nodeName === 'IMG' || hasBlockChild(child)) {
        flush();
        this.block(child, wrap);
      } else inline(child, runs, {}, this.base);
    }
    flush();
  }

  block(
    node: DomNode & { getAttribute(name: string): string | null },
    wrap: 'paragraph' | 'quote'
  ) {
    const name = node.nodeName;
    if (/^H[1-6]$/.test(name)) {
      const runs = new Runs();
      for (const child of children(node)) inline(child, runs, {}, this.base);
      const spans = runs.take();
      if (spans)
        this.push({
          kind: 'heading',
          level: Math.min(3, Number(name[1])),
          spans: spans.map(({ href: _href, ...span }) => span),
        });
      return;
    }
    if (name === 'P') {
      if (hasBlockChild(node)) return this.container(node, wrap);
      const runs = new Runs();
      for (const child of children(node)) inline(child, runs, {}, this.base);
      const spans = runs.take();
      if (spans) this.push({ kind: wrap, spans: splitLines(spans) });
      return;
    }
    if (name === 'BLOCKQUOTE') return this.container(node, 'quote');
    if (name === 'UL' || name === 'OL') {
      const items: ReaderSpan[][] = [];
      for (const child of children(node)) {
        if (!element(child) || child.nodeName !== 'LI') continue;
        const runs = new Runs();
        for (const part of children(child)) {
          // Nested lists flatten into the item's text; images inside items are dropped.
          if (element(part) && (part.nodeName === 'UL' || part.nodeName === 'OL')) {
            runs.add(' ', {});
            for (const nested of children(part))
              if (element(nested) && nested.nodeName === 'LI') {
                runs.add(' • ', {});
                inline(nested, runs, {}, this.base);
              }
          } else inline(part, runs, {}, this.base);
        }
        const spans = runs.take();
        if (spans) items.push(spans);
      }
      if (items.length) this.push({ kind: 'list', ordered: name === 'OL', items });
      return;
    }
    if (name === 'PRE') {
      const text = (node.textContent ?? '').replace(/^\n+|\s+$/g, '');
      if (text) this.push({ kind: 'code', text });
      return;
    }
    if (name === 'HR') {
      if (this.blocks.length && this.blocks.at(-1)?.kind !== 'rule') this.push({ kind: 'rule' });
      return;
    }
    if (name === 'IMG') {
      const url = imageUrl(node, this.base);
      if (url) this.push({ kind: 'image', url });
      return;
    }
    if (name === 'FIGURE' || name === 'PICTURE') {
      const images = (
        node as unknown as { querySelectorAll(s: string): Iterable<DomNode> }
      ).querySelectorAll('img');
      const url = [...images]
        .map((image) => (element(image) ? imageUrl(image, this.base) : undefined))
        .find(Boolean);
      const captionNode = (
        node as unknown as { querySelector(s: string): DomNode | null }
      ).querySelector('figcaption');
      const caption = captionNode ? textOf(captionNode) : '';
      if (url)
        this.push({ kind: 'image', url, ...(caption ? { caption: caption.slice(0, 4000) } : {}) });
      else if (caption) this.push({ kind: 'paragraph', spans: [{ text: caption, em: true }] });
      return;
    }
    if (name === 'TABLE') {
      // Tables become one paragraph per row, cells separated by a middle dot.
      const rows = (
        node as unknown as { querySelectorAll(s: string): Iterable<DomNode> }
      ).querySelectorAll('tr');
      for (const row of rows) {
        const cells = children(row)
          .filter((cell) => element(cell) && (cell.nodeName === 'TD' || cell.nodeName === 'TH'))
          .map(textOf)
          .filter(Boolean);
        if (cells.length) this.push({ kind: 'paragraph', spans: [{ text: cells.join(' · ') }] });
      }
      return;
    }
    if (name === 'FIGCAPTION') {
      const text = textOf(node);
      if (text) this.push({ kind: 'paragraph', spans: [{ text, em: true }] });
      return;
    }
    this.container(node, wrap);
  }
}

/** A line break inside a paragraph stays as "\n"; runs of breaks collapse to one. */
function splitLines(spans: ReaderSpan[]): ReaderSpan[] {
  for (const span of spans) span.text = span.text.replace(/\s*\uE000[\s\uE000]*/g, '\n');
  const first = spans[0];
  if (first) first.text = first.text.replace(/^\n+/, '');
  const last = spans.at(-1);
  if (last) last.text = last.text.replace(/\n+$/, '');
  return spans.filter((span) => span.text.length > 0);
}

/**
 * The reader blocks for Readability's `content` HTML. The page title is passed so a leading
 * heading that repeats it is dropped (the reader shows the title itself).
 */
export function readerBlocks(contentHtml: string, baseUrl: string, title?: string): ReaderBlock[] {
  const { document } = parseHTML(`<html><body>${contentHtml}</body></html>`);
  const builder = new Builder(baseUrl);
  builder.container(document.body as unknown as DomNode);
  const blocks = builder.blocks;
  const normalized = (value: string) => value.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '');
  const first = blocks.find((block) => block.kind !== 'image');
  if (
    title &&
    first?.kind === 'heading' &&
    normalized(first.spans.map((span) => span.text).join('')) === normalized(title)
  )
    blocks.splice(blocks.indexOf(first), 1);
  return blocks;
}

/** Plain text for blocks, one paragraph per line pair: used for search, summaries and reading time. */
export function readerText(blocks: readonly ReaderBlock[]): string {
  const spanText = (spans: readonly ReaderSpan[]) => spans.map((span) => span.text).join('');
  return blocks
    .map((block) => {
      switch (block.kind) {
        case 'heading':
        case 'paragraph':
        case 'quote':
          return spanText(block.spans);
        case 'list':
          return block.items.map((item) => `• ${spanText(item)}`).join('\n');
        case 'code':
          return block.text;
        case 'image':
          return block.caption ?? '';
        case 'rule':
          return '';
      }
    })
    .filter((text) => text.trim())
    .join('\n\n');
}

/**
 * `readerBlocks`, or none when the result would not pass the article schema (an oversized span
 * or list), so a page that can't be laid out never fails the rest of its extraction.
 */
export function safeReaderBlocks(contentHtml: string, baseUrl: string, title?: string) {
  try {
    const blocks = readerBlocks(contentHtml, baseUrl, title);
    return readerBlocksSchema.safeParse(blocks).success ? blocks : [];
  } catch {
    return [];
  }
}
