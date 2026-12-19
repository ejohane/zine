interface Env {
  ASSETS: { fetch: (request: Request) => Promise<Response> };
}
/** The app's home. The myzine.app Worker (apps/web) hands it every path but its public pages. */
const WEB_HOST = 'myzine.app';
/** Where the app lived until December 2026; its pages now move to myzine.app. */
const PREVIOUS_HOST = 'api-next.myzine.app';
const CSP = [
  "default-src 'self'",
  "script-src 'self' https://clerk.myzine.app https://challenges.cloudflare.com",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' https: data: blob:",
  "font-src 'self' https: data:",
  "connect-src 'self' https://api-next.myzine.app https://clerk.myzine.app https://*.clerk.com",
  'frame-src https://challenges.cloudflare.com https://clerk.myzine.app https://accounts.myzine.app',
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self' https://clerk.myzine.app",
].join('; ');
// A path under /next/ that names a file (the build's assets, icons, manifest, service worker).
const isFile = (path: string) => /\.[a-z0-9]+$/i.test(path);

function secure(response: Response, path: string) {
  response.headers.set('X-Content-Type-Options', 'nosniff');
  response.headers.set('Referrer-Policy', 'no-referrer');
  response.headers.set('X-Frame-Options', 'DENY');
  response.headers.set(
    'Cache-Control',
    path.startsWith('/assets/') ? 'public, max-age=31536000, immutable' : 'no-cache'
  );
  response.headers.set('Content-Security-Policy', CSP);
  return response;
}

export default {
  async fetch(request: Request, env: Env) {
    const url = new URL(request.url);
    const onWeb = url.hostname === WEB_HOST;
    const file = url.pathname.startsWith('/next/') && isFile(url.pathname);
    // Pages at the old address go to myzine.app, keeping an open bookmark (?bookmark=…).
    if (url.hostname === PREVIOUS_HOST && !file)
      return Response.redirect(`https://${WEB_HOST}/${url.search}`, 308);
    // The build's files stay under /next/ everywhere; only the page address differs.
    if (!onWeb && url.pathname === '/next') return Response.redirect(url.origin + '/next/', 308);
    if (!onWeb && !url.pathname.startsWith('/next/'))
      return new Response('Not found', { status: 404 });
    // On myzine.app every page address is the app; on previews it lives at /next/.
    const path = file ? url.pathname.slice('/next'.length) : '/index.html';
    url.pathname = path;
    const result = await env.ASSETS.fetch(new Request(url, request));
    if (onWeb && path === '/manifest.webmanifest' && result.ok) {
      const manifest = (await result.json()) as Record<string, unknown>;
      const rooted = { ...manifest, id: '/', start_url: '/', scope: '/' };
      return secure(
        new Response(JSON.stringify(rooted), {
          headers: { 'Content-Type': 'application/manifest+json' },
        }),
        path
      );
    }
    const response = secure(new Response(result.body, result), path);
    if (path === '/sw.js') response.headers.set('Service-Worker-Allowed', onWeb ? '/' : '/next/');
    return response;
  },
};
