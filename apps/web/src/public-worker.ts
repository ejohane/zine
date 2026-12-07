export interface PublicWorkerEnv {
  ASSETS: { fetch(request: Request): Promise<Response> };
  API?: { fetch(request: Request): Promise<Response> };
  UPSTREAM_API_URL?: string;
  PREVIEW_READ_ONLY?: string;
}
const proxyHeaders = [
  'accept',
  'authorization',
  'content-type',
  'idempotency-key',
  'x-zine-client-request-id',
  'x-zine-interaction-id',
  'x-zine-trace-id',
];
const publicPages = ['/', '/about/', '/privacy/', '/terms/'];

// Clerk keeps `__client_uat` (optionally suffixed per instance) on the app domain. It is a
// non-zero timestamp while a session exists and `0` or absent when signed out.
function hasClerkSession(request: Request): boolean {
  const cookie = request.headers.get('cookie') ?? '';
  return cookie
    .split(';')
    .map((part) => part.trim().split('='))
    .some(([name, value]) => /^__client_uat(_|$)/.test(name ?? '') && !!value && value !== '0');
}

function robotsTxt(origin: string): string {
  return [
    'User-agent: *',
    'Allow: /',
    'Disallow: /api/',
    'Disallow: /trpc/',
    '',
    `Sitemap: ${origin}/sitemap.xml`,
    '',
  ].join('\n');
}

function sitemapXml(origin: string): string {
  const urls = publicPages.map((path) => `  <url><loc>${origin}${path}</loc></url>`).join('\n');
  return `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls}\n</urlset>\n`;
}

export async function publicWorkerFetch(request: Request, env: PublicWorkerEnv): Promise<Response> {
  const url = new URL(request.url);
  const noStore = { 'Cache-Control': 'no-store' };
  if (
    ['/.well-known/apple-app-site-association', '/apple-app-site-association'].includes(
      url.pathname
    )
  ) {
    return Response.json(
      {
        applinks: {
          details: [{ appIDs: ['TRA7965NM5.app.zine.native'], components: [{ '/': '/item/*' }] }],
        },
      },
      { headers: { 'Cache-Control': 'public, max-age=3600' } }
    );
  }
  const cacheable = { 'Cache-Control': 'public, max-age=3600' };
  if (url.pathname === '/robots.txt') {
    return new Response(robotsTxt(url.origin), {
      headers: { 'Content-Type': 'text/plain; charset=utf-8', ...cacheable },
    });
  }
  if (url.pathname === '/sitemap.xml') {
    return new Response(sitemapXml(url.origin), {
      headers: { 'Content-Type': 'application/xml; charset=utf-8', ...cacheable },
    });
  }
  // Signed-out visitors (including URL-categorization crawlers) get the public About page at
  // the root instead of an empty app shell. Signed-in visitors keep the app shell, which
  // routes `/` to `/home`.
  if (
    url.pathname === '/' &&
    ['GET', 'HEAD'].includes(request.method) &&
    !hasClerkSession(request)
  ) {
    const about = await env.ASSETS.fetch(
      new Request(new URL('/about/', url), { method: request.method, headers: request.headers })
    );
    const headers = new Headers(about.headers);
    headers.set('Cache-Control', 'no-store');
    headers.append('Vary', 'Cookie');
    return new Response(about.body, { status: about.status, headers });
  }
  if (/^\/(p|i)(\/|$)/.test(url.pathname)) {
    return new Response(null, { status: 404, headers: noStore });
  }
  const upstream = env.UPSTREAM_API_URL;
  if (url.pathname.startsWith('/api/v1/') || url.pathname.startsWith('/trpc/')) {
    if (!env.API || !upstream)
      return Response.json({ error: 'API is not configured.' }, { status: 503, headers: noStore });
    if (env.PREVIEW_READ_ONLY === 'true' && !['GET', 'HEAD', 'OPTIONS'].includes(request.method))
      return Response.json(
        { error: 'This preview is read-only. Configure an isolated backend to enable writes.' },
        { status: 403, headers: noStore }
      );
    const headers = new Headers();
    for (const name of proxyHeaders) {
      const value = request.headers.get(name);
      if (value) headers.set(name, value);
    }
    const response = await env.API.fetch(
      new Request(new URL(url.pathname + url.search, upstream), {
        method: request.method,
        headers,
        body: ['GET', 'HEAD'].includes(request.method) ? undefined : request.body,
        redirect: 'manual',
        ...{ duplex: 'half' },
      })
    );
    const output = new Headers(response.headers);
    output.set('Cache-Control', 'no-store');
    return new Response(response.body, { status: response.status, headers: output });
  }
  return env.ASSETS.fetch(request);
}
export default { fetch: publicWorkerFetch };
