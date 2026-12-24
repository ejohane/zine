/**
 * Who a creator line names when it names several people (docs/people.md, "Several authors").
 *
 * Items keep one `creator`, as the page or feed wrote it: "Bradley Hope, Tom Wright", "Ben Gilbert
 * and David Rosenthal". That line stays the item's creator (it is what lists and filters group
 * by), but the people in it are separate people. Pure and deliberately cautious: unless every part
 * reads as a full name the line is one name, so "Simon & Schuster", "Smith, John" and "Amp, Inc."
 * are never taken apart.
 */

/** More names than this are a masthead or a consortium, and each one costs a web lookup. */
export const MAX_AUTHORS = 6;

/** What follows a comma but belongs to the name before it ("Andrew D. Huberman, Ph.D."). */
const AFTER_NAME =
  /^(?:(?:jr|sr|ph\.?\s?d|m\.?\s?d|j\.?\s?d|d\.?\s?phil|m\.?\s?sc|b\.?\s?sc|m\.?\s?b\.?\s?a|m\.?\s?a|b\.?\s?a|r\.?\s?n|esq|cpa|cfa|obe|mbe|cbe|frs)\.?|ii|iii|iv)$/i;
/** Small words inside a name ("Ludwig van Beethoven", "Leonardo da Vinci"). */
const PARTICLE =
  /^(?:al|ap|ben|bin|bint|da|dal|das|de|del|della|der|di|do|dos|du|el|ibn|la|le|ten|ter|van|vande|vander|von|y|zu)$/;
/** Words of organisations, places, sections and jobs: a part holding one is not a person. */
const NOT_A_NAME =
  /^(?:the|for|of|from|with|new|united|inc|llc|ltd|corp|co|company|companies|group|team|staff|desk|editors?|editorial|editor-in-chief|reporters?|correspondents?|writers?|authors?|contributors?|producers?|hosts?|founders?|ceo|cto|cfo|director|professor|president|manager|engineers?|engineering|developers?|designers?|times|post|journal|magazine|news|newsletter|review|press|media|network|radio|podcasts?|show|studios?|books?|publishing|publishers?|publications?|university|college|school|institute|foundation|society|association|agency|department|ministry|council|committee|center|centre|lab|labs|research|bank|capital|partners|ventures|holdings|consulting|services|solutions|systems|software|technology|technologies|tech|science|sciences|finance|business|politics|culture|sports|health|education|entertainment|music|records|fiction|history|street|city|weekly|daily|today|online|digital|global|international|national|american|associated)$/i;

/** Whether a part reads as someone's full name: two to five words, capitalised but for particles. */
function personName(part: string) {
  const words = part.split(' ');
  if (words.length < 2 || words.length > 5) return false;
  if (!words.every((word) => /^\p{L}[\p{L}\p{M}.'’-]*$/u.test(word))) return false;
  if (words.some((word) => NOT_A_NAME.test(word.replace(/\.$/, '')))) return false;
  if (words.includes('AI')) return false;
  const capital = (word: string) => /^\p{Lu}/u.test(word) || /^[dl]['’]\p{Lu}/u.test(word);
  return (
    capital(words[words.length - 1]) &&
    words.every((word) => capital(word) || PARTICLE.test(word)) &&
    // "J. K." alone is initials, not a full name.
    words.filter((word) => word.replace(/[.'’-]/g, '').length > 1).length >= 1
  );
}

const plain = (name: string) =>
  name
    .normalize('NFKD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, '');

/** A stored `creator` value's name: a plain string, or `{ name }`. */
export function creatorNameOf(value: unknown): string | undefined {
  const name = value && typeof value === 'object' ? (value as { name?: unknown }).name : value;
  return typeof name === 'string' && name.trim() ? name.trim() : undefined;
}

/**
 * The people a creator line names, when it names two or more; otherwise none, and the line is one
 * creator as it stands. An X account's display name is always one account.
 */
export function jointAuthors(creator: unknown, platform?: string | null): string[] {
  const line = creatorNameOf(creator);
  if (!line || platform === 'x' || line.length > 600) return [];
  const parts: string[] = [];
  for (const raw of line
    .replace(/\s+/g, ' ')
    .replace(/^(?:written )?by:? /i, '')
    .split(/\s*[,;]\s*(?:and |& )?|\s+(?:and|&)\s+/i)) {
    const part = raw.trim();
    // "Jane Doe, John Roe, et al."; a trailing comma.
    if (!part || /^(?:et al\.?|others)$/i.test(part)) continue;
    if (parts.length && AFTER_NAME.test(part)) continue;
    if (!personName(part)) return [];
    if (!parts.some((known) => plain(known) === plain(part))) parts.push(part);
  }
  return parts.length >= 2 ? parts.slice(0, MAX_AUTHORS) : [];
}

/** "Hope, Bradley" as a citation writes it, given as one author's own value: "Bradley Hope". */
export const uninverted = (name: string) => {
  const [family, given, ...rest] = name.split(/\s*,\s*/);
  return family &&
    given &&
    !rest.length &&
    !AFTER_NAME.test(given) &&
    !/^(?:inc|llc|ltd|corp|co)\.?$/i.test(given)
    ? `${given} ${family}`
    : name;
};

/**
 * One creator line from authors stated one by one (JSON-LD, meta tags, feeds), so none after the
 * first is lost. A single author is kept exactly as stated.
 */
export function authorLine(names: (string | undefined)[]): string | undefined {
  const given = names.flatMap((name) => name?.replace(/\s+/g, ' ').trim() || []);
  // One of several values may be a joint line itself: its people, never a name to turn round.
  const stated =
    given.length < 2
      ? given
      : given.flatMap((name) => {
          const joint = jointAuthors(name);
          return joint.length ? joint : [uninverted(name)];
        });
  const distinct = stated.filter(
    (name, at) => stated.findIndex((other) => plain(other) === plain(name)) === at
  );
  if (distinct.length < 2) return distinct[0];
  return distinct.slice(0, MAX_AUTHORS).join(', ');
}

/**
 * Entities with a person entity that names several people ("Tom Wright and Bradley Hope") given
 * as one entity each. Everything else, and the order, is kept.
 */
export function separatePeople<T extends { name: string; kind?: unknown }>(entities: T[]): T[] {
  return entities.flatMap((entity) => {
    if (typeof entity?.kind !== 'string' || entity.kind.trim().toLowerCase() !== 'person')
      return [entity];
    const names = jointAuthors(entity.name);
    return names.length ? names.map((name) => ({ ...entity, name })) : [entity];
  });
}
