/** Links to a book in a catalogue Zine reads (src/providers/book-catalogue.ts). */
export const appleBookUrl = (id: string | number) => `https://books.apple.com/book/id${id}`;
export const workUrl = (work: string) => `https://openlibrary.org/works/${work}`;

export type CatalogueLink = { url: string; appleId?: string; work?: string };

/** The catalogue entry a link is to: an Apple Books page or an Open Library work. */
export function catalogueLink(value: string): CatalogueLink | undefined {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return undefined;
  }
  const appleId =
    url.hostname === 'books.apple.com' &&
    url.pathname.match(/\/book\/(?:[^/]+\/)?id(\d+)\/?$/)?.[1];
  if (appleId) return { url: appleBookUrl(appleId), appleId };
  const work =
    /^(?:www\.)?openlibrary\.org$/.test(url.hostname) &&
    url.pathname.match(/^\/works\/(OL\d+W)(?:\/|$)/)?.[1];
  return work ? { url: workUrl(work), work } : undefined;
}
