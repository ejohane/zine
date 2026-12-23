/**
 * Amazon's product links. An address names one product (its ASIN) through several paths, share
 * shorteners and tracking parameters; none of them say whether the product is a book.
 */
export interface AmazonProduct {
  asin: string;
  /** The marketplace, such as `amazon.com`: the same ASIN can be another product elsewhere. */
  host: string;
  /** `https://www.amazon.com/dp/{asin}` */
  url: string;
}

const MARKETPLACE =
  /^(?:www\.|m\.|smile\.)?(amazon\.(?:com|ca|de|fr|es|it|nl|se|pl|in|ae|sa|sg|eg|ie|co\.uk|co\.jp|co\.za|com\.au|com\.be|com\.br|com\.mx|com\.tr))$/;
const SHORT_LINK = new Set(['a.co', 'amzn.to', 'amzn.eu', 'link.amazon']);

function parse(value: string) {
  try {
    const url = new URL(value);
    return ['http:', 'https:'].includes(url.protocol) && !url.username && !url.password && !url.port
      ? url
      : undefined;
  } catch {
    return undefined;
  }
}

export function amazonProduct(value: string): AmazonProduct | undefined {
  const url = parse(value);
  if (!url) return undefined;
  const named = (host: string, asin: string) => ({
    asin: asin.toUpperCase(),
    host,
    url: `https://www.${host}/dp/${asin.toUpperCase()}`,
  });
  // Kindle's share links pass through here on their way to a sign-in page.
  if (url.hostname === 'read.amazon.com' && url.pathname === '/kp/kshare') {
    const asin = url.searchParams.get('asin') ?? '';
    return /^[a-z0-9]{10}$/i.test(asin) ? named('amazon.com', asin) : undefined;
  }
  const host = url.hostname.toLowerCase().match(MARKETPLACE)?.[1];
  const asin = url.pathname.match(
    /\/(?:dp|gp\/product|gp\/aw\/d)\/(?:product\/)?([a-z0-9]{10})(?:\/|$)/i
  )?.[1];
  return host && asin ? named(host, asin) : undefined;
}

export function amazonShortLink(value: string) {
  const url = parse(value);
  return !!url && SHORT_LINK.has(url.hostname.toLowerCase()) && url.pathname.length > 1;
}

/** Amazon's cover for a product, by ASIN. A product without one answers with a 1x1 image. */
export function amazonCover(product: AmazonProduct) {
  return `https://m.media-amazon.com/images/P/${product.asin}.01.L.jpg`;
}

/**
 * The Kindle app's own share text, "I think you might like this book: {title} by {author}{link}",
 * where nothing separates the author from the link.
 */
export function kindleShare(text: string | undefined) {
  const match = text
    ?.trim()
    .match(/^I think you might like this book:\s*([\s\S]+?)\s*https?:\/\/[^\s<>"“”]+/i);
  const by = match?.[1].toLowerCase().lastIndexOf(' by ') ?? -1;
  if (!match || by < 1) return undefined;
  const title = match[1].slice(0, by).trim();
  const author = match[1].slice(by + 4).trim();
  return title && author && title.length <= 1000 && author.length <= 300
    ? { title, author }
    : undefined;
}
