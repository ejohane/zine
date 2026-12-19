export interface PublicWorkerEnv {
  ASSETS: { fetch(request: Request): Promise<Response> };
  API?: { fetch(request: Request): Promise<Response> };
  UPSTREAM_API_URL?: string;
  PREVIEW_READ_ONLY?: string;
  /** Origin of the Zine API that serves `/v1/shared/items/{code}` (apps/api). */
  SHARED_API_ORIGIN?: string;
  /**
   * The Zine web app (apps/next-web, the `zine-next-web` Worker). When bound, it is the app
   * signed-in people get at myzine.app; this Worker keeps only the public pages and links.
   */
  NEXT_WEB?: { fetch(request: Request): Promise<Response> };
}
const DEFAULT_SHARED_API_ORIGIN = 'https://api-next.myzine.app';
// The public TestFlight link: anyone can join (docs/testflight-release.md).
const GET_ZINE_URL = 'https://testflight.apple.com/join/nMmp1tpP';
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
// What this Worker still serves itself once the web app (NEXT_WEB) owns everything else: the
// public pages and the files they load. Everything outside this list goes to the web app.
const PUBLIC_FILES =
  /^\/(about|privacy|terms)(\/(index\.html)?)?$|^\/assets\/|^\/pwa\/|^\/(favicon\.png|zine-logo\.png)$/;
// The previous web app installed a service worker at /sw.js that serves its cached shell. Once
// the new app owns the site, the browser's update check fetches this instead: it removes itself
// and reloads open pages, so they load the new app from the network.
const RETIRED_SERVICE_WORKER = `self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.map(key=>caches.delete(key)))).then(()=>self.registration.unregister()).then(()=>self.clients.matchAll({type:'window'})).then(clients=>clients.forEach(client=>client.navigate(client.url)))));
`;

// Clerk keeps `__client_uat` (optionally suffixed per instance) on the app domain. It is a
// non-zero timestamp while a session exists and `0` or absent when signed out.
function hasClerkSession(request: Request): boolean {
  const cookie = request.headers.get('cookie') ?? '';
  return cookie
    .split(';')
    .map((part) => part.trim().split('='))
    .some(([name, value]) => /^__client_uat(_|$)/.test(name ?? '') && !!value && value !== '0');
}

