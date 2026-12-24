import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { sealCredentials } from '../src/connections';
import {
  IMPORT_LOADERS,
  nextPollAt,
  scheduleImports,
  syncImport,
  xDetails,
  type ImportEntry,
  type ImportPageLoader,
  type ImportProvider,
} from '../src/imports';
import { now, stmt } from '../src/lib';
import type { Env } from '../src/types';

type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any
const SIX_MONTHS_AGO = '2026-06-01T09:30:00.000Z';

function spotifyEntry(id: string, savedAt: string): ImportEntry {
  const url = `https://open.spotify.com/episode/${id}`;
  return {
    key: `spotify:episode:${id}`,
    url,
    savedAt,
    feedEntry: {
      id: `spotify:episode:${id}`,
      url,
      title: `Episode ${id}`,
      kind: 'podcast_episode',
      enclosures: [],
      transcripts: [],
    },
  };
}
const episode = (n: number) => `${String(n).padStart(2, '0')}${'a'.repeat(20)}`;

/** A fake platform: pages of entries, newest first, with call counts. */
function fakeLoaders(pages: Record<ImportProvider, ImportEntry[][]>) {
  const calls: { provider: ImportProvider; page: string | number | null; probe: boolean }[] = [];
  const loader =
    (provider: ImportProvider): ImportPageLoader =>
    async (_env, _row, page, { probe }) => {
      calls.push({ provider, page, probe });
      const index = Number(page ?? 0);
      return {
        entries: pages[provider][index] ?? [],
        next: index + 1 < pages[provider].length ? index + 1 : null,
      };
    };
  return {
    calls,
    loaders: { spotify: loader('spotify'), youtube: loader('youtube'), x: loader('x') },
  };
}

