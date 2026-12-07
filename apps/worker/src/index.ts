import { backfillPodcastDestinations } from './rss/saved-player-destinations';
import { retryBookmarkEnrichment } from './enrichment/outbox';
/**
 * @zine/worker - Cloudflare Workers backend
 *
 * Hono application entry point with middleware and route configuration.
 */

import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { trpcServer } from '@hono/trpc-server';
import { handleArticleBodyDLQ, handleArticleBodyQueue } from './article-body/consumer';
import type { ArticleBodyQueueMessage } from './article-body/types';
import {
  ZINE_VERSION,
  TELEMETRY_CLIENT_REQUEST_HEADER,
  TELEMETRY_REQUEST_HEADER,
  TELEMETRY_TRACE_HEADER,
} from '@zine/shared';
import type { Bindings, Env } from './types';
import { pollProviderSubscriptions } from './polling/scheduler';
import { pollGmailNewsletters } from './newsletters/gmail';
import { pollRssFeeds } from './rss/service';
import { handleEnrichmentDLQ, handleEnrichmentQueue } from './enrichment/consumer';
import type { EnrichmentQueueMessage } from './enrichment/types';
import { pollXBookmarkSyncs } from './x-bookmarks/service';
import { handleSyncQueue } from './sync/consumer';
import { handleSyncDLQ } from './sync/dlq-consumer';
import type { SyncQueueMessage } from './sync/types';
import { logger } from './lib/logger';
import { resolveCorsOrigin } from './lib/cors';
import { createWorkerRequestTelemetry, getWorkerRelease } from './lib/telemetry';
import { authMiddleware } from './middleware/auth';
import authRoutes from './routes/auth';
import apiV1Routes from './routes/api-v1';
import { appRouter } from './trpc/router';
import { createContext } from './trpc/context';
import { getDependencyHealth, getQueueHealth } from './diagnostics/health';
import { backfillBookmarkEnrichment } from './admin/enrichment-backfill';
import { backfillArticleBodies } from './admin/article-body-backfill';
import {
  ArticleBodyCandidateRepairError,
  ArticleBodyCandidateRepairSchema,
  repairArticleBodyFromCandidate,
} from './admin/article-body-repair';

// Create Hono app with typed environment
const app = new Hono<Env>();

// Middleware

/**
 * Request ID generator middleware
 * Adds a unique request ID to each request for tracing
 */
app.use('*', async (c, next) => {
  const telemetry = createWorkerRequestTelemetry(c);

  c.set('requestId', telemetry.requestId);
  c.set('traceId', telemetry.traceId);
  c.set('clientRequestId', telemetry.clientRequestId);

  c.header(TELEMETRY_REQUEST_HEADER, telemetry.requestId);
  c.header(TELEMETRY_TRACE_HEADER, telemetry.traceId);
  if (telemetry.clientRequestId) {
    c.header(TELEMETRY_CLIENT_REQUEST_HEADER, telemetry.clientRequestId);
  }
  await next();
});

/**
 * Structured request logging middleware.
 */
app.use('*', async (c, next) => {
  const startedAt = Date.now();
  await next();

  logger.info('HTTP request completed', {
    service: 'worker',
    env: c.env.ENVIRONMENT || 'development',
    operation: 'http.request',
    event: 'http.request.completed',
    status: c.res.status >= 500 ? 'error' : 'ok',
    method: c.req.method,
    path: c.req.path,
    httpStatus: c.res.status,
    durationMs: Date.now() - startedAt,
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
    clientRequestId: c.get('clientRequestId'),
    release: getWorkerRelease(c.env),
  });
});

/**
 * CORS middleware - allow cross-origin requests
 *
 * Native iOS requests use URLSession and do not require CORS.
 * These origins serve local and deployed browser clients.
 */