// A zine link opened outside the app (no app installed, or a long press in Safari). Zines are
// read in the iPhone app only; this page says so without showing the zine or spending the link.
function zineLinkPage(): string {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>A zine for you</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0a0a0b;color:#f5f5f3;font:17px/1.45 -apple-system,system-ui,sans-serif}main{max-width:22rem;padding:2rem}h1{font-size:2rem;line-height:1.05;margin:0 0 .75rem}p{color:#a3a3a8;margin:0}</style>
</head><body><main><h1>Someone sent you a zine.</h1><p>Zines open in the Zine app for iPhone. Install it, then tap the link again.</p></main></body></html>`;
}

type SharedItem = {
  author?: { name?: string | null };
  card?: {
    content?: {
      url?: string;
      title?: string | null;
      thumbnail?: string | null;
      creator?: string | { name?: string } | null;
      summary?: string | null;
      description?: string | null;
      preview?: string | null;
    };
  };
};

const escapeHtml = (value: string) =>
  value.replace(
    /[&<>"']/g,
    (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!
  );
const httpsUrl = (value: unknown) =>
  typeof value === 'string' && /^https:\/\//i.test(value) ? value : null;
const clip = (value: string, limit: number) =>
  value.length > limit ? value.slice(0, limit - 1).trimEnd() + '…' : value;

async function sharedItem(env: PublicWorkerEnv, code: string): Promise<SharedItem | null> {
  const origin = env.SHARED_API_ORIGIN || DEFAULT_SHARED_API_ORIGIN;
  try {
    const response = await fetch(`${origin}/v1/shared/items/${code}`, {
      headers: { accept: 'application/json' },
    });
    return response.ok ? ((await response.json()) as SharedItem) : null;
  } catch {
    return null;
  }
}

// An item link opened outside the app (no app installed, or a link preview in Messages). Shows
// what the item is, with Open Graph tags for the preview; the app opens these links itself.
function itemLinkPage(item: SharedItem | null, pageUrl: string): string {
  const content = item?.card?.content;
  const title =
    content?.title?.trim() || (content ? 'Something worth your time' : 'Link not found');
  const creator =
    typeof content?.creator === 'string' ? content.creator : (content?.creator?.name ?? null);
  const author = item?.author?.name?.trim() || null;
  const blurb = [content?.summary, content?.description, content?.preview]
    .find((value) => typeof value === 'string' && value.trim())
    ?.trim();
  const image = httpsUrl(content?.thumbnail);
  const original = httpsUrl(content?.url);
  const kicker = content ? (author ? `${author} shared this on Zine` : 'Shared on Zine') : null;
  const description = content
    ? clip(blurb || [creator, 'Open it in Zine.'].filter(Boolean).join(' · '), 200)
    : 'This link no longer works.';
  const meta = [
    `<meta property="og:site_name" content="Zine">`,
    `<meta property="og:type" content="website">`,
    `<meta property="og:url" content="${escapeHtml(pageUrl)}">`,
    `<meta property="og:title" content="${escapeHtml(title)}">`,
    `<meta property="og:description" content="${escapeHtml(description)}">`,
    image ? `<meta property="og:image" content="${escapeHtml(image)}">` : '',
    `<meta name="twitter:card" content="${image ? 'summary_large_image' : 'summary'}">`,
  ].join('');
  const body = content
    ? [
        kicker ? `<p class="k">${escapeHtml(kicker)}</p>` : '',
        image ? `<img src="${escapeHtml(image)}" alt="">` : '',
        `<h1>${escapeHtml(title)}</h1>`,
        creator ? `<p class="c">${escapeHtml(creator)}</p>` : '',
        blurb ? `<p>${escapeHtml(clip(blurb, 320))}</p>` : '',
        '<div class="b">',
        original ? `<a class="o" href="${escapeHtml(original)}">Open original</a>` : '',
        `<a href="${GET_ZINE_URL}">Get Zine for iPhone</a>`,
        '</div>',
      ].join('')
    : `<h1>Link not found</h1><p>This link no longer works. Ask whoever sent it for a new one.</p>`;
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${escapeHtml(title)} · Zine</title>${meta}
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0a0a0b;color:#f5f5f3;font:17px/1.45 -apple-system,system-ui,sans-serif}main{max-width:30rem;padding:2rem}h1{font-size:2rem;line-height:1.08;margin:0 0 .5rem;letter-spacing:-.02em}p{color:#a3a3a8;margin:0 0 1rem}.k{color:#ff7a45;font-size:13px;font-weight:600;letter-spacing:.06em;text-transform:uppercase}.c{color:#f5f5f3;font-weight:500}img{width:100%;border-radius:14px;margin:0 0 1.25rem;display:block}.b{display:flex;gap:.75rem;flex-wrap:wrap;margin-top:1.5rem}.b a{flex:1;text-align:center;padding:.85rem 1.2rem;border-radius:999px;background:#232326;color:#f5f5f3;font-weight:600;text-decoration:none;white-space:nowrap}.b a.o{background:#f5f5f3;color:#0a0a0b}</style>
</head><body><main>${body}</main></body></html>`;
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
          details: [
            {
              appIDs: ['TRA7965NM5.app.zine.native'],
              components: [{ '/': '/item/*' }, { '/': '/z/*' }, { '/': '/s/*' }],
            },
          ],
        },
      },
      { headers: { 'Cache-Control': 'public, max-age=3600' } }
    );
  }
  const cacheable = { 'Cache-Control': 'public, max-age=3600' };
  // One address for the app: Clerk sessions and the API's allowed origins name myzine.app.
  if (env.NEXT_WEB && url.hostname === 'www.myzine.app') {
    url.hostname = 'myzine.app';
    return Response.redirect(url.toString(), 308);
  }
  if (env.NEXT_WEB && url.pathname === '/sw.js') {
    return new Response(RETIRED_SERVICE_WORKER, {
      headers: { 'Content-Type': 'text/javascript; charset=utf-8', ...noStore },
    });
  }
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
  if (/^\/z\/[a-z0-9]{6,32}\/?$/.test(url.pathname) && ['GET', 'HEAD'].includes(request.method)) {
    return new Response(zineLinkPage(), {
      headers: { 'Content-Type': 'text/html; charset=utf-8', ...noStore },
    });
  }
  const itemLink = /^\/s\/([a-z0-9]{6,32})\/?$/.exec(url.pathname);
  if (itemLink && ['GET', 'HEAD'].includes(request.method)) {
    const item = await sharedItem(env, itemLink[1]!);
    return new Response(itemLinkPage(item, `${url.origin}/s/${itemLink[1]}`), {
      status: item ? 200 : 404,
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'public, max-age=300',
      },
    });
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
  // The web app owns every other path; the old app's API proxy above stays for older clients.
  if (env.NEXT_WEB && !PUBLIC_FILES.test(url.pathname)) return env.NEXT_WEB.fetch(request);
  return env.ASSETS.fetch(request);
}
export default { fetch: publicWorkerFetch };
