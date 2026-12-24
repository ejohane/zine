import { Hono } from 'hono';
import { z } from 'zod4';
import { clientImages } from './image-proxy';
import { followUrls } from './follow';
import { itemCards, type HomeCard } from './home';
import { creatorsOfItems } from './library';
import { ApiError, all, atomicOwnerWrite, id, now, parseBody, stmt } from './lib';
import type { AppEnv, Env } from './types';

/**
 * Zines: editions an owner builds, publishes and shares (docs/zines.md). A draft holds sections
 * of the owner's own item ids with an optional note on each. Publishing freezes a copy of the
 * cards behind a random link name; anyone holding the link reads that copy through
 * `GET /v1/shared/zines/{slug}` without signing in. Editing the draft never changes a published
 * copy until it is published again.
 */

export const ZINE_SECTIONS = 12;
export const ZINE_SECTION_ITEMS = 20;
export const ZINE_ITEMS = 120;
const DEFAULT_WEB_ORIGIN = 'https://myzine.app';

const itemId = z.string().regex(/^itm_[a-f0-9]+$/);
export const zineSectionSchema = z
  .object({
    id: z.string().trim().min(1).max(40),
    title: z.string().trim().min(1).max(100),
    layout: z.enum(['lead', 'rail', 'grid']).default('lead'),
    items: z
      .array(z.object({ itemId, note: z.string().trim().max(500).nullable().optional() }).strict())
      .max(ZINE_SECTION_ITEMS),
  })
  .strict();
export type ZineSection = z.infer<typeof zineSectionSchema>;

const sectionsSchema = z
  .array(zineSectionSchema)
  .max(ZINE_SECTIONS)
  .refine(
    (sections) => new Set(sections.map((section) => section.id)).size === sections.length,
    'Section ids must be unique'
  )
  .refine((sections) => {
    const ids = sections.flatMap((section) => section.items.map((item) => item.itemId));
    return ids.length <= ZINE_ITEMS && new Set(ids).size === ids.length;
  }, `A zine holds at most ${ZINE_ITEMS} items, each once`);

export const zineCreateSchema = z
  .object({
    title: z.string().trim().min(1).max(120),
    intro: z.string().trim().max(2000).nullable().optional(),
    sections: sectionsSchema.optional(),
  })
  .strict();
export const zineUpdateSchema = z
  .object({
    title: z.string().trim().min(1).max(120).optional(),
    intro: z.string().trim().max(2000).nullable().optional(),
    sections: sectionsSchema.optional(),
  })
  .strict()
  .refine((value) => Object.keys(value).length > 0, 'At least one change is required');
export const zinePublishSchema = z
  .object({
    /** Left out, the name on the earlier published copy stays; null clears it. */
    authorName: z.string().trim().min(1).max(80).nullable().optional(),
    /** Also make (or keep) the reusable public link. */
    public: z.boolean().optional(),
  })
  .strict();
export const inviteClaimSchema = z
  .object({ name: z.string().trim().min(1).max(80).nullable().optional() })
  .strict();

type ZineRow = {
  id: string;
  title: string;
  intro: string | null;
  sections_json: string;
  created_at: string;
  updated_at: string;
  published_slug: string | null;
  published_at: string | null;
};

const ZINE_COLUMNS =
  'id,title,intro,sections_json,created_at,updated_at,published_slug,published_at';

function webOrigin(env: Env) {
  return (env as Env & { PUBLIC_WEB_ORIGIN?: string }).PUBLIC_WEB_ORIGIN || DEFAULT_WEB_ORIGIN;
}

/** The link to send someone. */
export const zineLink = (env: Env, slug: string) => `${webOrigin(env)}/z/${slug}`;

