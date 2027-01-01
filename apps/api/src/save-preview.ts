import { z } from 'zod4';
import { amazonProduct, amazonShortLink, kindleShare } from './amazon';
import { acquireBudget, budgetScope, releaseBudget } from './budgets';
import { creatorRecordFor } from './creators';
import { readingMinutes } from './reading-time';
import { creatorImageReference, personalContentIdentity } from './identity';
import { getItem, saveSchema } from './items';
import { id, stmt } from './lib';
import { ProviderError, rateLimitSeconds } from './remote';
import { extractSpotify } from './providers/spotify';
import { extractWeb, type Extraction } from './providers/web';
import { extractX, xRequest } from './providers/x';
import { extractYouTube, youtubeEmbedMetadata } from './providers/youtube';
import { hasYouTubeApi, youtubeApiExtraction } from './providers/youtube-api';
import type { ContributionInput } from './enrichment';
import type { Identity } from './identity';
import type { Env, PersonalRow } from './types';

/**
 * `POST /v1/saves/preview`: what a share sheet shows before the user saves.
 *
 * Read-only by contract: it creates no item, content row, save occurrence, job, contribution
 * or idempotency receipt. The only writes are the shared provider budget lease taken around an
 * upstream fetch (so a preview obeys the same per-provider cooldowns and serialization as
 * enrichment, and a 429 it receives sets the same cooldown) and, for YouTube through the Data
 * API, the shared public creator record that adapter already maintains.
 */
export const savePreviewSchema = z
  .object({
    url: saveSchema.shape.url,
    // Text the source app shared alongside the URL. Only a fallback; never stored.
    sharedText: z.string().max(20000).optional(),
  })
  .strict();
export type SavePreviewInput = z.infer<typeof savePreviewSchema>;

/** A share sheet is waiting: an upstream fetch that takes longer than this yields nulls. */
export const PREVIEW_FETCH_TIMEOUT_MS = 4000;

export interface SavePreview {
  preview: {
    url: string;
    platform: string;
    type: string;
    title: string | null;
    creator: string | null;
    creatorImageUrl: string | null;
    thumbnailUrl: string | null;
    siteName: string | null;
    description: string | null;
    durationSeconds: number | null;
    readingTimeMinutes: number | null;
  };
  existing: { itemId: string; status: string; archived: boolean } | null;
}

type Fields = Record<string, unknown>;
const text = (value: unknown) =>
  typeof value === 'string' && value.trim() ? value.trim() : undefined;
const creatorName = (value: unknown) =>
  text(value) ??
  (value && typeof value === 'object' ? text((value as { name?: unknown }).name) : undefined);
const number = (value: unknown) =>
  typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : undefined;
const platformNames: Record<string, string> = {
  youtube: 'YouTube',
  spotify: 'Spotify',
  x: 'X',
  substack: 'Substack',
  overcast: 'Overcast',
  castro: 'Castro',
};

/** Extraction output is ordered by preference; the first contribution of a field is shown. */
function fieldsOf(contributions: ContributionInput[]): Fields {
  const fields: Fields = {};
  for (const contribution of contributions)
    if (!Object.hasOwn(fields, contribution.field)) fields[contribution.field] = contribution.value;
  return fields;
}