app.use(
  '*',
  cors({
    origin: (origin, c) => resolveCorsOrigin(origin, c.env.ENVIRONMENT),
    allowMethods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
    allowHeaders: [
      'Content-Type',
      'Authorization',
      TELEMETRY_TRACE_HEADER,
      TELEMETRY_CLIENT_REQUEST_HEADER,
    ],
    exposeHeaders: [
      TELEMETRY_REQUEST_HEADER,
      TELEMETRY_TRACE_HEADER,
      TELEMETRY_CLIENT_REQUEST_HEADER,
    ],
    maxAge: 86400,
  })
);

// Service description (unauthenticated)

/**
 * GET /
 *
 * Plain description of the host so URL-categorization services and people who land on the
 * API root see what it is instead of a bare 404.
 */
app.get('/', (c) => {
  c.header('Cache-Control', 'public, max-age=3600');
  return c.html(`<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>Zine API</title>
    <meta name="description" content="API service for Zine, a personal reader for articles, videos, podcasts, and newsletters." />
    <meta name="robots" content="noindex" />
  </head>
  <body>
    <h1>Zine API</h1>
    <p>This host serves the API for <a href="https://myzine.app/about/">Zine</a>, a personal reader for articles, videos, podcasts, and newsletters.</p>
  </body>
</html>
`);
});

// Health Check (unauthenticated)

/**
 * GET /health
 *
 * Health check endpoint for monitoring and deployment verification.
 * Returns version, environment, and timestamp.
 */
app.get('/health', (c) => {
  return c.json({
    status: 'ok',
    service: 'worker',
    version: ZINE_VERSION,
    environment: c.env.ENVIRONMENT || 'development',
    timestamp: new Date().toISOString(),
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
    release: getWorkerRelease(c.env),
  });
});

app.get('/health/deps', async (c) => {
  const health = await getDependencyHealth(c.env);

  return c.json({
    ...health,
    service: 'worker',
    version: ZINE_VERSION,
    environment: c.env.ENVIRONMENT || 'development',
    timestamp: new Date().toISOString(),
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
    release: getWorkerRelease(c.env),
  });
});

app.get('/health/queues', async (c) => {
  const health = await getQueueHealth(c.env);

  return c.json({
    ...health,
    service: 'worker',
    version: ZINE_VERSION,
    environment: c.env.ENVIRONMENT || 'development',
    timestamp: new Date().toISOString(),
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
    release: getWorkerRelease(c.env),
  });
});

// API Routes

// Mount auth routes first (webhook endpoint handles its own auth via Svix)
app.route('/api/auth', authRoutes);
app.route('/api/v1', apiV1Routes);

