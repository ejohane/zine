import { bookRoutes } from './books';
import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { matchedRoutes } from 'hono/route';
import { recordRequest } from './metrics';
import { z } from 'zod4';
import { authenticate } from './auth';
import { authorizeScopes } from './permissions';
import { recentlyOpened, recordOpen, saveOpenedStarter } from './opens';
import { activityRoutes, activitySource, openContextSchema, reportedAt } from './activity';
import { accountRequestUsage, UsageLimitError } from './usage';
import { ApiError, canonicalItemId, id, parseBody } from './lib';
import {
  deleteItem,
  getItem,
  patchItem,
  patchItemSchema,
  progressSchema,
  save,
  saveSchema,
  updateProgress,
} from './items';
import {
  getHome,
  homePickQuerySchema,
  pickForMe,
  homeCandidates,
  homeCandidatesQuerySchema,
  homeDraftInputSchema,
  homePublishSchema,
  publishHome,
  withReadingFacts,
} from './home';
import { homeMoodQuerySchema, moodForMe } from './mood';
import { personalRoutes } from './personal';
import { relationshipRoutes } from './relationships';
import { reconciliationRoutes } from './reconciliation';
import { enrichmentRoutes } from './enrichment';
import {
  filterSchema,
  ITEM_ORDERS,
  ITEM_SORTS,
  listItems,
  listTags,
  material,
  searchItems,
  searchSchema,
} from './query';
import { savePreview, savePreviewSchema } from './save-preview';
import { readerDocument } from './reader-document';
import { creatorQuerySchema, libraryOverview, libraryQuerySchema, listCreators } from './library';
import { followRoutes } from './follow';
import { subscriptionRoutes } from './subscriptions';
import { queue, scheduled, dispatchOutbox } from './jobs';
import { memberRoutes } from './members';
import { portabilityRoutes } from './portability';
import { connectionRoutes } from './connections';
import { importRoutes } from './imports';
import { accessRoutes } from './access';
import { operationsRoutes, receiveCloudflareAlert, sameSecret } from './operations';
import { deviceRoutes } from './push';
import { statsRoutes } from './stats';
import { adminRoutes, isAdmin, requireAdmin } from './admin';
import { adminPage } from './admin-page';
import { eventRoutes } from './events';
import { circleRoutes, sharedZine, zineRoutes } from './zines';
import { itemShareRoutes, sharedItem } from './item-shares';
import { peopleRoutes } from './people';
import { authorPicture, shownItems } from './bylines';
import { inspector } from './inspector';
import { ProviderError } from './remote';
import { diagnostic } from './diagnostics';
import { mcpHandler } from './mcp';
import { oauthChallenge, protectedResourceMetadata } from './oauth';
import { openApiDocument } from './openapi';
import { apiReference } from './docs';
import {
  clientImages,
  imageProxy,
  personPhotoProxy,
  RAW_IMAGES_HEADER,
  xAvatarProxy,
} from './image-proxy';
import { architectureGuide } from './architecture';
import type { AppEnv } from './types';
import type { ContentfulStatusCode } from 'hono/utils/http-status';