function summary(env: Env, row: ZineRow) {
  const sections = JSON.parse(row.sections_json) as ZineSection[];
  const ids = sections.flatMap((section) => section.items.map((item) => item.itemId));
  return {
    id: row.id,
    title: row.title,
    intro: row.intro,
    itemCount: ids.length,
    sectionCount: sections.length,
    coverItemIds: ids.slice(0, 4),
    published: row.published_at
      ? {
          publishedAt: row.published_at,
          // The reusable public link, when the owner made one.
          slug: row.published_slug,
          url: row.published_slug ? zineLink(env, row.published_slug) : null,
        }
      : null,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

async function owned(env: Env, owner: string, zineId: string) {
  const row = await stmt(
    env.DB,
    `SELECT ${ZINE_COLUMNS} FROM zines WHERE id=? AND owner_id=?`,
    zineId,
    owner
  ).first<ZineRow>();
  if (!row) throw new ApiError(404, 'not_found', 'Zine not found');
  return row;
}

/** Every id must be one of the owner's items that still exists. */
async function assertOwnedItems(env: Env, owner: string, sections: ZineSection[]) {
  const ids = sections.flatMap((section) => section.items.map((item) => item.itemId));
  if (!ids.length) return;
  const found = await all<{ id: string }>(
    env.DB,
    `SELECT p.id FROM json_each(?) j CROSS JOIN personal_items p
      WHERE p.id=j.value AND p.owner_id=? AND p.status!='deleted'`,
    JSON.stringify(ids),
    owner
  );
  const known = new Set(found.map((row) => row.id));
  const missing = ids.filter((value) => !known.has(value));
  if (missing.length)
    throw new ApiError(422, 'unknown_items', 'Some items are not in your library', {
      itemIds: missing,
    });
}

/** The zine with its sections and, for each item that still exists, its card. */
async function detail(env: Env, owner: string, row: ZineRow) {
  const sections = JSON.parse(row.sections_json) as ZineSection[];
  const cards = await itemCards(
    env,
    owner,
    sections.flatMap((section) => section.items.map((item) => item.itemId))
  );
  return {
    ...summary(env, row),
    sections: sections.map((section) => ({
      ...section,
      items: section.items
        .filter((item) => cards.has(item.itemId))
        .map((item) => ({ itemId: item.itemId, note: item.note ?? null })),
    })),
    cards: Object.fromEntries(cards),
  };
}

/** A card as a reader sees it: what the item is, never the owner's state with it. */
function publicCard(card: HomeCard, note: string | null | undefined) {
  return {
    id: card.id,
    status: 'saved' as const,
    archived: false,
    savedAt: null,
    progress: { position: null, unit: null, completedAt: null, updatedAt: null },
    content: card.content,
    enrichment: card.enrichment,
    note: note || null,
  };
}

function slug() {
  const alphabet = 'abcdefghijkmnpqrstuvwxyz23456789';
  return [...crypto.getRandomValues(new Uint8Array(10))]
    .map((byte) => alphabet[byte % alphabet.length])
    .join('');
}

export const zineRoutes = new Hono<AppEnv>();

zineRoutes.get('/zines', async (c) => {
  const owner = c.get('principal').userId;
  const rows = await all<ZineRow>(
    c.env.DB,
    `SELECT ${ZINE_COLUMNS} FROM zines WHERE owner_id=? ORDER BY updated_at DESC,id LIMIT 100`,
    owner
  );
  return c.json({ zines: rows.map((row) => summary(c.env, row)) });
});

zineRoutes.post('/zines', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, zineCreateSchema);
  const sections = input.sections ?? [];
  await assertOwnedItems(c.env, owner, sections);
  const zineId = id('zin');
  const timestamp = now();
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      'INSERT INTO zines(id,owner_id,title,intro,sections_json,created_at,updated_at) VALUES(?,?,?,?,?,?,?)',
      zineId,
      owner,
      input.title,
      input.intro ?? null,
      JSON.stringify(sections),
      timestamp,
      timestamp
    ),
  ]);
  return c.json(
    await clientImages(c, await detail(c.env, owner, await owned(c.env, owner, zineId))),
    201
  );
});

zineRoutes.get('/zines/:zineId', async (c) => {
  const owner = c.get('principal').userId;
  return c.json(
    await clientImages(
      c,
      await detail(c.env, owner, await owned(c.env, owner, c.req.param('zineId')))
    )
  );
});

