import { Hono } from 'hono';
import { z } from 'zod4';
import { itemCards, type HomeCard } from './home';
import { ApiError, canonicalItemId, now, stmt } from './lib';
import type { AppEnv, Env } from './types';

/**
 * Sharing one item by link (docs/item-shares.md). `POST /v1/items/{itemId}/share` gives the
 * owner a link, `https://myzine.app/s/{code}`, the same one each time for the same item. Anyone
 * holding it reads `GET /v1/shared/items/{code}` without signing in: the item's card as it is
 * now, without the owner's state (saved date, progress, status). Nothing is sent anywhere and
 * nobody is connected; the reader saves it to their own library if they want it.
 */

const DEFAULT_WEB_ORIGIN = 'https://myzine.app';
export const sharedItemCode = /^[a-z0-9]{6,32}$/;

export const itemShareSchema = z
  .object({
    /** The name shown with the link ("From Erik"). Left out, the earlier one stays. */
    authorName: z.string().trim().min(1).max(80).nullable().optional(),
  })
  .strict();

function webOrigin(env: Env) {
  return (env as Env & { PUBLIC_WEB_ORIGIN?: string }).PUBLIC_WEB_ORIGIN || DEFAULT_WEB_ORIGIN;
}

export const itemShareLink = (env: Env, code: string) => `${webOrigin(env)}/s/${code}`;

function code() {
  const alphabet = 'abcdefghijkmnpqrstuvwxyz23456789';
  return [...crypto.getRandomValues(new Uint8Array(10))]
    .map((byte) => alphabet[byte % alphabet.length])
    .join('');
}

/** A card as anyone sees it: what the item is, never the owner's state with it. */
function publicCard(card: HomeCard) {
  return {
    id: card.id,
    status: 'saved' as const,
    archived: false,
    savedAt: null,
    progress: { position: null, unit: null, completedAt: null, startedAt: null, updatedAt: null },
    content: card.content,
    enrichment: card.enrichment,
  };
}

type ShareRow = {
  code: string;
  owner_id: string;
  item_id: string;
  author_name: string | null;
  created_at: string;
};

async function optionalBody(request: Request) {
  const text = await request.text();
  if (!text.trim()) return {};
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    throw new ApiError(400, 'invalid_json', 'Body is not JSON');
  }
  const parsed = itemShareSchema.safeParse(value);
  if (!parsed.success)
    throw new ApiError(422, 'validation_failed', 'Invalid share', parsed.error.issues);
  return parsed.data;
}

export const itemShareRoutes = new Hono<AppEnv>();

itemShareRoutes.post('/items/:itemId/share', async (c) => {
  const owner = c.get('principal').userId;
  const itemId = c.req.param('itemId');
  const input = await optionalBody(c.req.raw);
  const cards = await itemCards(c.env, owner, [itemId]);
  if (!cards.has(itemId)) throw new ApiError(404, 'not_found', 'Item not found');
  const existing = await stmt(
    c.env.DB,
    'SELECT code,owner_id,item_id,author_name,created_at FROM item_shares WHERE owner_id=? AND item_id=?',
    owner,
    itemId
  ).first<ShareRow>();
  if (existing) {
    if (input.authorName !== undefined && input.authorName !== existing.author_name)
      await stmt(
        c.env.DB,
        'UPDATE item_shares SET author_name=? WHERE code=?',
        input.authorName,
        existing.code
      ).run();
    return c.json({
      code: existing.code,
      url: itemShareLink(c.env, existing.code),
      createdAt: existing.created_at,
    });
  }
  const created = { code: code(), createdAt: now() };
  // Two shares at once both try to insert; the loser reads the winner's link.
  await stmt(
    c.env.DB,
    'INSERT OR IGNORE INTO item_shares(code,owner_id,item_id,author_name,created_at) VALUES(?,?,?,?,?)',
    created.code,
    owner,
    itemId,
    input.authorName ?? null,
    created.createdAt
  ).run();
  const row = await stmt(
    c.env.DB,
    'SELECT code,created_at FROM item_shares WHERE owner_id=? AND item_id=?',
    owner,
    itemId
  ).first<{ code: string; created_at: string }>();
  if (!row) throw new ApiError(500, 'share_failed', 'The link could not be made');
  return c.json({
    code: row.code,
    url: itemShareLink(c.env, row.code),
    createdAt: row.created_at,
  });
});

/** What a link shows: the item's card as it is now. 404 once the item is deleted. */
export async function sharedItem(env: Env, link: string) {
  if (!sharedItemCode.test(link)) throw new ApiError(404, 'not_found', 'Link not found');
  const row = await stmt(
    env.DB,
    'SELECT code,owner_id,item_id,author_name,created_at FROM item_shares WHERE code=?',
    link
  ).first<ShareRow>();
  if (!row) throw new ApiError(404, 'not_found', 'Link not found');
  // An item merged into another since it was shared lives on as that one, so its link keeps
  // working; only a real deletion ends it.
  const itemId = await canonicalItemId(env, row.owner_id, row.item_id);
  const card = (await itemCards(env, row.owner_id, [itemId])).get(itemId);
  if (!card) throw new ApiError(404, 'not_found', 'Link not found');
  return {
    kind: 'item' as const,
    code: row.code,
    url: itemShareLink(env, row.code),
    author: { name: row.author_name },
    sharedAt: row.created_at,
    card: publicCard(card),
  };
}