export const app = new Hono<AppEnv>();
app.use('*', async (c, next) => {
  const started = Date.now();
  c.set('requestId', id('req'));
  c.header('X-Request-Id', c.get('requestId'));
  c.header('X-Content-Type-Options', 'nosniff');
  c.header('Referrer-Policy', 'no-referrer');
  c.header('Cache-Control', 'no-store');
  await next();
  // The route template, never the path: paths carry item ids and image handles.
  const route = matchedRoutes(c)
    .filter((r) => r.method !== 'ALL')
    .at(-1);
  recordRequest(c.env, {
    route: route ? `${c.req.method} ${route.path}` : `${c.req.method} unmatched`,
    status: c.res.status,
    ms: Date.now() - started,
    source: c.get('principal') ? activitySource(c.get('principal').contributor) : 'anonymous',
    requestId: c.get('requestId'),
  });
});
app.use('/v1/*', async (c, next) => {
  const origin = c.req.header('origin');
  const allowed =
    c.env.ALLOWED_ORIGINS?.split(',')
      .map((v) => v.trim())
      .filter(Boolean) ?? [];
  if (origin && !allowed.includes(origin))
    throw new ApiError(403, 'origin_not_allowed', 'Origin is not allowed');
  return cors({
    origin: (origin) => (allowed.includes(origin) ? origin : undefined),
    allowMethods: ['GET', 'POST', 'PATCH', 'PUT', 'DELETE', 'OPTIONS'],
    allowHeaders: ['Authorization', 'Content-Type', 'Idempotency-Key'],
    exposeHeaders: [
      'X-Request-Id',
      'Idempotency-Replayed',
      'X-Zine-Canonical-Item',
      'Retry-After',
      'X-Usage-Reset-At',
      'Content-Location',
    ],
    maxAge: 600,
  })(c, next);
});
app.get('/health', async (c) => {
  await c.env.DB.prepare('SELECT 1').first();
  return c.json({
    service: 'zine-api',
    status: 'ok',
    version: '0.1.0',
    deploymentId: c.env.DEPLOYMENT?.id ?? 'local',
    releaseSha: c.env.RELEASE_SHA ?? 'unreleased',
  });
});
// Cloudflare Notifications webhook for monitors: authenticated by the shared secret Cloudflare
// sends as `cf-webhook-auth`, not a bearer token. See docs/observability.md.
app.post('/hooks/cloudflare-alerts', async (c) => {
  if (!(await sameSecret(c.req.header('cf-webhook-auth'), c.env.CLOUDFLARE_ALERT_SECRET)))
    throw new ApiError(401, 'invalid_webhook_secret', 'Unknown webhook');
  return c.json(await receiveCloudflareAlert(c.env, await c.req.json().catch(() => ({}))));
});
app.get('/', (c) => c.html(inspector(c.env, crypto.randomUUID())));
// Public shell only: the page holds no data and reads /v1/admin/* with the admin's own session.
app.get('/admin', (c) => {
  c.header('Cache-Control', 'no-store');
  c.header('X-Robots-Tag', 'noindex');
  return c.html(adminPage(c.env, crypto.randomUUID()));
});
app.get('/openapi.json', (c) => c.json(openApiDocument()));
app.get('/docs', (c) => c.html(apiReference()));
app.get('/architecture', (c) => c.html(architectureGuide()));
// Public by design: an <img> cannot send a bearer token. The route only ever fetches the
// image already stored for that item, never a caller-supplied URL (see image-proxy.ts).
app.get('/v1/img/items/:itemId/:kind', imageProxy);
// Public for the same reason: a person's photo found on the web, from the shared People profiles.
app.get('/v1/img/people/:key', personPhotoProxy);
app.get('/v1/img/x/:handle', xAvatarProxy);
// Public by design: a published zine is for anyone holding its link (see zines.ts).
app.get('/v1/shared/zines/:slug', async (c) =>
  c.json(await clientImages(c, await sharedZine(c.env, c.req.param('slug'))))
);
// Public by design: a shared item is for anyone holding its link (see item-shares.ts).
app.get('/v1/shared/items/:code', async (c) =>
  c.json(await clientImages(c, await sharedItem(c.env, c.req.param('code'))))
);
app.use('/v1/*', authenticate);
app.use('/v1/*', accountRequestUsage);
app.use('/v1/*', authorizeScopes);
app.use('/v1/*', async (c, next) => {
  const matches = [...c.req.path.matchAll(/\/items\/(itm_[a-f0-9]+)(?=\/|$)/g)];
  let path = c.req.path;
  let canonical: string | undefined;
  for (const match of matches) {
    const resolved = await canonicalItemId(c.env, c.get('principal').userId, match[1]);
    if (resolved !== match[1]) {
      path = path.replace(match[0], `/items/${resolved}`);
      canonical = resolved;
    }
  }
  if (canonical) {
    const url = new URL(c.req.url);
    url.pathname = path;
    const response = await app.fetch(new Request(url, c.req.raw), c.env, c.executionCtx);
    const requestId = response.headers.get('x-request-id');
    if (requestId) {
      c.set('requestId', requestId);
      c.header('X-Request-Id', requestId);
    }
    c.header('X-Zine-Canonical-Item', canonical);
    c.header('Content-Location', url.toString());
    return response;
  }
  await next();
});
// MCP clients discover Clerk OAuth here (RFC 9728), then sign in; see src/oauth.ts.
for (const path of [
  '/.well-known/oauth-protected-resource',
  '/.well-known/oauth-protected-resource/mcp',
])
  app.get(path, (c) => {
    const metadata = protectedResourceMetadata(c.env);
    if (!metadata) throw new ApiError(404, 'not_found', 'Route not found');
    c.header('Access-Control-Allow-Origin', '*');
    return c.json(metadata);
  });
