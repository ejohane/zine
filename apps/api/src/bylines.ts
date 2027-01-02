import type { Context } from 'hono';
import {
  authorPictureOf,
  bylineOf,
  isBy,
  isWritten,
  mayAsk,
  pageFactsOf,
  type PageFacts,
} from './byline';
import { creatorNameOf } from './authors';
import { diagnostic } from './diagnostics';
import { clientImages, RAW_IMAGES_HEADER } from './image-proxy';
import { all, atomicOwnerWrite, operationGeneration, stmt } from './lib';
import { imageFor, personId, xHandleOf, type List } from './people';
import { xAvatars } from './people-avatars';
import type { Person } from './people-derive';
import type { AppEnv, Env } from './types';

/**
 * Puts `content.byline` on the written items and Home cards of a response (docs/people.md, "Under
 * the title"), so a page opened from any of them has its line from the first frame.
 */

type Shown = { id: string; content: Record<string, unknown> };

/** Written items anywhere in a response: an object with an item's `id` and its `content`. */
function writtenIn(body: unknown, found: Shown[] = []) {
  if (Array.isArray(body)) for (const value of body) writtenIn(value, found);
  else if (body && typeof body === 'object') {
    const { id, content } = body as Partial<Shown>;
    if (typeof id === 'string' && id.startsWith('itm_') && content && typeof content === 'object') {
      if (isWritten(content.type)) found.push(body as Shown);
    } else for (const value of Object.values(body)) writtenIn(value, found);
  }
  return found;
}

/** Owners whose people this isolate holds read, so a page of cards does not parse them again. */
const KEPT_OWNERS = 10;
const kept = new Map<string, { key: string; people: Person[] }>();

/**
 * The owner's people as People last worked them out. Never worked out here: a list or a card must
 * not wait for that, and the background run brings them up to date.
 */
async function knownPeople(env: Env, owner: string) {
  const key = await stmt(
    env.DB,
    'SELECT list_key FROM people_lists WHERE owner_id=?',
    owner
  ).first<string>('list_key');
  if (!key) return [];
  const held = kept.get(owner);
  if (held?.key === key) return held.people;
  const row = await stmt(
    env.DB,
    'SELECT list_key,data_json FROM people_lists WHERE owner_id=?',
    owner
  ).first<{ list_key: string; data_json: string }>();
  if (!row) return [];
  const { people } = JSON.parse(row.data_json) as List;
  kept.delete(owner);
  if (kept.size >= KEPT_OWNERS) kept.delete(kept.keys().next().value!);
  kept.set(owner, { key: row.list_key, people });
  return people;
}

type FieldRow = { item_id: string; value_json: string | null; artifact_key: string | null };
/** One field of these items as their owner is shown it: the first visible contribution wins. */
async function shownField(env: Env, owner: string, ids: string[], field: string) {
  const first = new Map<string, FieldRow & { id: string }>();
  if (!ids.length) return first;
  const rows = await all<FieldRow & { id: string }>(
    env.DB,
    `SELECT p.id AS item_id,d.id,d.value_json,d.artifact_key
      FROM json_each(?) j CROSS JOIN personal_items p
      JOIN contributions d ON d.content_id=p.content_id AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
      WHERE p.id=j.value AND p.owner_id=? AND d.field=?
      ORDER BY p.id,CASE WHEN d.category='correction' AND d.owner_id=p.owner_id THEN 1 ELSE 0 END DESC,
        d.priority DESC,d.created_at ASC,d.id ASC`,
    JSON.stringify(ids),
    owner,
    field
  );
  for (const row of rows) if (!first.has(row.item_id)) first.set(row.item_id, row);
  return first;
}

/** Pages read from storage in one response; the rest get their bylines the next times. */
const PAGES_PER_RESPONSE = 20;
const NO_FACTS: PageFacts = { authorImages: [] };

/**
 * What these items' pages say of their sites, by item, kept in `item_sites` so each page's large
 * JSON-LD is read once. An item left for next time is missing.
 */
async function pageFacts(env: Env, owner: string, ids: string[]) {
  const facts = new Map<string, PageFacts>();
  if (!ids.length) return facts;
  const [generation, pages, rows] = await Promise.all([
    operationGeneration(env, owner),
    shownField(env, owner, ids, 'structuredData'),
    all<{ item_id: string; source: string; facts_json: string }>(
      env.DB,
      `SELECT s.item_id,s.source,s.facts_json FROM json_each(?) j
        JOIN item_sites s ON s.item_id=j.value WHERE s.owner_id=?`,
      JSON.stringify(ids),
      owner
    ),
  ]);
  const known = new Map(rows.map((row) => [row.item_id, row]));
  const unread: { itemId: string; source: string; page: FieldRow }[] = [];
  for (const itemId of ids) {
    const page = pages.get(itemId);
    const row = known.get(itemId);
    const source = page && (page.artifact_key ?? page.id);
    if (!page || !source) facts.set(itemId, NO_FACTS);
    else if (row?.source === source) facts.set(itemId, JSON.parse(row.facts_json) as PageFacts);
    else unread.push({ itemId, source, page });
  }
  const writes = await Promise.all(
    unread.slice(0, PAGES_PER_RESPONSE).map(async ({ itemId, source, page }) => {
      const value: unknown = page.value_json
        ? JSON.parse(page.value_json)
        : await (await env.ARTIFACTS.get(page.artifact_key!))?.json();
      const read = pageFactsOf(value);
      facts.set(itemId, read);
      return stmt(
        env.DB,
        `INSERT INTO item_sites(owner_id,item_id,source,facts_json)
          SELECT owner_id,id,?,? FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'
          ON CONFLICT(owner_id,item_id) DO UPDATE SET source=excluded.source,facts_json=excluded.facts_json`,
        source,
        JSON.stringify(read),
        itemId,
        owner
      );
    })
  );
  if (writes.length) await atomicOwnerWrite(env, owner, writes, generation);
  return facts;
}

