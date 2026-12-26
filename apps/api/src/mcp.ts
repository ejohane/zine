import { createMcpHandler, McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod4';
import { readingStates, type ReadingState } from './books';
import { saveSchema, patchItemSchema, progressSchema } from './items';
import { searchSchema } from './query';
import { contributionSchema } from './enrichment';
import type { homeCandidates } from './home';
import { homeDraftInputSchema, homeDraftWarnings, type HomeDraft } from './home';
import { DAILY_HOME_EDITION_GUIDANCE } from './home-guidance';
import { zineCreateSchema, zinePublishSchema, zineUpdateSchema } from './zines';
import { compactZine, zineWarnings, type ZineDetail } from './zine-mcp';
import { ZINE_EDITORIAL_GUIDANCE } from './zine-guidance';
import { recentlyOpenedResult } from './recently-opened-mcp';

type HomeCandidates = Awaited<ReturnType<typeof homeCandidates>>;
const CANDIDATE_COLUMNS = [
  'id',
  'type',
  'savedOn',
  'hasImage',
  'started',
  'live',
  'edition',
  'title',
  'creator',
  'tags',
  'about',
] as const;
const CANDIDATE_TITLE = 120;

/**
 * Candidates as one row per save, so a 250-save library fits an agent's single read: `live` is
 * recentlyOpened or justSaved, `edition` is [collection index, shown in its top four], titles
 * are cut to one line and creators to their name. `about` is empty unless asked for.
 */
function compactCandidates({ items, ...rest }: HomeCandidates) {
  const name = (creator: unknown) =>
    typeof creator === 'string'
      ? creator
      : creator && typeof creator === 'object' && 'name' in creator
        ? String(creator.name)
        : null;
  const line = (text: unknown) => {
    const flat = typeof text === 'string' ? text.replace(/\s+/g, ' ').trim() : '';
    return flat.length > CANDIDATE_TITLE ? `${flat.slice(0, CANDIDATE_TITLE - 1)}…` : flat;
  };
  return {
    ...rest,
    columns: CANDIDATE_COLUMNS,
    rows: items.map((item) => [
      item.id,
      item.type,
      item.savedAt?.slice(0, 10) ?? null,
      item.hasImage,
      item.started,
      item.live ?? null,
      item.edition ? [item.edition.collection, item.edition.shown] : null,
      line(item.title),
      name(item.creator),
      item.tags,
      item.about ?? null,
    ]),
  };
}

type CallApi = (path: string, method?: string, body?: unknown, key?: string) => Promise<Response>;
export function mcpHandler(callApi: CallApi) {
  const handler = createMcpHandler(() => {
    const server = new McpServer({ name: 'zine-api', version: '0.1.0' });
    const result = async (path: string, method = 'GET', body?: unknown, key?: string) => {
      // Authorization follows URL normalization, exactly as the downstream
      // Request/router does. A raw-path check can be bypassed with dot segments
      // or a query string on an otherwise restricted operation.
      const origin = 'https://zine-api.invalid';
      let normalized: URL;
      let pathname: string;
      try {
        normalized = new URL(path, origin);
        pathname = decodeURIComponent(normalized.pathname).replace(/\/+/g, '/');
        if (normalized.origin !== origin || !/^\/v1\/[A-Za-z0-9/_-]*$/.test(pathname))
          throw new Error('Invalid API path');
      } catch {
        return {
          isError: true,
          content: [{ type: 'text' as const, text: 'Use a valid /v1/ API path.' }],
        };
      }
      // Credentials are managed outside MCP tools. Agent content access must not
      // silently become authority to create additional persistent credentials.
      if (/^\/v1\/(?:tokens|connections|account)(?:\/|$)/.test(pathname))
        return {
          isError: true,
          content: [
            {
              type: 'text' as const,
              text: 'Manage API credentials through interactive authentication.',
            },
          ],
        };
      const response = await callApi(`${pathname}${normalized.search}`, method, body, key);
      const value = response.status === 204 ? { deleted: true } : await response.json();
      const structuredContent = { status: response.status, result: value };
      return {
        isError: response.status >= 400,
        content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
        structuredContent,
      };
    };
    const read = { readOnlyHint: true, destructiveHint: false, openWorldHint: false };
    const write = { readOnlyHint: false, destructiveHint: false, openWorldHint: false };
    const itemId = z.string().regex(/^itm_[a-f0-9]+$/);
    server.registerTool(
      'zine_save',
      {
        description:
          'Durably save a reference with optional personal context. Enrichment follows asynchronously. For a book the reader names without a link, use zine_find_book and zine_set_book instead. Reuse idempotencyKey for retries.',
        inputSchema: saveSchema.extend({ idempotencyKey: z.string().max(200).optional() }),
        annotations: { ...write, idempotentHint: false },
      },
      async ({ idempotencyKey, ...input }) => result('/v1/saves', 'POST', input, idempotencyKey)
    );
    server.registerTool(
      'zine_get_item',
      {
        description:
          'Retrieve an owned item and available information. Large material is optional.',
        inputSchema: z.object({
          itemId,
          include: z
            .array(z.enum(['transcript', 'article', 'thread', 'members', 'structuredData']))
            .optional(),
        }),
        annotations: read,
      },
      async ({ itemId, include }) =>
        result(`/v1/items/${itemId}${include?.length ? `?include=${include.join(',')}` : ''}`)
    );
    server.registerTool(
      'zine_search',
      {
        description:
          'Search retained information and personal context, with filters and supporting evidence.',
        inputSchema: searchSchema,
        annotations: read,
      },
      async (input) => result('/v1/items/search', 'POST', input)
    );
    server.registerTool(
      'zine_update_item',
      {
        description:
          'Save or dismiss a received item, archive/restore a saved item, or replace its tags.',
        inputSchema: z.object({ itemId, changes: patchItemSchema }),
        annotations: write,
      },
      async ({ itemId, changes }) => result(`/v1/items/${itemId}`, 'PATCH', changes)
    );
    server.registerTool(
      'zine_progress',
      {
        description: 'Update position or completion independently. Completing does not archive.',
        inputSchema: z.object({ itemId, progress: progressSchema }),
        annotations: write,
      },
      async ({ itemId, progress }) => result(`/v1/items/${itemId}/progress`, 'PATCH', progress)
    );
    server.registerTool(
      'zine_find_book',
      {
        description:
          "Find a book by title, author or both (just the words, such as 'Dune Frank Herbert'), before adding or moving it with zine_set_book. `yours` are books the reader already has, each with its itemId and state: want (Want to read), reading, read, or null when it was archived or dismissed. `catalogue` are other published books that match, each with a bookId; the best match is usually first, but check title and author, and ask the reader when it is unclear which book they mean. `catalogueAvailable` false means the catalogue did not answer, so try again later for a book that is not in `yours`.",
        inputSchema: z.object({ query: z.string().trim().min(2).max(200) }),
        annotations: { ...read, openWorldHint: true },
      },
      async ({ query }) => {
        const q = new URLSearchParams({ q: query });
        const [own, found] = await Promise.all([
          result(`/v1/books?${q}`),
          result(`/v1/books/search?${q}`),
        ]);
        if (own.isError || !own.structuredContent) return own;
        type Yours = {
          itemId: string;
          title: string;
          author: string | null;
          state: ReadingState | null;
        };
        type Found = Omit<Yours, 'itemId'> & {
          id: string;
          itemId: string | null;
          publishedAt: string | null;
        };
        const yours = [...(own.structuredContent.result as { books: Yours[] }).books];
        const catalogueAvailable = !found.isError && !!found.structuredContent;
        if (!catalogueAvailable && !yours.length) return found;
        const books = catalogueAvailable
          ? (found.structuredContent!.result as { books: Found[] }).books
          : [];
        // A copy the reader has can go by another title than the one asked for.
        for (const { itemId, title, author, state } of books)
          if (itemId && !yours.some((book) => book.itemId === itemId))
            yours.push({ itemId, title, author, state });
        const structuredContent = {
          yours,
          catalogue: books
            .filter((book) => !book.itemId)
            .map(({ id, title, author, publishedAt }) => ({
              bookId: id,
              title,
              author,
              year: publishedAt?.slice(0, 4) ?? null,
            })),
          catalogueAvailable,
        };
        return {
          isError: false,
          content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
          structuredContent,
        };
      }
    );
    server.registerTool(
      'zine_set_book',
      {
        description:
          "Put a book in one of the reader's lists: want (Want to read), reading or read (finished). Give the itemId of a book they have (zine_find_book's `yours`) to move it, or a bookId from its `catalogue` to add it; no link is needed. 'Add Dune to my list' is want, 'I started Dune' is reading, 'I finished Dune' is read, also for a book they did not have yet. When they ask to add a book they already have as reading or read, say so instead of moving it back to want.",
        inputSchema: z.object({
          itemId: itemId.optional(),
          bookId: z.string().max(100).optional(),
          state: z.enum(readingStates),
        }),
        annotations: { ...write, idempotentHint: true },
      },
      async (input) => result('/v1/books', 'POST', input)
    );
    server.registerTool(
      'zine_contribute',
      {
        description:
          'Contribute source information, derived understanding or a correction. Contributions retain provenance and are private.',
        inputSchema: z.object({ itemId, contribution: contributionSchema }),
        annotations: write,
      },
      async ({ itemId, contribution }) =>
        result(`/v1/items/${itemId}/enrichment`, 'POST', contribution)
    );
    server.registerTool(
      'zine_resolve_source',
      {
        description: 'Identify a subscribable source and its supported delivery routes.',
        inputSchema: z.object({ url: z.string().url() }),
        annotations: write,
      },
      async (input) => result('/v1/sources/resolve', 'POST', input)
    );
    server.registerTool(
      'zine_request',
      {
        description:
          'Call any documented Zine content API operation. Paths must begin /v1/. Use this for collections, subscriptions, context, annotations, material, jobs and export. Credential management is excluded. Deletions are irreversible.',
        inputSchema: z.object({
          method: z.enum(['GET', 'POST', 'PATCH', 'PUT', 'DELETE']).default('GET'),
          path: z.string().startsWith('/v1/').max(8192),
          body: z.unknown().optional(),
          idempotencyKey: z.string().max(200).optional(),
        }),
        annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
      },
      async ({ method, path, body, idempotencyKey }) => result(path, method, body, idempotencyKey)
    );
    server.registerTool(
      'zine_stats',
      {
        description:
          "Admin only (other accounts get not found). The reader's usage over the last `days` (default 7): days active, sessions, cards shown, opens, finishes, saves and searches; backlog change; Inbox arrivals, saves, dismissals and median hours to triage; Home editions published and opens by Home section; opens and finishes by content type; top creators by opens and finishes (with dismissals); and a per-day series. Use it to answer questions like what they finished this week or which creators they actually open.",
        inputSchema: z.object({ days: z.number().int().min(1).max(365).optional() }),
        annotations: read,
      },
      async ({ days }) => result(`/v1/stats${days ? `?days=${days}` : ''}`)
    );
    server.registerTool(
      'zine_ops',
      {
        description:
          "Admin only (other accounts get not found). Zine's service status for the reader: open alerts and those resolved in the last 7 days (codes such as jobs_failed, cron_stale, home_edition_stale, cloudflare_monitor), the scheduler's last run, failed and waiting background jobs, subscription freshness, when the Home edition last published, and whether push notifications are set up. Use it when asked whether something is broken or what an alert was.",
        inputSchema: z.object({}),
        annotations: read,
      },
      async () => result('/v1/status')
    );
    server.registerTool(
      'zine_admin_usage',
      {
        description:
          'Admin only (other accounts get not found). Usage across every Zine account over the last `days` (default 7): how many accounts there are and how many were active, a per-day series of active accounts, opens, finishes and saves, and one row per account (name and email when known, last active, days active, sessions, opens, finishes, saves, Inbox triage, searches, app/web/MCP split, library and Inbox size, sources followed, last Home edition, app version and device, crashes, hangs and failed requests). Use it to answer how friends are using Zine, then zine_admin_user for the sessions of one account and zine_admin_user_content for what it follows, has in its Inbox and is shown.',
        inputSchema: z.object({ days: z.number().int().min(1).max(365).optional() }),
        annotations: read,
      },
      async ({ days }) => result(`/v1/admin/usage${days ? `?days=${days}` : ''}`)
    );
    server.registerTool(
      'zine_admin_user',
      {
        description:
          'Admin only (other accounts get not found). What one account did over the last `days` (default 7), from its id in zine_admin_usage: each session newest first with its start, length, app version, the screens opened in order and every event (cards shown, opens, progress, saves, triage, searches; items by content type and creator, never titles), the first-run steps they reached and whether they finished or skipped it, the sources they follow, their app version and device, and crash, hang and failed-request reports. Use it to answer what a friend actually did in Zine or where they got stuck.',
        inputSchema: z.object({
          owner: z.string().min(1).max(128),
          days: z.number().int().min(1).max(365).optional(),
        }),
        annotations: read,
      },
      async ({ owner, days }) =>
        result(
          `/v1/admin/users/${encodeURIComponent(owner)}/timeline${days ? `?days=${days}` : ''}`
        )
    );
    server.registerTool(
      'zine_admin_user_content',
      {
        description:
          'Admin only (other accounts get not found). What one account holds and what is reaching it, from its id in zine_admin_usage: how many items are in its Inbox, waiting as starter items, saved, archived and dismissed; each source it follows with how many items it delivered in the last `days` (default 7) and overall, when the last one arrived, how many of those sit in the Inbox, were saved, dismissed or opened, and whether the source last failed; the newest arrivals, the Inbox as it stands and the newest saves (up to 100 each, with content type, creator, source, state, open and progress); and the current Home edition (starter, daily or agent-built) with its section titles and items. Item titles are null unless the server has them switched on (`titles` says shown or hidden). Use it to answer what is coming in for a friend, what they follow, what is in their Inbox or what Home showed them; zine_admin_user says what they did.',
        inputSchema: z.object({
          owner: z.string().min(1).max(128),
          days: z.number().int().min(1).max(365).optional(),
        }),
        annotations: read,
      },
      async ({ owner, days }) =>
        result(`/v1/admin/users/${encodeURIComponent(owner)}/content${days ? `?days=${days}` : ''}`)
    );
    server.registerTool(
      'zine_recently_opened',
      {
        description:
          "The reader's most recently opened Zine items, newest open first, in one small call (built for a Home Screen widget). Each item has its whole title, creator, type, source, a permalink on myzine.app that opens it in the Zine app, the original address, a thumbnail on Zine's image host, when it was last opened and saved, progress (0 to 1), length and whether it is finished; unknown values are null. `more` is true when older opened items exist beyond `limit`. Finished and archived items are left out unless includeFinished is true.",
        inputSchema: z.object({
          limit: z.number().int().min(1).max(12).default(6),
          includeFinished: z.boolean().default(false),
        }),
        annotations: { ...read, idempotentHint: true },
      },
      async ({ limit, includeFinished }) => {
        const include = ['readMinutes', ...(includeFinished ? ['finished'] : [])];
        const response = await result(
          `/v1/items/opened?limit=${limit + 1}&include=${include.join(',')}`
        );
        if (response.isError || !response.structuredContent) return response;
        const { items } = response.structuredContent.result as {
          items: Parameters<typeof recentlyOpenedResult>[0];
        };
        const structuredContent = await recentlyOpenedResult(items, limit);
        return {
          isError: false,
          content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
          structuredContent,
        };
      }
    );
    server.registerTool(
      'zine_home_candidates',
      {
        description:
          "Read what the next Home edition can be built from: the reader's open saves from the last `days` (newest first), where each sits on Home today, and the current edition's full membership and id. Saves come as compact rows (see `columns`); set includeAbout for a short summary per save. The result starts with the daily edition guidance; follow it before calling zine_home_edition.",
        inputSchema: z.object({
          days: z.number().int().min(7).max(730).optional(),
          limit: z.number().int().min(1).max(400).optional(),
          includeAbout: z.boolean().optional(),
        }),
        annotations: read,
      },
      async ({ days, limit, includeAbout }) => {
        const query = new URLSearchParams();
        if (days !== undefined) query.set('days', String(days));
        if (limit !== undefined) query.set('limit', String(limit));
        if (includeAbout) query.set('include', 'about');
        const response = await result(`/v1/home/candidates${query.size ? `?${query}` : ''}`);
        if (response.isError || !response.structuredContent) return response;
        const structuredContent = {
          guidance: DAILY_HOME_EDITION_GUIDANCE,
          ...compactCandidates(response.structuredContent.result as HomeCandidates),
        };
        return {
          isError: false,
          content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
          structuredContent,
        };
      }
    );
    server.registerTool(
      'zine_home_edition',
      {
        description:
          'Preview or publish the reader\'s Home edition: themed collections of their own open saves, in order (a collection shows its first four, or twelve with layout "grid"; the rest wait as its backlog). mode "preview" (the default) saves nothing and returns how Home would look plus editorial warnings. mode "publish" replaces the current edition only if it is still expectedEditionId (the id zine_home_candidates returned, or null when there is none); a conflict means Home changed, so read candidates again. Read zine_home_candidates and its guidance first.',
        inputSchema: z.object({
          mode: z.enum(['preview', 'publish']).default('preview'),
          draft: homeDraftInputSchema,
          expectedEditionId: z.string().nullable().optional(),
        }),
        annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
      },
      async ({ mode, draft, expectedEditionId }) => {
        if (mode === 'publish' && expectedEditionId === undefined)
          return {
            isError: true,
            content: [
              {
                type: 'text' as const,
                text: 'Publishing needs expectedEditionId: the edition id zine_home_candidates returned, or null when it returned none.',
              },
            ],
          };
        const preview = await result('/v1/home/preview', 'POST', draft);
        if (preview.isError || !preview.structuredContent) return preview;
        const home = preview.structuredContent.result as Parameters<typeof homeDraftWarnings>[1];
        const warnings = homeDraftWarnings(draft as HomeDraft, home);
        const sections = home.sections.map((section) => ({
          kind: section.kind,
          title: section.title,
          cards: section.cards.map((card) => ({
            id: card.id,
            title: card.content.title ?? null,
            type: card.content.type,
            hasImage: !!card.content.thumbnail,
          })),
          ...(section.backlog !== undefined ? { backlog: section.backlog } : {}),
        }));
        let published: unknown;
        if (mode === 'publish') {
          const response = await result('/v1/home/edition', 'PUT', {
            draft,
            expectedEditionId: expectedEditionId ?? null,
          });
          if (response.isError || !response.structuredContent) return response;
          published = response.structuredContent.result;
        }
        const structuredContent = {
          mode,
          ...(published ? { published } : {}),
          warnings,
          sections,
        };
        return {
          isError: false,
          content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
          structuredContent,
        };
      }
    );
    const zineId = z.string().regex(/^zin_[a-f0-9]+$/);
    const reply = (structuredContent: Record<string, unknown>) => ({
      isError: false,
      content: [{ type: 'text' as const, text: JSON.stringify(structuredContent) }],
      structuredContent,
    });
    /** A zine read back from a REST response, with editorial warnings. */
    const zineView = (response: Awaited<ReturnType<typeof result>>) => {
      if (response.isError || !response.structuredContent) return response;
      const zine = compactZine(response.structuredContent.result as ZineDetail);
      return reply({ zine, warnings: zineWarnings(zine) });
    };
    server.registerTool(
      'zine_list_zines',
      {
        description:
          "List the reader's zines (hand-made editions they publish and share by link), most recently changed first, with whether each is published. The result starts with the zine editorial guidance; follow it before creating or publishing a zine.",
        inputSchema: z.object({}),
        annotations: read,
      },
      async () => {
        const response = await result('/v1/zines');
        if (response.isError || !response.structuredContent) return response;
        const { zines } = response.structuredContent.result as {
          zines: (Omit<ZineDetail, 'sections' | 'cards'> & { coverItemIds: string[] })[];
        };
        return reply({
          guidance: ZINE_EDITORIAL_GUIDANCE,
          zines: zines.map((zine) => ({
            id: zine.id,
            title: zine.title,
            itemCount: zine.itemCount,
            sectionCount: zine.sectionCount,
            published: zine.published
              ? { publishedAt: zine.published.publishedAt, publicLink: zine.published.url }
              : null,
            updatedAt: zine.updatedAt,
          })),
        });
      }
    );
    server.registerTool(
      'zine_get_zine',
      {
        description:
          'Read a zine draft back as it will be laid out: title, intro, sections with each item (type, title, creator, hasImage, note), whether it is published and has changes since, plus editorial warnings.',
        inputSchema: z.object({ zineId }),
        annotations: read,
      },
      async ({ zineId }) => zineView(await result(`/v1/zines/${zineId}`))
    );
    server.registerTool(
      'zine_create_zine',
      {
        description:
          'Start a zine draft from the reader\'s own items: a title, an optional intro and sections. Each section has an id you choose (unique, e.g. "s1"), a title, a layout ("lead": a big card with rows beside it, in blocks of four; "rail": a sideways row of tiles; "grid": a tight grid of small cards, two columns and three rows, in swipeable pages of six) and items, each an itemId with an optional note in the reader\'s voice. Any library item can go in (saved, archived or finished), each once; at most 12 sections, 20 items a section, 120 in all. Saves nothing public. Returns the zine read back with warnings. Read the guidance from zine_list_zines first.',
        inputSchema: zineCreateSchema,
        annotations: { ...write, idempotentHint: false },
      },
      async (input) => zineView(await result('/v1/zines', 'POST', input))
    );
    server.registerTool(
      'zine_update_zine',
      {
        description:
          "Change a zine draft: title, intro (null clears it) or sections. Sections you send replace all of the draft's sections, so send the whole list (read it with zine_get_zine first). Changes stay in the draft until zine_publish_zine. Returns the zine read back with warnings.",
        inputSchema: z.object({ zineId, changes: zineUpdateSchema }),
        annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
      },
      async ({ zineId, changes }) => zineView(await result(`/v1/zines/${zineId}`, 'PATCH', changes))
    );
    server.registerTool(
      'zine_publish_zine',
      {
        description:
          "Publish a zine: freeze the draft as it is now into the copy people read. It makes no share link and sends nothing; the reader shares it from the app. Pass authorName (the reader's first name, shown with their notes) the first time; later publishes keep the name already on it. Publishing a zine that is already published replaces what everyone holding a link sees, so it needs republish: true. Publish only when the reader asked.",
        inputSchema: z.object({
          zineId,
          authorName: zinePublishSchema.shape.authorName,
          republish: z.boolean().optional(),
        }),
        annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false },
      },
      async ({ zineId, authorName, republish }) => {
        const current = await result(`/v1/zines/${zineId}`);
        if (current.isError || !current.structuredContent) return current;
        const before = current.structuredContent.result as ZineDetail;
        if (before.published && !republish)
          return {
            isError: true,
            content: [
              {
                type: 'text' as const,
                text: `This zine was published on ${before.published.publishedAt}. Publishing again replaces what everyone holding a link sees; call again with republish: true only if the reader asked for that.`,
              },
            ],
          };
        const published = await result(
          `/v1/zines/${zineId}/publish`,
          'POST',
          authorName === undefined ? {} : { authorName }
        );
        if (published.isError || !published.structuredContent) return published;
        const view = zineView(await result(`/v1/zines/${zineId}`));
        if (view.isError || !view.structuredContent) return view;
        return reply({ republished: !!before.published, ...view.structuredContent });
      }
    );
    server.registerPrompt(
      'daily_home_edition',
      {
        title: "Build today's Home edition",
        description:
          "Build and publish the reader's daily Home edition from their own saves, following Zine's edition guidance.",
      },
      () => ({
        messages: [
          {
            role: 'user' as const,
            content: { type: 'text' as const, text: DAILY_HOME_EDITION_GUIDANCE },
          },
        ],
      })
    );
    server.registerPrompt(
      'zine_editorial',
      {
        title: 'Make a zine editorial',
        description:
          "Build a zine from the reader's own library, with notes in their voice, and publish it when they ask, following Zine's editorial guidance.",
      },
      () => ({
        messages: [
          {
            role: 'user' as const,
            content: { type: 'text' as const, text: ZINE_EDITORIAL_GUIDANCE },
          },
        ],
      })
    );
    return server;
  });
  return handler;
}