app.use('/mcp', async (c, next) => {
  await next();
  const challenge = c.res.status === 401 ? oauthChallenge(c.env) : null;
  if (challenge) c.res.headers.set('WWW-Authenticate', challenge);
});
app.use('/mcp', authenticate);
app.use('/mcp', accountRequestUsage);
app.all('/mcp', async (c) => {
  const origin = c.req.header('origin');
  if (
    origin &&
    !c.env.ALLOWED_ORIGINS.split(',')
      .map((value) => value.trim())
      .includes(origin)
  )
    throw new ApiError(403, 'origin_not_allowed', 'Origin is not allowed');
  const handler = mcpHandler(async (path, method = 'GET', body, key) =>
    app.fetch(
      new Request(`https://api-next.myzine.app${path}`, {
        method,
        headers: {
          authorization: c.req.header('authorization')!,
          // Agents receive the original source URLs, not browser proxy references.
          [RAW_IMAGES_HEADER]: '1',
          ...(body === undefined ? {} : { 'content-type': 'application/json' }),
          ...(key ? { 'idempotency-key': key } : {}),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      }),
      c.env,
      c.executionCtx
    )
  );
  return handler.fetch(c.req.raw);
});
app.get('/v1/me', (c) =>
  c.json({
    id: c.get('principal').userId,
    contributor: c.get('principal').contributor,
    scopes: c.get('principal').scopes ?? null,
    admin: isAdmin(c.env, c.get('principal').userId),
  })
);
app.post('/v1/saves', async (c) => {
  const result = await save(
    c.env,
    c.get('principal'),
    await parseBody(c.req.raw, saveSchema),
    c.req.header('idempotency-key')
  );
  if (result.replayed) c.header('Idempotency-Replayed', 'true');
  if (!result.replayed) c.executionCtx.waitUntil(dispatchOutbox(c.env, c.get('principal').userId));
  // The stored idempotency response keeps original URLs; only this response is rewritten.
  return c.json(await clientImages(c, result.body), result.status as ContentfulStatusCode);
});
// Read-only: resolves like a save, writes no item, receipt or job (see save-preview.ts).
app.post('/v1/saves/preview', async (c) =>
  c.json(
    await savePreview(
      c.env,
      c.get('principal').userId,
      await parseBody(c.req.raw, savePreviewSchema),
      {
        waitUntil: (promise) => c.executionCtx.waitUntil(promise),
        itemImages: async (itemId, stored) => {
          const { content } = await clientImages(c, { id: itemId, content: stored });
          return Object.fromEntries(
            (Object.keys(stored) as (keyof typeof stored)[])
              .filter((key) => content[key] !== stored[key])
              .map((key) => [key, content[key]])
          );
        },
      }
    )
  )
);
app.get('/v1/tags', async (c) => c.json(await listTags(c.env, c.get('principal').userId)));
// The Library and creator pages (`src/library.ts`). A creator's image is the creator image
// of one of their items, so it goes through that item's image proxy like item JSON does.
app.get('/v1/creators', async (c) => {
  const q = c.req.query();
  const query = creatorQuerySchema.parse({
    limit: q.limit,
    cursor: q.cursor,
    sort: q.sort,
    name: q.name,
    q: q.q,
    types: q.type,
    saved: q.saved,
  });
  return c.json(
    await listCreators(c.env, c.get('principal').userId, query, async (itemId, stored) => {
      const { content } = await clientImages(c, {
        id: itemId,
        content: { creatorImageUrl: stored },
      });
      return content.creatorImageUrl;
    })
  );
});
app.get('/v1/library', async (c) =>
  c.json(
    await libraryOverview(
      c.env,
      c.get('principal').userId,
      libraryQuerySchema.parse({ types: c.req.query('type') }).types
    )
  )
);
app.get('/v1/home', async (c) =>
  c.json(await shownItems(c, await getHome(c.env, c.get('principal').userId)))
);
app.get('/v1/home/pick', async (c) =>
  c.json(
    await shownItems(
      c,
      await pickForMe(c.env, c.get('principal').userId, homePickQuerySchema.parse(c.req.query()))
    )
  )
);
app.get('/v1/home/mood', async (c) =>
  c.json(
    await clientImages(
      c,
      await moodForMe(c.env, c.get('principal').userId, homeMoodQuerySchema.parse(c.req.query()))
    )
  )
);
app.post('/v1/home/preview', async (c) =>
  c.json(
    await shownItems(
      c,
      await getHome(
        c.env,
        c.get('principal').userId,
        await parseBody(c.req.raw, homeDraftInputSchema)
      )
    )
  )
);
app.get('/v1/home/candidates', async (c) =>
  c.json(
    await homeCandidates(
      c.env,
      c.get('principal').userId,
      homeCandidatesQuerySchema.parse(c.req.query())
    )
  )
);
app.put('/v1/home/edition', async (c) =>
  c.json(
    await shownItems(
      c,
      await publishHome(
        c.env,
        c.get('principal').userId,
        await parseBody(c.req.raw, homePublishSchema),
        activitySource(c.get('principal').contributor)
      )
    )
  )
);
app.get('/v1/items', async (c) => {
  const q = c.req.query();
  const bool = (key: string) =>
    q[key] === undefined
      ? undefined
      : z
          .enum(['true', 'false'])
          .transform((v) => v === 'true')
          .parse(q[key]);
  const list = (key: string) => q[key]?.split(',').filter(Boolean);
  const filters = filterSchema.parse({
    status: q.status,
    archived: bool('archived'),
    types: list('type'),
    platforms: list('platform'),
    tags: list('tag'),
    tagMatch: q.tagMatch,
    collectionIds: list('collectionId'),
    subscriptionIds: list('subscriptionId'),
    sourceIds: list('sourceId'),
    creator: q.creator,
    completed: bool('completed'),
    started: bool('started'),
    savedAfter: q.savedAfter,
    savedBefore: q.savedBefore,
    url: q.url,
  });
  const limit = z.coerce.number().int().min(1).max(100).default(50).parse(q.limit);
  const order = z.enum(ITEM_ORDERS).optional().parse(q.order);
  const sort = z.enum(ITEM_SORTS).default('saved').parse(q.sort);
  const include = list('include') ?? [];
  if (include.some((value) => !['post', 'readMinutes'].includes(value)))
    throw new ApiError(422, 'invalid_include', 'Unsupported include field');
  return c.json(
    await shownItems(
      c,
      await listItems(c.env, c.get('principal').userId, filters, limit, q.cursor, order, {
        sort,
        postFacts: include.includes('post'),
        readMinutes: include.includes('readMinutes'),
        total: bool('total'),
      })
    )
  );
});
app.post('/v1/items/search', async (c) =>
  c.json(
    await shownItems(
      c,
      await searchItems(c.env, c.get('principal').userId, await parseBody(c.req.raw, searchSchema))
    )
  )
);
// Before `/v1/items/:itemId`, which would otherwise read "opened" as an id.
app.get('/v1/items/opened', async (c) => {
  const limit = z.coerce.number().int().min(1).max(50).default(20).parse(c.req.query('limit'));
  const include = c.req.query('include')?.split(',') ?? [];
  if (include.some((value) => !['finished', 'readMinutes'].includes(value)))
    throw new ApiError(422, 'invalid_include', 'Unsupported include field');
  return c.json(
    await shownItems(
      c,
      await recentlyOpened(c.env, c.get('principal').userId, limit, {
        includeFinished: include.includes('finished'),
        readingFacts: include.includes('readMinutes'),
      })
    )
  );
});
app.post('/v1/items/:itemId/opened', async (c) => {
  const principal = c.get('principal');
  // The body is optional: older apps send none.
  const context = c.req.header('content-type')?.includes('application/json')
    ? await parseBody(c.req.raw, openContextSchema)
    : {};
  const source = activitySource(principal.contributor);
  const at = context.openedAt ? reportedAt(context.openedAt) : undefined;
  const opened = await recordOpen(c.env, principal.userId, c.req.param('itemId'), at, {
    source,
    context,
  });
  // A starter item (docs/starter-edition.md) the reader opens becomes a save.
  await saveOpenedStarter(c.env, principal.userId, opened.itemId, source);
  return c.json(opened);
});
app.get('/v1/items/:itemId', async (c) => {
  const include = c.req.query('include')?.split(',') ?? [];
  if (
    include.some(
      (value) =>
        !['transcript', 'article', 'thread', 'raw', 'members', 'structuredData'].includes(value)
    )
  )
    throw new ApiError(422, 'invalid_include', 'Unsupported include field');
  // The article is always read, for its reading time and opening text (`withReadingFacts`);
  // it is returned only when asked for.
  const keepArticle = include.includes('article');
  const item = await getItem(
    c.env,
    c.get('principal').userId,
    c.req.param('itemId'),
    keepArticle ? include : [...include, 'article']
  );
  return c.json(await shownItems(c, withReadingFacts(item, keepArticle)));
});
app.patch('/v1/items/:itemId', async (c) =>
  c.json(
    await shownItems(
      c,
      await patchItem(
        c.env,
        c.get('principal').userId,
        c.req.param('itemId'),
        await parseBody(c.req.raw, patchItemSchema),
        activitySource(c.get('principal').contributor)
      )
    )
  )
);
app.delete('/v1/items/:itemId', async (c) => {
  await deleteItem(c.env, c.get('principal').userId, c.req.param('itemId'));
  return c.body(null, 204);
});
app.patch('/v1/items/:itemId/progress', async (c) =>
  c.json(
    await shownItems(
      c,
      await updateProgress(
        c.env,
        c.get('principal'),
        c.req.param('itemId'),
        await parseBody(c.req.raw, progressSchema)
      )
    )
  )
);
// The article laid out for the native reader; older saves are read from the source on demand.
app.get('/v1/items/:itemId/reader', async (c) =>
  c.json(
    await readerDocument(c.env, c.get('principal').userId, c.req.param('itemId'), {
      waitUntil: (promise) => c.executionCtx.waitUntil(promise),
      authorPicture: (itemId, content) => authorPicture(c, itemId, content),
    })
  )
);
for (const field of ['transcript', 'article', 'thread'] as const)
  app.get(`/v1/items/:itemId/${field}`, async (c) =>
    c.json(await material(c.env, c.get('principal').userId, c.req.param('itemId'), field))
  );
app.route('/v1', activityRoutes);
app.route('/v1', deviceRoutes);
// Per-account stats and status are admin-only (docs/admin.md); readers get 404.
app.use('/v1/stats', requireAdmin);
app.use('/v1/status', requireAdmin);
app.route('/v1', statsRoutes);
app.route('/v1', adminRoutes);
app.route('/v1', personalRoutes);
app.route('/v1', relationshipRoutes);
app.route('/v1', reconciliationRoutes);
app.route('/v1', enrichmentRoutes);
app.route('/v1', followRoutes);
app.route('/v1', subscriptionRoutes);
app.route('/v1', accessRoutes);
app.route('/v1', operationsRoutes);
app.route('/v1', eventRoutes);
app.route('/v1', connectionRoutes);
app.route('/v1', importRoutes);
app.route('/v1', portabilityRoutes);
app.route('/v1', memberRoutes);
app.route('/v1', zineRoutes);
app.route('/v1', itemShareRoutes);
app.route('/v1', bookRoutes);
app.route('/v1', circleRoutes);
app.route('/v1', peopleRoutes);
app.notFound((c) =>
  c.json(
    { error: { code: 'not_found', message: 'Route not found', requestId: c.get('requestId') } },
    404
  )
);
app.onError((error, c) => {
  if (error instanceof UsageLimitError) {
    c.header('Retry-After', String(error.retryAfterSeconds));
    c.header('X-Usage-Reset-At', error.resetAt);
  }
  if (error instanceof ApiError)
    return c.json(
      {
        error: {
          code: error.code,
          message: error.message,
          details: error.details,
          requestId: c.get('requestId'),
        },
      },
      error.status as ContentfulStatusCode
    );
  if (error instanceof z.ZodError)
    return c.json(
      {
        error: {
          code: 'validation_error',
          message: 'Invalid query parameters',
          details: error.issues.map(({ path, message }) => ({ path, message })),
          requestId: c.get('requestId'),
        },
      },
      422
    );
  if (error instanceof ProviderError)
    return c.json(
      {
        error: {
          code: error.code,
          message: 'The source could not be accessed with the current provider capabilities',
          retryable: error.retryable,
          requestId: c.get('requestId'),
        },
      },
      error.retryable ? 503 : 422
    );
  // Provider errors and database exceptions can contain private URLs or values.
  console.error(
    JSON.stringify({
      event: 'request_failed',
      requestId: c.get('requestId'),
      code: 'internal_error',
      diagnostic: diagnostic(error),
    })
  );
  return c.json(
    { error: { code: 'internal_error', message: 'Request failed', requestId: c.get('requestId') } },
    500
  );
});

export default { fetch: app.fetch, queue, scheduled };