describe('library imports land saves at their platform date', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db as unknown as D1Database,
      CREDENTIAL_KEY: btoa('a'.repeat(32)),
    } as Env;
  });
  afterAll(async () => runtime?.close());
  afterEach(() => vi.unstubAllGlobals());

  async function createImport(
    owner: string,
    provider: ImportProvider,
    backfill: 'none' | 'pending',
    target = provider === 'spotify'
      ? 'spotify:saved-episodes'
      : provider === 'x'
        ? 'x:bookmarks'
        : 'youtube:playlist:PLzine'
  ) {
    const importId = `imp_${owner}_${provider}`;
    await stmt(
      env.DB,
      "INSERT INTO library_imports(id,owner_id,provider,target,status,backfill,next_poll_at,created_at,updated_at) VALUES(?,?,?,?,'active',?,?,?,?)",
      importId,
      owner,
      provider,
      target,
      backfill,
      now(),
      now(),
      now()
    ).run();
    return importId;
  }
  const item = (owner: string, url: string) =>
    stmt(
      env.DB,
      `SELECT p.* FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE p.owner_id=? AND c.canonical_url=?`,
      owner,
      url
    ).first<Json>();

  it('backfills Spotify saves with their saved-at date, not the import time', async () => {
    const owner = 'owner-spotify';
    const importId = await createImport(owner, 'spotify', 'pending');
    const old = spotifyEntry(episode(1), SIX_MONTHS_AGO);
    const recent = spotifyEntry(episode(2), '2026-12-05T20:00:00.000Z');
    const { loaders } = fakeLoaders({ spotify: [[recent], [old]], youtube: [], x: [] });
    const result = await syncImport(env, importId, owner, loaders);
    expect(result).toEqual({ imported: 2, status: 'synced' });
    const saved = (await item(owner, old.url))!;
    expect(saved.status).toBe('saved');
    expect(saved.saved_at).toBe(SIX_MONTHS_AGO);
    expect(saved.created_at > SIX_MONTHS_AGO).toBe(true);
    const occurrence = await stmt(
      env.DB,
      'SELECT route,contributor,platform_saved_at,import_id FROM save_occurrences WHERE item_id=?',
      saved.id
    ).first<Json>();
    expect(occurrence).toEqual({
      route: 'import',
      contributor: 'zine:import:spotify',
      platform_saved_at: SIX_MONTHS_AGO,
      import_id: importId,
    });
    const row = await stmt(
      env.DB,
      'SELECT * FROM library_imports WHERE id=?',
      importId
    ).first<Json>();
    expect(row!.backfill).toBe('done');
    expect(row!.imported_count).toBe(2);
    expect(row!.sync_lease_token).toBeNull();
    // Each new save queues enrichment carrying the platform's metadata.
    const jobs = await stmt(
      env.DB,
      "SELECT COUNT(*) AS n FROM jobs WHERE owner_id=? AND kind='enrich'",
      owner
    ).first<number>('n');
    expect(jobs).toBe(2);
  });

  it('a repeat poll imports only new saves and stops at the first page already seen', async () => {
    const owner = 'owner-spotify';
    const importId = `imp_${owner}_spotify`;
    const newest = spotifyEntry(episode(3), '2026-12-06T08:00:00.000Z');
    const { loaders, calls } = fakeLoaders({
      spotify: [
        [newest, spotifyEntry(episode(2), '2026-12-05T20:00:00.000Z')],
        [spotifyEntry(episode(1), SIX_MONTHS_AGO)],
      ],
      youtube: [],
      x: [],
    });
    await stmt(
      env.DB,
      'UPDATE library_imports SET next_poll_at=? WHERE id=?',
      now(),
      importId
    ).run();
    expect(await syncImport(env, importId, owner, loaders)).toEqual({
      imported: 1,
      status: 'synced',
    });
    expect(calls).toHaveLength(1);
    expect((await item(owner, newest.url))!.saved_at).toBe('2026-12-06T08:00:00.000Z');
    // Nothing new: nothing imported, nothing changed.
    expect(await syncImport(env, importId, owner, loaders)).toEqual({
      imported: 0,
      status: 'synced',
    });
  });

  it('without backfill the first poll only records existing saves', async () => {
    const owner = 'owner-x';
    const importId = await createImport(owner, 'x', 'none');
    const post = (id: string) => ({
      key: `x:post:${id}`,
      url: `https://x.com/i/status/${id}`,
      savedAt: now(),
      feedEntry: {
        id: `x:post:${id}`,
        url: `https://x.com/i/status/${id}`,
        title: `Post ${id}`,
        text: `Post ${id}`,
        kind: 'post',
        enclosures: [],
        transcripts: [],
      },
    });
    const existing = fakeLoaders({
      spotify: [],
      youtube: [],
      x: [[post('100'), post('99')], [post('98')]],
    });
    expect(await syncImport(env, importId, owner, existing.loaders)).toEqual({
      imported: 0,
      status: 'initialized',
    });
    // Only the first (probe) page is read: older bookmarks are never billed.
    expect(existing.calls).toEqual([{ provider: 'x', page: null, probe: true }]);
    expect(await item(owner, 'https://x.com/i/status/100')).toBeNull();
    const later = fakeLoaders({
      spotify: [],
      youtube: [],
      x: [[post('101'), post('100'), post('99')]],
    });
    expect(await syncImport(env, importId, owner, later.loaders)).toEqual({
      imported: 1,
      status: 'synced',
    });
    expect(await item(owner, 'https://x.com/i/status/100')).toBeNull();
    const fresh = (await item(owner, 'https://x.com/i/status/101'))!;
    expect(fresh.status).toBe('saved');
    // X posts arrive complete: enrichment applies the bookmark data and makes no paid lookup.
    const job = await stmt(
      env.DB,
      "SELECT payload_json FROM jobs WHERE item_id=? AND kind='enrich'",
      fresh.id
    ).first<string>('payload_json');
    expect(JSON.parse(job!).metadataOnly).toBe(true);
  });

  it('never changes an existing decision and never revives a deleted item', async () => {
    const owner = 'owner-decisions';
    const importId = await createImport(owner, 'spotify', 'pending');
    const dismissed = spotifyEntry(episode(10), SIX_MONTHS_AGO);
    const deleted = spotifyEntry(episode(11), SIX_MONTHS_AGO);
    const seed = fakeLoaders({ spotify: [[dismissed, deleted]], youtube: [], x: [] });
    await syncImport(env, importId, owner, seed.loaders);
    const a = (await item(owner, dismissed.url))!;
    const b = (await item(owner, deleted.url))!;
    await stmt(env.DB, "UPDATE personal_items SET status='dismissed' WHERE id=?", a.id).run();
    await stmt(env.DB, "UPDATE personal_items SET status='deleted' WHERE id=?", b.id).run();
    // The person reconnects to a new list that holds the same episodes.
    await stmt(env.DB, 'DELETE FROM library_import_seen WHERE import_id=?', importId).run();
    await stmt(
      env.DB,
      "UPDATE library_imports SET backfill='pending',cursor_json=NULL WHERE id=?",
      importId
    ).run();
    expect((await syncImport(env, importId, owner, seed.loaders)).imported).toBe(0);
    expect((await item(owner, dismissed.url))!.status).toBe('dismissed');
    expect((await item(owner, deleted.url))!.status).toBe('deleted');
  });

  it('keeps imports separate per owner', async () => {
    const shared = spotifyEntry(episode(20), SIX_MONTHS_AGO);
    const one = await createImport('owner-one', 'spotify', 'pending');
    const two = await createImport('owner-two', 'spotify', 'none');
    const { loaders } = fakeLoaders({ spotify: [[shared]], youtube: [], x: [] });
    await syncImport(env, one, 'owner-one', loaders);
    await syncImport(env, two, 'owner-two', loaders);
    expect((await item('owner-one', shared.url))!.status).toBe('saved');
    expect(await item('owner-two', shared.url)).toBeNull();
    // Another owner's import id cannot be run as someone else.
    expect(await syncImport(env, one, 'owner-two', loaders)).toEqual({
      imported: 0,
      status: 'busy_or_inactive',
    });
  });

  it('resumes an unfinished backfill on the next run', async () => {
    const owner = 'owner-long';
    const importId = await createImport(owner, 'spotify', 'pending');
    const pages = Array.from({ length: 22 }, (_, n) => [
      spotifyEntry(
        episode(30 + n).slice(0, 22),
        new Date(Date.UTC(2026, 0, 1) + n * 86400000).toISOString()
      ),
    ]);
    const { loaders, calls } = fakeLoaders({ spotify: pages, youtube: [], x: [] });
    expect((await syncImport(env, importId, owner, loaders)).imported).toBe(20);
    let row = await stmt(
      env.DB,
      'SELECT * FROM library_imports WHERE id=?',
      importId
    ).first<Json>();
    expect(row!.backfill).toBe('pending');
    expect(JSON.parse(row!.cursor_json).backfillPage).toBe(20);
    expect((await syncImport(env, importId, owner, loaders)).imported).toBe(2);
    expect(calls.at(-1)!.page).toBe(21);
    row = await stmt(env.DB, 'SELECT * FROM library_imports WHERE id=?', importId).first<Json>();
    expect(row!.backfill).toBe('done');
  });

  it('schedules each import at a stable minute and queues one poll at a time', async () => {
    const owner = 'owner-schedule';
    const importId = await createImport(owner, 'youtube', 'pending');
    const from = Date.parse('2026-12-06T10:00:00Z');
    const a = await nextPollAt(importId, from);
    const b = await nextPollAt(importId, from + 3600000);
    expect(Date.parse(b) - Date.parse(a)).toBe(3600000);
    expect(Date.parse(a) - from).toBeGreaterThanOrEqual(3300000);
    expect(Date.parse(a) - from).toBeLessThanOrEqual(3300000 + 3600000);
    expect(await nextPollAt('imp_other', from)).not.toBe(a);
    await scheduleImports(env);
    await scheduleImports(env);
    const jobs = await stmt(
      env.DB,
      "SELECT COUNT(*) AS n FROM jobs WHERE owner_id=? AND kind='sync' AND json_extract(payload_json,'$.importId')=?",
      owner,
      importId
    ).first<number>('n');
    expect(jobs).toBe(1);
  });

  async function connect(owner: string, provider: 'google' | 'spotify' | 'x', userId?: string) {
    await stmt(
      env.DB,
      'INSERT INTO connections(owner_id,provider,credentials,status,created_at,updated_at,provider_user_id) VALUES(?,?,?,?,?,?,?)',
      owner,
      provider,
      await sealCredentials(
        env,
        owner,
        {
          clientId: 'client',
          refreshToken: 'refresh',
          accessToken: `${provider}-access`,
          expiresAt: Date.now() + 3600000,
        },
        provider
      ),
      'active',
      now(),
      now(),
      userId ?? null
    ).run();
  }

  it('reads Spotify saved episodes with the owner token and their added_at dates', async () => {
    await connect('owner-api', 'spotify');
    const requests: Request[] = [];
    vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
      const request = new Request(input, init);
      requests.push(request);
      return Response.json({
        items: [
          {
            added_at: '2026-05-02T10:00:00Z',
            episode: {
              id: '4rOoJ6Egrf8K2IrywzwOMk',
              type: 'episode',
              name: 'An episode',
              duration_ms: 60000,
              release_date: '2026-04-30',
              show: { id: 'show', type: 'show', name: 'The Show' },
            },
          },
          { added_at: '2026-05-01T10:00:00Z', episode: null },
        ],
        next: 'https://api.spotify.com/v1/me/episodes?offset=50',
        offset: 0,
      });
    });
    const page = await IMPORT_LOADERS.spotify(
      env,
      { owner_id: 'owner-api', provider: 'spotify', target: 'spotify:saved-episodes' } as never,
      null,
      { probe: false }
    );
    expect(requests[0].headers.get('authorization')).toBe('Bearer spotify-access');
    expect(new URL(requests[0].url).pathname).toBe('/v1/me/episodes');
    expect(page.next).toBe(2);
    expect(page.entries).toHaveLength(1);
    expect(page.entries[0]).toMatchObject({
      key: 'spotify:episode:4rOoJ6Egrf8K2IrywzwOMk',
      url: 'https://open.spotify.com/episode/4rOoJ6Egrf8K2IrywzwOMk',
      savedAt: '2026-05-02T10:00:00.000Z',
      feedEntry: { creator: 'The Show', kind: 'podcast_episode' },
    });
  });

  it('reads the YouTube playlist with each video dated when it was added', async () => {
    await connect('owner-api', 'google');
    vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      expect(url.searchParams.get('playlistId')).toBe('PLzine');
      return Response.json({
        items: [
          {
            snippet: { publishedAt: '2026-03-03T03:03:03Z', title: 'A video', channelTitle: 'Me' },
            contentDetails: { videoId: 'dQw4w9WgXcQ', videoPublishedAt: '2009-10-25T06:57:33Z' },
          },
          {
            snippet: { publishedAt: '2026-03-04T00:00:00Z', title: 'Private video' },
            contentDetails: { videoId: 'aaaaaaaaaaa' },
          },
        ],
      });
    });
    const page = await IMPORT_LOADERS.youtube(
      env,
      { owner_id: 'owner-api', provider: 'youtube', target: 'youtube:playlist:PLzine' } as never,
      null,
      { probe: false }
    );
    expect(page.next).toBeNull();
    expect(page.entries.map((entry) => [entry.url, entry.savedAt])).toEqual([
      ['https://www.youtube.com/watch?v=dQw4w9WgXcQ', '2026-03-03T03:03:03.000Z'],
    ]);
  });

  it('probes X bookmarks with a small page and no billed expansions', async () => {
    await connect('owner-api', 'x', '12345');
    const urls: URL[] = [];
    vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      urls.push(url);
      return Response.json({
        data: [{ id: '1867', text: 'Hello', created_at: '2024-01-01T00:00:00Z' }],
        meta: { next_token: 'next' },
      });
    });
    const page = await IMPORT_LOADERS.x(
      env,
      { owner_id: 'owner-api', provider: 'x', target: 'x:bookmarks' } as never,
      null,
      { probe: true }
    );
    expect(urls[0].pathname).toBe('/2/users/12345/bookmarks');
    expect(urls[0].searchParams.get('max_results')).toBe('5');
    expect(urls[0].searchParams.get('expansions')).toBeNull();
    expect(page.entries[0].key).toBe('x:post:1867');
    expect(page.next).toBe('next');
  });

  it('keeps a new bookmark with its author, article title and media from one lookup', async () => {
    await connect('owner-details', 'x', '12346');
    const urls: URL[] = [];
    vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      urls.push(url);
      return Response.json({
        data: [
          {
            id: '1',
            text: 'https://t.co/abc',
            author_id: '9',
            article: { title: 'Coordinating agents' },
          },
          { id: '2', text: 'Watch https://t.co/v', attachments: { media_keys: ['m1'] } },
        ],
        includes: {
          users: [{ id: '9', name: 'Bilgin', username: 'bibryam' }],
          media: [{ media_key: 'm1', type: 'video', preview_image_url: 'https://pbs.test/p.jpg' }],
        },
      });
    });
    const entry = (id: string) =>
      ({ key: `x:post:${id}`, url: '', savedAt: '', feedEntry: {} }) as ImportEntry;
    const entries = [entry('1'), entry('2')];
    await xDetails(env, { owner_id: 'owner-details', provider: 'x' } as never, entries);
    expect(urls).toHaveLength(1);
    expect(urls[0].searchParams.get('expansions')).toBe('author_id,attachments.media_keys');
    expect(entries[0].feedEntry).toMatchObject({
      url: 'https://x.com/bibryam/status/1',
      title: 'Coordinating agents',
      thread: { selectedId: '1', users: [{ username: 'bibryam' }] },
    });
    expect(entries[1].feedEntry).toMatchObject({ thumbnail: 'https://pbs.test/p.jpg' });
    expect(entries[1].feedEntry.thread).toBeUndefined();
  });
});