app.post('/admin/enrichment/backfill', async (c) => {
  const configuredSecret = c.env.ENRICHMENT_BACKFILL_SECRET;
  if (!configuredSecret) {
    return c.json(
      {
        error: 'Enrichment backfill is not configured',
        code: 'BACKFILL_NOT_CONFIGURED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      503
    );
  }

  const authHeader = c.req.header('Authorization');
  const token = authHeader?.startsWith('Bearer ') ? authHeader.slice(7) : null;
  if (!token || token !== configuredSecret) {
    return c.json(
      {
        error: 'Unauthorized',
        code: 'UNAUTHORIZED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      401
    );
  }

  const body = await c.req.json().catch(() => ({}));
  const result = await backfillBookmarkEnrichment(c.env, {
    dryRun: typeof body.dryRun === 'boolean' ? body.dryRun : true,
    limit: typeof body.limit === 'number' ? body.limit : undefined,
    cursor: typeof body.cursor === 'string' && body.cursor.length > 0 ? body.cursor : null,
    eligibleArticlesOnly: body.eligibleArticlesOnly === true,
  });

  return c.json({
    ...result,
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
  });
});

app.post('/admin/article-bodies/backfill', async (c) => {
  const configuredSecret = c.env.ARTICLE_BODY_BACKFILL_SECRET;
  if (!configuredSecret) {
    return c.json(
      {
        error: 'Article-body backfill is not configured',
        code: 'BACKFILL_NOT_CONFIGURED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      503
    );
  }

  const authHeader = c.req.header('Authorization');
  const token = authHeader?.startsWith('Bearer ') ? authHeader.slice(7) : null;
  if (!token || token !== configuredSecret) {
    return c.json(
      {
        error: 'Unauthorized',
        code: 'UNAUTHORIZED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      401
    );
  }

  const body = await c.req.json().catch(() => ({}));
  const result = await backfillArticleBodies(c.env, {
    dryRun: typeof body.dryRun === 'boolean' ? body.dryRun : true,
    limit: typeof body.limit === 'number' ? body.limit : undefined,
    cursor: typeof body.cursor === 'string' && body.cursor.length > 0 ? body.cursor : null,
    traceId: c.get('traceId'),
  });

  return c.json({
    ...result,
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
  });
});

app.post('/admin/article-bodies/repair', async (c) => {
  const configuredSecret = c.env.ARTICLE_BODY_REPAIR_SECRET;
  if (!configuredSecret) {
    return c.json(
      {
        error: 'Article-body repair is not configured',
        code: 'REPAIR_NOT_CONFIGURED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      503
    );
  }

  const authHeader = c.req.header('Authorization');
  const token = authHeader?.startsWith('Bearer ') ? authHeader.slice(7) : null;
  if (!token || token !== configuredSecret) {
    return c.json(
      {
        error: 'Unauthorized',
        code: 'UNAUTHORIZED',
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      401
    );
  }

  const parsed = ArticleBodyCandidateRepairSchema.safeParse(await c.req.json().catch(() => null));
  if (!parsed.success) {
    return c.json(
      {
        error: 'Invalid article-body repair request',
        code: 'INVALID_REPAIR_REQUEST',
        details: parsed.error.flatten(),
        requestId: c.get('requestId'),
        traceId: c.get('traceId'),
      },
      400
    );
  }

  try {
    const result = await repairArticleBodyFromCandidate(c.env, parsed.data);
    return c.json({
      ...result,
      requestId: c.get('requestId'),
      traceId: c.get('traceId'),
    });
  } catch (error) {
    if (error instanceof ArticleBodyCandidateRepairError) {
      return c.json(
        {
          error: error.message,
          code: error.code,
          requestId: c.get('requestId'),
          traceId: c.get('traceId'),
        },
        error.status
      );
    }
    throw error;
  }
});

// tRPC Routes

// Apply auth middleware to tRPC routes (required for protected procedures)
app.use('/trpc/*', authMiddleware());

// Mount tRPC server
app.use(
  '/trpc/*',
  trpcServer({
    router: appRouter,
    createContext: (_opts, c) => createContext(c),
  })
);

// 404 Handler

app.notFound((c) => {
  return c.json(
    {
      error: 'Not Found',
      code: 'NOT_FOUND',
      path: c.req.path,
      requestId: c.get('requestId'),
      traceId: c.get('traceId'),
    },
    404
  );
});

// Error Handler

app.onError((err, c) => {
  logger.error('Unhandled error', {
    error: err,
    service: 'worker',
    env: c.env.ENVIRONMENT || 'development',
    operation: 'http.request',
    event: 'http.request.failed',
    status: 'error',
    path: c.req.path,
    requestId: c.get('requestId'),
    traceId: c.get('traceId'),
    clientRequestId: c.get('clientRequestId'),
    release: getWorkerRelease(c.env),
  });

  return c.json(
    {
      error: 'Internal Server Error',
      code: 'INTERNAL_ERROR',
      message: c.env.ENVIRONMENT === 'development' ? err.message : undefined,
      requestId: c.get('requestId'),
      traceId: c.get('traceId'),
    },
    500
  );
});

// Export

export default {
  /**
   * HTTP request handler (Hono app)
   */
  fetch: app.fetch,

  /**
   * Scheduled handler for cron-triggered content polling.
   *
   * Configured in wrangler.toml with `[triggers]` section.
   * Three cron jobs run independently:
   * - "0 * * * *"  → YouTube polling at top of hour
   * - "15 * * * *" → Gmail newsletter polling at quarter past
   * - "30 * * * *" → Spotify polling at 30 minutes past
   * - "45 * * * *" → RSS feed polling at 45 minutes past
   * - "5 8 * * *"  → opt-in X bookmark sync once daily
   *
   * Each provider has its own distributed lock for failure isolation.
   *
   * @see /features/subscriptions/backend-spec.md - Section 3: Polling Architecture
   */
  async scheduled(event: ScheduledEvent, env: Bindings, ctx: ExecutionContext): Promise<void> {
    if (event.cron === '*/5 * * * *') {
      ctx.waitUntil(retryBookmarkEnrichment(env));
      ctx.waitUntil(backfillPodcastDestinations(env));
      return;
    }

    if (event.cron === '0 * * * *') {
      ctx.waitUntil(pollProviderSubscriptions('YOUTUBE', env, ctx));
      return;
    }

    if (event.cron === '30 * * * *') {
      ctx.waitUntil(pollProviderSubscriptions('SPOTIFY', env, ctx));
      return;
    }

    if (event.cron === '15 * * * *') {
      ctx.waitUntil(pollGmailNewsletters(env, ctx));
      return;
    }

    if (event.cron === '45 * * * *') {
      ctx.waitUntil(pollRssFeeds(env, ctx));
      return;
    }

    if (event.cron === '5 8 * * *') {
      ctx.waitUntil(pollXBookmarkSyncs(env as Parameters<typeof pollXBookmarkSyncs>[0]));
      return;
    }

    logger.warn('Received scheduled event with unknown cron expression', { cron: event.cron });
  },

  /**
   * Queue handler for async jobs and DLQ monitoring.
   *
   * Handles six queues:
   * 1. SYNC_QUEUE: Primary sync queue for processing subscriptions
   *    - Non-blocking pull-to-refresh (< 500ms response time)
   *    - Error isolation (one subscription failing doesn't affect others)
   *    - Automatic retries (3 attempts before DLQ)
   *
   * 2. SYNC_DLQ: Dead Letter Queue for failed sync messages
   * 3. ENRICHMENT_QUEUE: Bookmark enrichment and embedding generation
   * 4. ENRICHMENT_DLQ: Dead Letter Queue for failed enrichment messages
   * 5. ARTICLE_BODY_QUEUE: Versioned article-body acquisition jobs
   * 6. ARTICLE_BODY_DLQ: Durable audit of exhausted article-body jobs
   *    - Captures messages that exhausted all retries
   *    - Logs at ERROR level for Cloudflare dashboard alerts
   *    - Stores aggregate-safe events in D1 for investigation and potential replay
   *
   * The queue name is available in batch.queue to differentiate handlers.
   *
   * @see zine-wsjp: Feature: Async Pull-to-Refresh with Cloudflare Queues
   * @see zine-m2oq: Task: Add monitoring/alerting for sync queue DLQ
   */
  async queue(
    batch: MessageBatch<SyncQueueMessage | EnrichmentQueueMessage | ArticleBodyQueueMessage>,
    env: Bindings,
    _ctx: ExecutionContext
  ): Promise<void> {
    if (batch.queue.includes('article-body-dlq')) {
      await handleArticleBodyDLQ(batch as MessageBatch<ArticleBodyQueueMessage>, env);
      return;
    }

    if (batch.queue.includes('article-body')) {
      await handleArticleBodyQueue(batch as MessageBatch<ArticleBodyQueueMessage>, env);
      return;
    }

    if (batch.queue.includes('enrichment-dlq')) {
      await handleEnrichmentDLQ(batch as MessageBatch<EnrichmentQueueMessage>, env);
      return;
    }

    if (batch.queue.includes('enrichment')) {
      await handleEnrichmentQueue(batch as MessageBatch<EnrichmentQueueMessage>, env);
      return;
    }

    if (batch.queue.includes('-dlq-')) {
      await handleSyncDLQ(batch as MessageBatch<SyncQueueMessage>, env);
    } else {
      await handleSyncQueue(batch as MessageBatch<SyncQueueMessage>, env);
    }
  },
};

export { app };