function project(
  identity: Identity,
  type: string,
  fields: Fields,
  sharedText?: string,
  images: { thumbnail?: string; creatorImageUrl?: string } = {}
) {
  const source =
    fields.source && typeof fields.source === 'object'
      ? (fields.source as { name?: unknown; kind?: unknown })
      : undefined;
  const publication = source?.kind === 'publication' ? text(source.name) : undefined;
  let title = text(fields.title);
  let description = text(fields.description);
  // Fallback only: e.g. a post's text when the platform could not be read.
  const shared = sharedText
    ?.replace(/https?:\/\/\S+/g, ' ')
    .replace(/[ \t]+/g, ' ')
    .trim();
  if (shared) {
    if (!title)
      title = shared
        .split('\n')
        .map((line) => line.trim())
        .find(Boolean)
        ?.slice(0, 200);
    if (!description && shared !== title) description = shared.slice(0, 2000);
  }
  return {
    url: identity.url,
    platform: identity.platform,
    type,
    title: title ?? null,
    creator: creatorName(fields.creator) ?? null,
    // Proxy references for an existing item's stored images; otherwise public https only.
    creatorImageUrl:
      images.creatorImageUrl ?? creatorImageReference(fields.creatorImageUrl) ?? null,
    thumbnailUrl: images.thumbnail ?? creatorImageReference(fields.thumbnail) ?? null,
    siteName:
      publication ??
      platformNames[identity.platform] ??
      (amazonShortLink(identity.url) || amazonProduct(identity.url) ? 'Amazon' : undefined) ??
      new URL(identity.url).hostname.replace(/^www\./, ''),
    description: description ?? null,
    durationSeconds: number(fields.durationSeconds) ?? null,
    readingTimeMinutes:
      readingMinutes(type, fields.article as { text?: string; coverage?: string } | undefined) ??
      null,
  };
}

const xPreviewParams = {
  'tweet.fields': 'created_at,author_id,note_tweet,attachments',
  expansions: 'author_id,attachments.media_keys',
  'user.fields': 'name,username,profile_image_url',
  'media.fields': 'type,url,preview_image_url',
};
/** One post lookup; the full thread crawl stays with enrichment after the save. */
async function xPostPreview(env: Env, identity: Identity): Promise<ContributionInput[]> {
  const result = await xRequest<{
    data?: { id: string; text: string; author_id?: string; note_tweet?: { text: string } };
    includes?: {
      users?: { id: string; name: string; username: string; profile_image_url?: string }[];
      media?: { url?: string; preview_image_url?: string }[];
    };
  }>(env, `tweets/${identity.externalId}`, xPreviewParams);
  const post = result.data;
  if (!post?.id) throw new ProviderError('x_post_unavailable', false);
  const body = post.note_tweet?.text ?? post.text;
  const author = result.includes?.users?.find((user) => user.id === post.author_id);
  const media = result.includes?.media?.find((m) => m.preview_image_url ?? m.url);
  const provenance = { sourceUrl: identity.url, method: 'x-api', inputContributionIds: [] };
  return (
    [
      ['title', body.slice(0, 200)],
      ['description', body],
      ['creator', author?.name],
      ['creatorImageUrl', author?.profile_image_url],
      ['thumbnail', media?.preview_image_url ?? media?.url],
    ] as [ContributionInput['field'], unknown][]
  )
    .filter(([, value]) => value)
    .map(([field, value]) => ({ field, value, category: 'source', provenance }));
}

/** The same budget scope enrichment would use for this reference. */
async function previewScope(env: Env, owner: string, identity: Identity) {
  const scope = budgetScope(identity.url);
  return ['provider:youtube:watch', 'provider:youtube:channel'].includes(scope) &&
    (await hasYouTubeApi(env, owner))
    ? 'provider:youtube:api'
    : scope;
}

async function extract(
  env: Env,
  owner: string,
  identity: Identity
): Promise<Pick<Extraction, 'contributions' | 'incomplete'>> {
  if (identity.platform === 'spotify') return extractSpotify(env, identity.url);
  if (identity.platform === 'x')
    return identity.kind === 'post'
      ? { contributions: await xPostPreview(env, identity) }
      : extractX(env, identity.url);
  if (identity.platform === 'youtube') {
    // A video preview needs neither the watch page nor captions.
    if (identity.kind === 'video')
      return (await hasYouTubeApi(env, owner))
        ? await youtubeApiExtraction(env, owner, identity.url)
        : await youtubeEmbedMetadata(identity.url);
    return extractYouTube(env, identity.url, owner);
  }
  const web = await extractWeb(identity.url);
  // A share link that only names a product: the sheet shows the product.
  return !web.contributions.length && web.resolvedUrl && amazonProduct(web.resolvedUrl)
    ? extractWeb(web.resolvedUrl)
    : web;
}