zineRoutes.patch('/zines/:zineId', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  const input = await parseBody(c.req.raw, zineUpdateSchema);
  const current = await owned(c.env, owner, zineId);
  if (input.sections) await assertOwnedItems(c.env, owner, input.sections);
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      'UPDATE zines SET title=?,intro=?,sections_json=?,updated_at=? WHERE id=? AND owner_id=?',
      input.title ?? current.title,
      input.intro !== undefined ? (input.intro ?? null) : current.intro,
      input.sections ? JSON.stringify(input.sections) : current.sections_json,
      now(),
      zineId,
      owner
    ),
  ]);
  return c.json(
    await clientImages(c, await detail(c.env, owner, await owned(c.env, owner, zineId)))
  );
});

zineRoutes.delete('/zines/:zineId', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  await owned(c.env, owner, zineId);
  await atomicOwnerWrite(c.env, owner, [
    stmt(c.env.DB, 'DELETE FROM zine_invites WHERE zine_id=? AND owner_id=?', zineId, owner),
    stmt(c.env.DB, 'DELETE FROM zines WHERE id=? AND owner_id=?', zineId, owner),
  ]);
  return c.body(null, 204);
});

/**
 * Freezes the draft as it is now. Sharing then happens by link: a personal link per person
 * (`/invites`), or the reusable public link (`public: true` here, or `/public-link`). Publishing
 * again replaces what every link shows and keeps the links.
 */
zineRoutes.post('/zines/:zineId/publish', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  const input = await parseBody(c.req.raw, zinePublishSchema);
  const row = await owned(c.env, owner, zineId);
  const sections = JSON.parse(row.sections_json) as ZineSection[];
  const cards = await itemCards(
    c.env,
    owner,
    sections.flatMap((section) => section.items.map((item) => item.itemId))
  );
  const shown = sections
    .map((section) => ({
      id: section.id,
      title: section.title,
      layout: section.layout,
      cards: section.items.flatMap((item) => {
        const card = cards.get(item.itemId);
        return card ? [publicCard(card, item.note)] : [];
      }),
    }))
    .filter((section) => section.cards.length > 0);
  if (!shown.length)
    throw new ApiError(422, 'zine_empty', 'Add something to the zine before publishing it');
  const timestamp = now();
  const link = row.published_slug ?? (input.public ? slug() : null);
  // Left out, the name on the earlier published copy stays, so an agent republishing keeps it.
  let authorName = input.authorName;
  if (authorName === undefined && row.published_at) {
    const previous = await stmt(
      c.env.DB,
      'SELECT published_json FROM zines WHERE id=? AND owner_id=?',
      zineId,
      owner
    ).first<{ published_json: string | null }>();
    authorName = previous?.published_json
      ? ((JSON.parse(previous.published_json) as Copy).author.name ?? null)
      : null;
  }
  const copy = {
    title: row.title,
    intro: row.intro,
    author: { name: authorName ?? null },
    publishedAt: timestamp,
    sections: shown,
  };
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      'UPDATE zines SET published_slug=?,published_at=?,published_json=? WHERE id=? AND owner_id=?',
      link,
      timestamp,
      JSON.stringify(copy),
      zineId,
      owner
    ),
  ]);
  return c.json(summary(c.env, await owned(c.env, owner, zineId)));
});

/** Every link stops working: the public one and each personal one. */
zineRoutes.post('/zines/:zineId/unpublish', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  await owned(c.env, owner, zineId);
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      'UPDATE zines SET published_slug=NULL,published_at=NULL,published_json=NULL WHERE id=? AND owner_id=?',
      zineId,
      owner
    ),
    stmt(c.env.DB, 'DELETE FROM zine_invites WHERE zine_id=? AND owner_id=?', zineId, owner),
  ]);
  return c.json(summary(c.env, await owned(c.env, owner, zineId)));
});

export const sharedZineSlug = /^[a-z0-9]{6,32}$/;

