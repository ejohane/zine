import { describe, expect, test, vi } from 'vitest';
import worker, { type PublicWorkerEnv } from './public-worker';

function environment(): PublicWorkerEnv {
  return {
    ASSETS: { fetch: vi.fn(async () => new Response('app shell')) },
    API: { fetch: vi.fn(async () => Response.json({ ok: true })) },
    UPSTREAM_API_URL: 'https://api.example.test',
  };
}

describe('web host', () => {
  test.each(['/p/id', '/i/id'])(
    'retires %s without loading publication data or the app shell',
    async (path) => {
      const env = environment();
      const response = await worker.fetch(new Request(`https://myzine.app${path}`), env);
      expect(response.status).toBe(404);
      expect(response.headers.get('cache-control')).toBe('no-store');
      expect(env.API!.fetch).not.toHaveBeenCalled();
      expect(env.ASSETS.fetch).not.toHaveBeenCalled();
    }
  );

  test.each(['/.well-known/apple-app-site-association', '/apple-app-site-association'])(
    'serves native bookmark association at %s without auth or redirects',
    async (path) => {
      const env = environment();
      const response = await worker.fetch(new Request(`https://myzine.app${path}`), env);
      expect(response.status).toBe(200);
      expect(response.headers.get('content-type')).toContain('application/json');
      expect(await response.json()).toEqual({
        applinks: {
          details: [
            {
              appIDs: ['TRA7965NM5.app.zine.native'],
              components: [{ '/': '/item/*' }, { '/': '/z/*' }, { '/': '/s/*' }],
            },
          ],
        },
      });
      expect(env.API!.fetch).not.toHaveBeenCalled();
      expect(env.ASSETS.fetch).not.toHaveBeenCalled();
    }
  );

  test('answers a zine link opened outside the app without loading the zine', async () => {
    const env = environment();
    const response = await worker.fetch(new Request('https://myzine.app/z/abc234xyz9'), env);
    expect(response.status).toBe(200);
    expect(response.headers.get('content-type')).toContain('text/html');
    expect(await response.text()).toContain('Zine app');
    expect(env.API!.fetch).not.toHaveBeenCalled();
    expect(env.ASSETS.fetch).not.toHaveBeenCalled();
  });

  test('shows a shared item outside the app with a Messages preview', async () => {
    const env = environment();
    const fetchMock = vi.fn(async () =>
      Response.json({
        kind: 'item',
        author: { name: 'Erik' },
        card: {
          content: {
            url: 'https://www.youtube.com/watch?v=abc',
            title: 'Memory & <the> machine',
            thumbnail: 'https://api-next.myzine.app/v1/img/items/itm_1/thumbnail',
            creator: { name: 'Latent Space' },
            summary: 'A long talk.',
          },
        },
      })
    );
    vi.stubGlobal('fetch', fetchMock);
    try {
      const response = await worker.fetch(new Request('https://myzine.app/s/abc234xyz9'), env);
      expect(response.status).toBe(200);
      expect(fetchMock).toHaveBeenCalledWith(
        'https://api-next.myzine.app/v1/shared/items/abc234xyz9',
        expect.anything()
      );
      const html = await response.text();
      expect(html).toContain(
        '<meta property="og:title" content="Memory &amp; &lt;the&gt; machine">'
      );
      expect(html).toContain(
        '<meta property="og:image" content="https://api-next.myzine.app/v1/img/items/itm_1/thumbnail">'
      );
      expect(html).toContain('Erik shared this on Zine');
      expect(html).toContain('href="https://www.youtube.com/watch?v=abc"');
      expect(html).not.toContain('<the>');
      expect(env.ASSETS.fetch).not.toHaveBeenCalled();
    } finally {
      vi.unstubAllGlobals();
    }
  });

  test('says a shared item link no longer works when the API has none', async () => {
    const env = environment();
    vi.stubGlobal(
      'fetch',
      vi.fn(async () => new Response('{}', { status: 404 }))
    );
    try {
      const response = await worker.fetch(new Request('https://myzine.app/s/abc234xyz9'), env);
      expect(response.status).toBe(404);
      expect(await response.text()).toContain('Link not found');
    } finally {
      vi.unstubAllGlobals();
    }
  });

  test('serves the authenticated web app shell for bookmark fallback links', async () => {
    const env = environment();
    const response = await worker.fetch(new Request('https://myzine.app/item/a-public'), env);
    expect(await response.text()).toBe('app shell');
    expect(env.API!.fetch).not.toHaveBeenCalled();
  });

  test('serves the app for ordinary routes', async () => {
    const env = environment();
    const response = await worker.fetch(new Request('https://myzine.app/home'), env);
    expect(await response.text()).toBe('app shell');
    expect(env.API!.fetch).not.toHaveBeenCalled();
  });

  test('serves the About page at the root to signed-out visitors', async () => {
    const env = environment();
    vi.mocked(env.ASSETS.fetch).mockImplementation(
      async (request) =>
        new Response(new URL(request.url).pathname === '/about/' ? 'about page' : 'app shell')
    );
    for (const cookie of [undefined, '__client_uat=0', '__client_uat_GlmVF9-F=0; other=1']) {
      const response = await worker.fetch(
        new Request('https://myzine.app/', { headers: cookie ? { cookie } : {} }),
        env
      );
      expect(response.status).toBe(200);
      expect(await response.text()).toBe('about page');
      expect(response.headers.get('cache-control')).toBe('no-store');
      expect(response.headers.get('vary')).toContain('Cookie');
    }
  });

  test.each(['__client_uat=1796175350', 'a=b; __client_uat_GlmVF9-F=1796175350'])(
    'keeps the app shell at the root for signed-in visitors (%s)',
    async (cookie) => {
      const env = environment();
      const response = await worker.fetch(
        new Request('https://myzine.app/', { headers: { cookie } }),
        env
      );
      expect(await response.text()).toBe('app shell');
    }
  );

  test('serves a real robots.txt that points to the sitemap', async () => {
    const env = environment();
    const response = await worker.fetch(new Request('https://myzine.app/robots.txt'), env);
    expect(response.headers.get('content-type')).toContain('text/plain');
    const body = await response.text();
    expect(body).toContain('User-agent: *');
    expect(body).toContain('Sitemap: https://myzine.app/sitemap.xml');
    expect(env.ASSETS.fetch).not.toHaveBeenCalled();
  });

  test('serves a sitemap of the public pages', async () => {
    const env = environment();
    const response = await worker.fetch(new Request('https://myzine.app/sitemap.xml'), env);
    expect(response.headers.get('content-type')).toContain('application/xml');
    const body = await response.text();
    for (const path of ['/', '/about/', '/privacy/', '/terms/']) {
      expect(body).toContain(`<loc>https://myzine.app${path}</loc>`);
    }
    expect(env.ASSETS.fetch).not.toHaveBeenCalled();
  });

  test('preserves API auth and idempotency without forwarding cookies', async () => {
    const env = environment();
    const response = await worker.fetch(
      new Request('https://myzine.app/api/v1/bookmarks', {
        method: 'POST',
        headers: {
          authorization: 'Bearer token',
          'idempotency-key': 'same-key',
          'content-type': 'application/json',
          cookie: 'private',
        },
        body: JSON.stringify({ url: 'https://example.com' }),
      }),
      env
    );
    expect(response.status).toBe(200);
    const forwarded = vi.mocked(env.API!.fetch).mock.calls[0][0];
    expect(forwarded.url).toBe('https://api.example.test/api/v1/bookmarks');
    expect(forwarded.headers.get('idempotency-key')).toBe('same-key');
    expect(forwarded.headers.get('authorization')).toBe('Bearer token');
    expect(forwarded.headers.has('cookie')).toBe(false);
    expect(await forwarded.json()).toEqual({ url: 'https://example.com' });
    expect(response.headers.get('cache-control')).toBe('no-store');
  });

  test('read-only preview blocks mutations and still permits reads', async () => {
    const env = environment();
    env.PREVIEW_READ_ONLY = 'true';
    expect(
      (
        await worker.fetch(
          new Request('https://preview.test/api/v1/bookmarks', { method: 'POST' }),
          env
        )
      ).status
    ).toBe(403);
    expect(env.API!.fetch).not.toHaveBeenCalled();
    expect(
      (await worker.fetch(new Request('https://preview.test/api/v1/bookmarks'), env)).status
    ).toBe(200);
  });

  test('reports an unavailable API binding', async () => {
    const env = environment();
    delete env.API;
    expect(
      (await worker.fetch(new Request('https://myzine.app/api/v1/bookmarks'), env)).status
    ).toBe(503);
  });

  describe('with the web app bound', () => {
    function withApp() {
      const env = environment();
      env.NEXT_WEB = { fetch: vi.fn(async () => new Response('next app')) };
      return env;
    }
    const signedIn = { cookie: '__client_uat=1734567890' };

    test.each([
      '/',
      '/home',
      '/library/bookmarks',
      '/sign-in',
      '/next/assets/index.js',
      '/?bookmark=itm_1',
    ])('hands %s to the web app when signed in', async (path) => {
      const env = withApp();
      const response = await worker.fetch(
        new Request(`https://myzine.app${path}`, { headers: signedIn }),
        env
      );
      expect(await response.text()).toBe('next app');
      expect(env.ASSETS.fetch).not.toHaveBeenCalled();
    });

    test('still shows About at the root to signed-out visitors', async () => {
      const env = withApp();
      await worker.fetch(new Request('https://myzine.app/'), env);
      expect(env.NEXT_WEB!.fetch).not.toHaveBeenCalled();
      expect(env.ASSETS.fetch).toHaveBeenCalled();
    });

    test.each([
      '/about/',
      '/privacy/',
      '/terms',
      '/assets/public-pages.css',
      '/favicon.png',
      '/pwa/pwa-192x192.png',
    ])('keeps serving the public file %s itself', async (path) => {
      const env = withApp();
      await worker.fetch(new Request(`https://myzine.app${path}`, { headers: signedIn }), env);
      expect(env.NEXT_WEB!.fetch).not.toHaveBeenCalled();
      expect(env.ASSETS.fetch).toHaveBeenCalled();
    });

    test('keeps zine links, the old API proxy and app association out of the web app', async () => {
      const env = withApp();
      await worker.fetch(new Request('https://myzine.app/z/abc234xyz9'), env);
      await worker.fetch(new Request('https://myzine.app/api/v1/bookmarks'), env);
      await worker.fetch(
        new Request('https://myzine.app/.well-known/apple-app-site-association'),
        env
      );
      expect(env.NEXT_WEB!.fetch).not.toHaveBeenCalled();
    });

    test('retires the old app service worker', async () => {
      const env = withApp();
      const response = await worker.fetch(new Request('https://myzine.app/sw.js'), env);
      expect(response.headers.get('content-type')).toContain('javascript');
      expect(await response.text()).toContain('unregister()');
      expect(env.NEXT_WEB!.fetch).not.toHaveBeenCalled();
    });

    test('sends www to the one app address', async () => {
      const response = await worker.fetch(
        new Request('https://www.myzine.app/library?x=1'),
        withApp()
      );
      expect(response.status).toBe(308);
      expect(response.headers.get('location')).toBe('https://myzine.app/library?x=1');
    });
  });
});