async function addBylines(c: Context<AppEnv>, body: unknown) {
  const items = writtenIn(body);
  if (!items.length) return;
  const { env } = c;
  const owner = c.get('principal').userId;
  const [people, sources] = await Promise.all([
    knownPeople(env, owner),
    // Read here because a Home card leaves it out, and both must say the same.
    shownField(env, owner, [...new Set(items.map((item) => item.id))], 'source'),
  ]);
  if (!people.length) return;
  const decide = ({ id, content }: Shown, facts: PageFacts) => {
    const source = sources.get(id)?.value_json;
    return bylineOf({ ...content, source: source ? JSON.parse(source) : undefined }, people, facts);
  };
  // The page itself is asked only where it can change the answer.
  const first = items.map((item) => ({ item, found: decide(item, NO_FACTS) }));
  const asks = ({ item, found }: (typeof first)[number]) =>
    found?.kind !== 'person' && (!!found || mayAsk(item.content, people));
  const facts = await pageFacts(env, owner, [
    ...new Set(first.filter(asks).map(({ item }) => item.id)),
  ]);
  const decided = first.flatMap((entry) => {
    const page = facts.get(entry.item.id);
    const found = asks(entry) ? page && decide(entry.item, page) : entry.found;
    return found ? [{ item: entry.item, found }] : [];
  });
  const avatars = await xAvatars(
    env,
    decided.flatMap(({ found }) => (found.kind === 'person' ? (xHandleOf(found.person) ?? []) : []))
  );
  const image = imageFor(c);
  await Promise.all(
    decided.map(async ({ item, found }) => {
      if (found.kind === 'site') {
        item.content.byline = {
          kind: found.kind,
          name: found.name,
          imageUrl: await image(found.image && `${item.id}\n${found.image}`),
          personId: null,
        };
        return;
      }
      const { person } = found;
      // The picture People shows: their X avatar first.
      const avatar = avatars.get(xHandleOf(person) ?? '');
      item.content.byline = {
        kind: found.kind,
        name: person.name,
        imageUrl: await image(avatar || person.image),
        personId: personId(person.key),
      };
    })
  );
}

/**
 * `clientImages` for responses that carry the owner's own items: also says who the written ones are
 * shown as being by. Agents and exports (raw images) get items as stored.
 */
export async function shownItems<T>(c: Context<AppEnv>, body: T): Promise<T> {
  if (c.req.header(RAW_IMAGES_HEADER) !== '1')
    // An item is worth more than its byline: without one its creator line stands.
    await addBylines(c, body).catch((error) =>
      console.warn(JSON.stringify({ event: 'bylines_failed', ...diagnostic(error) }))
    );
  return clientImages(c, body);
}

/**
 * Who the reader names under the title, where that adds to the stored creator line: the picture
 * beside it (`authorPictureOf`), and for a page that names nobody, the person whose own site it is,
 * as under the title. The article is worth more than either: a failure leaves them out.
 */
export async function readerAuthor(
  c: Context<AppEnv>,
  itemId: string,
  content: Record<string, unknown>
): Promise<{ creator?: string; creatorImageUrl?: string }> {
  try {
    const { env } = c;
    const owner = c.get('principal').userId;
    const [people, facts] = await Promise.all([
      knownPeople(env, owner),
      pageFacts(env, owner, [itemId]),
    ]);
    const creator = creatorNameOf(content.creator);
    if (!creator) {
      const byline = bylineOf(content, people, facts.get(itemId));
      if (byline?.kind !== 'person') return {};
      const { person } = byline;
      const handle = xHandleOf(person);
      const avatar = handle && (await xAvatars(env, [handle])).get(handle);
      const creatorImageUrl = await imageFor(c)(avatar || person.image);
      return { creator: person.name, ...(creatorImageUrl ? { creatorImageUrl } : {}) };
    }
    const handles = new Map<Person, string>();
    for (const person of people) {
      const handle = xHandleOf(person);
      if (handle && isBy(creator, person)) handles.set(person, handle);
    }
    const avatars = await xAvatars(env, [...handles.values()]);
    const picture = authorPictureOf(
      content,
      people,
      (person) => avatars.get(handles.get(person) ?? ''),
      facts.get(itemId)
    );
    // One stored with this item goes through its image proxy, as every item picture does.
    const reference =
      picture && picture === content.creatorImageUrl ? `${itemId}\n${picture}` : picture;
    const creatorImageUrl = await imageFor(c)(reference);
    return creatorImageUrl ? { creatorImageUrl } : {};
  } catch (error) {
    console.warn(JSON.stringify({ event: 'reader_author_failed', ...diagnostic(error) }));
    return {};
  }
}