/** Makes the reusable public link if there is none. The zine must be published. */
zineRoutes.post('/zines/:zineId/public-link', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  const row = await owned(c.env, owner, zineId);
  if (!row.published_at)
    throw new ApiError(409, 'zine_not_published', 'Publish the zine before sharing it');
  if (!row.published_slug)
    await atomicOwnerWrite(c.env, owner, [
      stmt(
        c.env.DB,
        'UPDATE zines SET published_slug=? WHERE id=? AND owner_id=? AND published_slug IS NULL',
        slug(),
        zineId,
        owner
      ),
    ]);
  return c.json(summary(c.env, await owned(c.env, owner, zineId)));
});

/** The public link stops working; personal links keep working. */
zineRoutes.delete('/zines/:zineId/public-link', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  await owned(c.env, owner, zineId);
  await atomicOwnerWrite(c.env, owner, [
    stmt(c.env.DB, 'UPDATE zines SET published_slug=NULL WHERE id=? AND owner_id=?', zineId, owner),
  ]);
  return c.json(summary(c.env, await owned(c.env, owner, zineId)));
});

/**
 * A personal link for one person. It is spent the first time someone other than the owner opens
 * it signed in, and that puts the two of them in each other's circle.
 */
zineRoutes.post('/zines/:zineId/invites', async (c) => {
  const owner = c.get('principal').userId;
  const zineId = c.req.param('zineId');
  const row = await owned(c.env, owner, zineId);
  if (!row.published_at)
    throw new ApiError(409, 'zine_not_published', 'Publish the zine before sharing it');
  const code = slug();
  const timestamp = now();
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      'INSERT INTO zine_invites(code,zine_id,owner_id,created_at) VALUES(?,?,?,?)',
      code,
      zineId,
      owner,
      timestamp
    ),
  ]);
  return c.json({ code, url: zineLink(c.env, code), createdAt: timestamp }, 201);
});

type Copy = {
  title: string;
  intro: string | null;
  author: { name: string | null };
  publishedAt: string;
  sections: { id: string; title: string; layout: string; cards: { id: string }[] }[];
};

/** The published copy as readers get it: cards whose items were deleted since are left out. */
async function readerCopy(env: Env, json: string, link: string, kind: 'public' | 'invite') {
  const copy = JSON.parse(json) as Copy;
  const ids = copy.sections.flatMap((section) => section.cards.map((card) => card.id));
  const live = new Set(
    ids.length
      ? (
          await all<{ id: string }>(
            env.DB,
            "SELECT p.id FROM json_each(?) j CROSS JOIN personal_items p WHERE p.id=j.value AND p.status!='deleted'",
            JSON.stringify(ids)
          )
        ).map((found) => found.id)
      : []
  );
  return {
    ...copy,
    kind,
    slug: link,
    url: zineLink(env, link),
    sections: copy.sections
      .map((section) => ({ ...section, cards: section.cards.filter((card) => live.has(card.id)) }))
      .filter((section) => section.cards.length > 0),
  };
}

type InviteRow = {
  code: string;
  zine_id: string;
  owner_id: string;
  claimed_by: string | null;
  published_json: string | null;
};

async function invite(env: Env, code: string) {
  if (!sharedZineSlug.test(code)) return null;
  return stmt(
    env.DB,
    `SELECT i.code,i.zine_id,i.owner_id,i.claimed_by,z.published_json FROM zine_invites i
      JOIN zines z ON z.id=i.zine_id WHERE i.code=?`,
    code
  ).first<InviteRow>();
}

/** What a personal link shows before it is opened in the app: who it is from and what. */
function invitePreview(json: string, spent: boolean) {
  const copy = JSON.parse(json) as Copy;
  return { kind: 'invite' as const, title: copy.title, author: copy.author, spent };
}

/**
 * A link, for anyone holding it, without signing in. Public by design, like item images: the
 * copy carries no owner id and no personal state. A public link gives the zine; a personal link
 * gives only its title and author until it is opened signed in (`claimZineInvite`).
 */