describe('connecting and managing imports over HTTP', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let token: string;
  const seen: { url: URL; body: string; authorization: string | null }[] = [];
  const outbound = async (request: Request) => {
    const url = new URL(request.url);
    seen.push({
      url,
      body: await request.text(),
      authorization: request.headers.get('authorization'),
    });
    if (url.href === 'https://accounts.spotify.com/api/token')
      return Response.json({
        access_token: 'spotify-access',
        refresh_token: 'spotify-refresh',
        expires_in: 3600,
        scope: 'user-library-read',
      });
    if (url.href === 'https://api.x.com/2/oauth2/token')
      return Response.json({
        access_token: 'x-access',
        refresh_token: 'x-refresh',
        expires_in: 7200,
        scope: 'bookmark.read tweet.read users.read offline.access',
      });
    if (url.href === 'https://api.x.com/2/users/me') return Response.json({ data: { id: '777' } });
    if (url.href === 'https://oauth2.googleapis.com/token')
      return Response.json({
        access_token: 'google-access',
        refresh_token: 'google-refresh',
        expires_in: 3600,
        scope: 'https://www.googleapis.com/auth/youtube.readonly',
      });
    if (url.pathname === '/youtube/v3/playlists')
      return Response.json({ items: [{ id: 'PLmine', snippet: { title: 'Watch' } }] });
    throw new Error(`Unexpected upstream ${url.href}`);
  };
  async function call(path: string, method = 'GET', body?: unknown, as: string | null = token) {
    const response = await runtime.mf.dispatchFetch(`https://api.test/v1${path}`, {
      method,
      headers: {
        ...(as === null ? {} : { authorization: `Bearer ${as}` }),
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound,
      bindings: {
        CREDENTIAL_KEY: btoa('k'.repeat(32)),
        SPOTIFY_CLIENT_ID: 'spotify-client',
        SPOTIFY_CLIENT_SECRET: 'spotify-secret',
        X_CLIENT_ID: 'x-client',
        GOOGLE_CLIENT_ID: '123-abc.apps.googleusercontent.com',
      },
    });
    token = await runtime.token('http-owner');
  });
  afterAll(async () => runtime?.close());

  it('needs a connection before an import starts', async () => {
    const response = await call('/imports/spotify', 'PUT', {});
    expect(response.status).toBe(409);
    expect(response.body.error?.code ?? response.body.code).toBe('connection_required');
  });

  it('exchanges the app’s code, keeps the secret server-side and starts a Spotify backfill', async () => {
    const rejected = await call('/connections/spotify/authorization-code', 'POST', {
      code: 'code',
      codeVerifier: 'v'.repeat(43),
      redirectUri: 'https://evil.example/callback',
    });
    expect(rejected.status).toBe(422);
    const connected = await call('/connections/spotify/authorization-code', 'POST', {
      code: 'code',
      codeVerifier: 'v'.repeat(43),
      redirectUri: 'zine://oauth/callback',
    });
    expect(connected.status).toBe(200);
    const exchange = seen.find((s) => s.url.href === 'https://accounts.spotify.com/api/token')!;
    expect(exchange.authorization).toBe(`Basic ${btoa('spotify-client:spotify-secret')}`);
    expect(new URLSearchParams(exchange.body).get('code_verifier')).toBe('v'.repeat(43));
    const stored = await runtime.db
      .prepare(
        "SELECT credentials,scopes FROM connections WHERE owner_id='http-owner' AND provider='spotify'"
      )
      .first<Json>();
    expect(stored!.credentials).not.toContain('spotify-refresh');
    expect(stored!.scopes).toBe('user-library-read');
    const started = await call('/imports/spotify', 'PUT', {});
    expect(started.status).toBe(200);
    expect(started.body.import).toMatchObject({
      provider: 'spotify',
      target: 'spotify:saved-episodes',
      status: 'active',
      backfill: 'pending',
    });
    const listed = await call('/imports');
    expect(listed.body.imports).toHaveLength(1);
    const queued = await runtime.db
      .prepare("SELECT COUNT(*) AS n FROM jobs WHERE owner_id='http-owner' AND kind='sync'")
      .first<number>('n');
    expect(queued).toBe(1);
  });

  it('connects X with its user id and refuses an X backfill', async () => {
    const connected = await call('/connections/x/authorization-code', 'POST', {
      code: 'code',
      codeVerifier: 'v'.repeat(43),
      redirectUri: 'zine://oauth/callback',
    });
    expect(connected.status).toBe(200);
    const exchange = seen.find((s) => s.url.href === 'https://api.x.com/2/oauth2/token')!;
    // A public (PKCE-only) client sends its id in the body and no secret.
    expect(exchange.authorization).toBeNull();
    expect(new URLSearchParams(exchange.body).get('client_id')).toBe('x-client');
    const user = await runtime.db
      .prepare(
        "SELECT provider_user_id FROM connections WHERE owner_id='http-owner' AND provider='x'"
      )
      .first<string>('provider_user_id');
    expect(user).toBe('777');
    expect((await call('/imports/x', 'PUT', { backfill: true })).status).toBe(422);
    const started = await call('/imports/x', 'PUT', {});
    expect(started.body.import.backfill).toBe('none');
  });

  it('asks for a Zine playlist when YouTube was granted read-only access', async () => {
    const connected = await call('/connections/google/authorization-code', 'POST', {
      code: 'code',
      codeVerifier: 'v'.repeat(43),
      redirectUri: 'com.googleusercontent.apps.123-abc:/oauth2redirect',
    });
    expect(connected.status).toBe(200);
    const missing = await call('/imports/youtube', 'PUT', {});
    expect(missing.status).toBe(422);
    const started = await call('/imports/youtube', 'PUT', { playlistId: 'PLchosen' });
    expect(started.body.import.target).toBe('youtube:playlist:PLchosen');
  });

  it('stops an import on disconnect and keeps it listed as paused', async () => {
    expect((await call('/connections/x', 'DELETE')).status).toBe(204);
    const listed = await call('/imports');
    const x = (listed.body.imports as Json[]).find((row) => row.provider === 'x')!;
    expect(x.status).toBe('paused');
    expect((await call('/imports/x', 'DELETE')).status).toBe(204);
  });
});
