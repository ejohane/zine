import { createMcpHandler, McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod4';
import { saveSchema, patchItemSchema, progressSchema } from './items';
import { searchSchema } from './query';
import { contributionSchema } from './enrichment';
import type { homeCandidates } from './home';
import { homeDraftInputSchema, homeDraftWarnings, type HomeDraft } from './home';
import { DAILY_HOME_EDITION_GUIDANCE } from './home-guidance';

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
          'Durably save a reference with optional personal context. Enrichment follows asynchronously. Reuse idempotencyKey for retries.',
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
          'Preview or publish the reader\'s Home edition: themed collections of their own open saves, in order (each collection shows its first four; the rest wait as its backlog). mode "preview" (the default) saves nothing and returns how Home would look plus editorial warnings. mode "publish" replaces the current edition only if it is still expectedEditionId (the id zine_home_candidates returned, or null when there is none); a conflict means Home changed, so read candidates again. Read zine_home_candidates and its guidance first.',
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
    return server;
  });
  return handler;
}