export async function sharedZine(env: Env, link: string) {
  if (!sharedZineSlug.test(link)) throw new ApiError(404, 'not_found', 'Zine not found');
  const row = await stmt(
    env.DB,
    'SELECT published_json FROM zines WHERE published_slug=? AND published_json IS NOT NULL',
    link
  ).first<{ published_json: string }>();
  if (row) return readerCopy(env, row.published_json, link, 'public');
  const personal = await invite(env, link);
  if (!personal?.published_json) throw new ApiError(404, 'not_found', 'Zine not found');
  return invitePreview(personal.published_json, personal.claimed_by !== null);
}

/**
 * Opens a link signed in. A public link just gives the zine. A personal link is spent by the
 * first person other than its owner to open it, and puts the two in each other's circle; that
 * person can open it again, anyone else gets 410 `invite_spent` with who it is from.
 */
export async function claimZineInvite(
  env: Env,
  reader: string,
  link: string,
  input: z.infer<typeof inviteClaimSchema>
) {
  const personal = await invite(env, link);
  if (!personal) return sharedZine(env, link);
  if (!personal.published_json) throw new ApiError(404, 'not_found', 'Zine not found');
  const copy = await readerCopy(env, personal.published_json, link, 'invite');
  if (reader === personal.owner_id || personal.claimed_by === reader) return copy;
  if (personal.claimed_by)
    throw new ApiError(410, 'invite_spent', 'This link has already been used', {
      title: copy.title,
      authorName: copy.author.name,
    });
  const timestamp = now();
  const [claimed] = await env.DB.batch([
    stmt(
      env.DB,
      'UPDATE zine_invites SET claimed_by=?,claimed_at=? WHERE code=? AND claimed_by IS NULL',
      reader,
      timestamp,
      link
    ),
    stmt(
      env.DB,
      `INSERT INTO circle_members(owner_id,member_id,name,zine_id,joined_at)
        SELECT ?,?,?,?,? WHERE (SELECT claimed_by FROM zine_invites WHERE code=?)=?
        ON CONFLICT(owner_id,member_id) DO NOTHING`,
      personal.owner_id,
      reader,
      input.name ?? null,
      personal.zine_id,
      timestamp,
      link,
      reader
    ),
    stmt(
      env.DB,
      `INSERT INTO circle_members(owner_id,member_id,name,zine_id,joined_at)
        SELECT ?,?,?,?,? WHERE (SELECT claimed_by FROM zine_invites WHERE code=?)=?
        ON CONFLICT(owner_id,member_id) DO NOTHING`,
      reader,
      personal.owner_id,
      copy.author.name,
      personal.zine_id,
      timestamp,
      link,
      reader
    ),
  ]);
  if (!claimed.meta.changes) return claimZineInvite(env, reader, link, input);
  return copy;
}

/** The zine and its owner behind a link, public or personal; null when it is not published. */
async function linkTarget(env: Env, code: string) {
  if (!sharedZineSlug.test(code)) return null;
  const row = await stmt(
    env.DB,
    `SELECT id AS zineId,owner_id AS ownerId,published_json AS json FROM zines
      WHERE published_slug=? AND published_json IS NOT NULL
    UNION ALL
    SELECT z.id,z.owner_id,z.published_json FROM zine_invites i JOIN zines z ON z.id=i.zine_id
      WHERE i.code=? AND z.published_json IS NOT NULL
    LIMIT 1`,
    code,
    code
  ).first<{ zineId: string; ownerId: string; json: string }>();
  return row;
}

/**
 * Notes that a reader opened someone else's zine, so it shows under Zines in their Library.
 * The first open's time stays as when it was received; every open moves `opened_at`.
 */
export async function noteReceipt(env: Env, reader: string, code: string) {
  const target = await linkTarget(env, code);
  if (!target || target.ownerId === reader) return;
  const timestamp = now();
  await stmt(
    env.DB,
    `INSERT INTO zine_receipts(reader_id,zine_id,code,received_at,opened_at) VALUES(?,?,?,?,?)
      ON CONFLICT(reader_id,zine_id) DO UPDATE SET code=excluded.code,opened_at=excluded.opened_at`,
    reader,
    target.zineId,
    code,
    timestamp,
    timestamp
  ).run();
}