/**
 * Fetches metadata with the provider adapters enrichment uses, holding the same budget lease.
 * Any failure, a held lease, a cooldown or the time cap returns null; the save is unaffected.
 */
async function fetchFields(
  env: Env,
  owner: string,
  identity: Identity,
  waitUntil: (promise: Promise<unknown>) => void,
  timeoutMs: number
): Promise<Fields | null> {
  let scope: string;
  try {
    scope = await previewScope(env, owner, identity);
  } catch {
    return null;
  }
  const lease = id('previewlease');
  const budget = await acquireBudget(env, scope, lease);
  if (!budget.acquired) return null;
  const work = extract(env, owner, identity).then(
    async ({ contributions, incomplete }) => {
      await releaseBudget(env, scope, lease, rateLimitSeconds(incomplete));
      return fieldsOf(contributions);
    },
    async (error) => {
      await releaseBudget(
        env,
        scope,
        lease,
        error instanceof ProviderError && error.code === 'rate_limited'
          ? error.retryAfterSeconds
          : undefined
      );
      return null;
    }
  );
  // The lease is released when the fetch settles, even after the response has been sent.
  waitUntil(work);
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      work,
      new Promise<null>((resolve) => {
        timer = setTimeout(() => resolve(null), timeoutMs);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

export async function savePreview(
  env: Env,
  owner: string,
  input: SavePreviewInput,
  options: {
    waitUntil: (promise: Promise<unknown>) => void;
    /** Item response image rewriting (`clientImages`); returns only the values it rewrote. */
    itemImages?: (
      itemId: string,
      stored: { thumbnail?: string; creatorImageUrl?: string }
    ) => Promise<{ thumbnail?: string; creatorImageUrl?: string }>;
    timeoutMs?: number;
  }
): Promise<SavePreview> {
  // Same resolution and validation as POST /v1/saves, including canonical aliases.
  const { content, itemId } = await personalContentIdentity(env, owner, input.url);
  const row = await stmt(
    env.DB,
    'SELECT status,archived FROM personal_items WHERE id=? AND owner_id=?',
    itemId,
    owner
  ).first<Pick<PersonalRow, 'status' | 'archived'>>();
  const existing =
    row && row.status !== 'deleted'
      ? { itemId, status: row.status, archived: !!row.archived }
      : null;
  if (existing) {
    const item = await getItem(env, owner, itemId, ['article']);
    // Zine's own metadata wins once enrichment has produced a title.
    if (text(item.content.title)) {
      const stored = {
        thumbnail: text(item.content.thumbnail),
        creatorImageUrl: text(item.content.creatorImageUrl),
      };
      const images = (await options.itemImages?.(itemId, stored)) ?? {};
      return {
        preview: project(content, item.content.type, item.content, input.sharedText, images),
        existing,
      };
    }
  }
  const fetched =
    (await fetchFields(
      env,
      owner,
      content,
      options.waitUntil,
      options.timeoutMs ?? PREVIEW_FETCH_TIMEOUT_MS
    )) ?? {};
  // A YouTube creator's shared avatar record is already known for many channels.
  if (content.platform === 'youtube' && !fetched.creatorImageUrl) {
    const record = await creatorRecordFor(
      env,
      { platform: content.platform, canonical_url: content.url },
      fetched.source
    );
    if (record) fetched.creatorImageUrl = record.image_url;
  }
  // Kindle's share text names the book, for when Amazon's page could not be read.
  const kindle =
    !text(fetched.title) && (amazonShortLink(content.url) || amazonProduct(content.url))
      ? kindleShare(input.sharedText)
      : undefined;
  if (kindle) Object.assign(fetched, { type: 'book', title: kindle.title, creator: kindle.author });
  const type = fetched.type === 'book' ? 'book' : content.kind;
  return {
    preview: project(content, type, fetched, kindle ? undefined : input.sharedText),
    existing,
  };
}
