import type { HomeCard } from './home';
import type { ZineSection } from './zines';

/** A zine as `GET /v1/zines/{id}` returns it. */
export type ZineDetail = {
  id: string;
  title: string;
  intro: string | null;
  itemCount: number;
  sectionCount: number;
  published: { publishedAt: string; slug: string | null; url: string | null } | null;
  createdAt: string;
  updatedAt: string;
  sections: ZineSection[];
  cards: Record<string, HomeCard>;
};

const creatorName = (creator: unknown) =>
  typeof creator === 'string'
    ? creator
    : creator && typeof creator === 'object' && 'name' in creator
      ? String(creator.name)
      : null;

/**
 * The zine as an agent reads it back: each item with what it is and its note, the publish state,
 * and whether the draft changed since the copy people see. Cards are cut to what an editor needs.
 */
export function compactZine(zine: ZineDetail) {
  return {
    id: zine.id,
    title: zine.title,
    intro: zine.intro,
    itemCount: zine.itemCount,
    published: zine.published
      ? { publishedAt: zine.published.publishedAt, publicLink: zine.published.url }
      : null,
    // Publishing does not touch updatedAt, so a later edit means the draft has moved on.
    unpublishedChanges: !!zine.published && zine.updatedAt > zine.published.publishedAt,
    sections: zine.sections.map((section) => ({
      id: section.id,
      title: section.title,
      layout: section.layout,
      items: section.items.map(({ itemId, note }) => {
        const content = zine.cards[itemId]?.content;
        return {
          itemId,
          type: content?.type ?? null,
          title: content?.title ?? null,
          creator: creatorName(content?.creator),
          hasImage: !!content?.thumbnail,
          note: note ?? null,
        };
      }),
    })),
  };
}

/**
 * Advice on a draft: what the server allows but the zine guidance avoids. Never blocks a save or a
 * publish; an agent weighs it. Each warning names its section by title.
 */
export function zineWarnings(zine: ReturnType<typeof compactZine>) {
  const warnings: string[] = [];
  if (!zine.intro) warnings.push('The zine has no intro.');
  if (!zine.sections.some((section) => section.items.length))
    warnings.push('The zine has no items yet, so it cannot be published.');
  for (const section of zine.sections) {
    const { title, layout, items } = section;
    if (!items.length) {
      warnings.push(`"${title}" is empty and will not show.`);
      continue;
    }
    if (layout === 'lead' && items.length < 3)
      warnings.push(`"${title}" has only ${items.length} item(s); a lead section reads thin.`);
    if (layout === 'rail' && items.length < 4)
      warnings.push(`"${title}" is a rail of ${items.length}; rails read best with 4 or more.`);
    if (layout === 'grid' && items.length < 4)
      warnings.push(`"${title}" is a grid of ${items.length}; grids read best with 4 or more.`);
    if (!items[0].hasImage) warnings.push(`"${title}" leads with an item that has no image.`);
    if (layout === 'lead' && !items.some((item) => item.note))
      warnings.push(`"${title}" has no notes.`);
  }
  const titles = zine.sections.map(({ title }) => title.trim().toLowerCase());
  if (new Set(titles).size !== titles.length) warnings.push('Two sections share a title.');
  return warnings;
}