/** Zines others sent the reader that are still published, last received first. */
export async function receivedZines(env: Env, reader: string) {
  const rows = await all<{
    code: string;
    received_at: string;
    opened_at: string;
    json: string;
  }>(
    env.DB,
    `SELECT r.code,r.received_at,r.opened_at,z.published_json AS json FROM zine_receipts r
      JOIN zines z ON z.id=r.zine_id
      WHERE r.reader_id=? AND z.published_json IS NOT NULL
      ORDER BY r.received_at DESC LIMIT 50`,
    reader
  );
  return {
    zines: rows.map((row) => {
      const copy = JSON.parse(row.json) as Copy;
      const cards = copy.sections.flatMap((section) => section.cards);
      return {
        code: row.code,
        title: copy.title,
        intro: copy.intro,
        author: copy.author,
        publishedAt: copy.publishedAt,
        receivedAt: row.received_at,
        openedAt: row.opened_at,
        items: cards.length,
        coverItemId: cards[0]?.id ?? null,
        coverItemIds: cards.slice(0, 4).map((card) => card.id),
      };
    }),
  };
}

/**
 * Follows the sources behind a zine's cards for its reader: the shows, channels and publications
 * the sender's creator pages point to (their public addresses only). Only a reader who opened the
 * link (or anyone, for a public link) can do this.
 */
export async function followZineSources(
  env: Env,
  reader: string,
  code: string,
  send: (work: Promise<unknown>) => void
) {
  const target = await linkTarget(env, code);
  if (!target) throw new ApiError(404, 'not_found', 'Zine not found');
  const isPublic = await stmt(
    env.DB,
    'SELECT 1 AS yes FROM zines WHERE published_slug=? AND published_json IS NOT NULL',
    code
  ).first<number>('yes');
  if (!isPublic && target.ownerId !== reader) {
    const received = await stmt(
      env.DB,
      'SELECT 1 AS yes FROM zine_receipts WHERE reader_id=? AND code=?',
      reader,
      code
    ).first<number>('yes');
    if (!received) throw new ApiError(403, 'zine_not_opened', 'Open this zine before following it');
  }
  const copy = JSON.parse(target.json) as Copy;
  const ids = copy.sections.flatMap((section) => section.cards.map((card) => card.id));
  const creators = await creatorsOfItems(env, target.ownerId, ids);
  const urls = creators.flatMap((creator) =>
    creator.url && creator.platform !== 'x' ? [creator.url] : []
  );
  const result = await followUrls(env, reader, urls, send);
  return { creators: creators.length, ...result };
}

export const circleRoutes = new Hono<AppEnv>();
circleRoutes.post('/zine-links/:code/open', async (c) => {
  const reader = c.get('principal').userId;
  const code = c.req.param('code');
  const copy = await claimZineInvite(
    c.env,
    reader,
    code,
    await parseBody(c.req.raw, inviteClaimSchema)
  );
  await noteReceipt(c.env, reader, code).catch((error) =>
    console.warn(JSON.stringify({ event: 'zine_receipt_failed', message: String(error) }))
  );
  return c.json(await clientImages(c, copy));
});
circleRoutes.post('/zine-links/:code/follow', async (c) =>
  c.json(
    await followZineSources(c.env, c.get('principal').userId, c.req.param('code'), (work) =>
      c.executionCtx.waitUntil(work)
    )
  )
);
/** Zines others sent you that are still published (under Zines in the Library). */
circleRoutes.get('/zines-received', async (c) =>
  c.json(await receivedZines(c.env, c.get('principal').userId))
);
/** The people in your circle: everyone who opened a personal link of yours, or whose you opened. */
circleRoutes.get('/circle', async (c) =>
  c.json({
    members: await all(
      c.env.DB,
      'SELECT member_id AS memberId,name,zine_id AS zineId,joined_at AS joinedAt FROM circle_members WHERE owner_id=? ORDER BY joined_at DESC LIMIT 500',
      c.get('principal').userId
    ),
  })
);
