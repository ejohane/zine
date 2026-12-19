import { describe, expect, test } from 'bun:test';
import worker from './index';

// Stands in for the asset binding: answers with the path it was asked for.
const env = {
  ASSETS: {
    fetch: async (request: Request) => {
      const path = new URL(request.url).pathname;
      if (path === '/manifest.webmanifest')
        return Response.json({ name: 'Zine', id: '/next/', start_url: '/next/', scope: '/next/' });
      return new Response(path);
    },
  },
};
const get = (url: string) => worker.fetch(new Request(url), env);

describe('web app worker', () => {
  test.each(['/', '/home', '/sign-in', '/?bookmark=itm_1'])(
    'serves the app at %s on myzine.app',
    async (path) => {
      expect(await (await get('https://myzine.app' + path)).text()).toBe('/index.html');
    }
  );

  test('serves the build files under /next/ on myzine.app', async () => {
    const response = await get('https://myzine.app/next/assets/index-abc.js');
    expect(await response.text()).toBe('/assets/index-abc.js');
    expect(response.headers.get('cache-control')).toContain('immutable');
    expect(response.headers.get('content-security-policy')).toContain(
      "connect-src 'self' https://api-next.myzine.app"
    );
  });

  test('lets the service worker control all of myzine.app', async () => {
    const response = await get('https://myzine.app/next/sw.js');
    expect(response.headers.get('service-worker-allowed')).toBe('/');
  });

  test('roots the manifest on myzine.app', async () => {
    const manifest = await (await get('https://myzine.app/next/manifest.webmanifest')).json();
    expect(manifest).toMatchObject({ name: 'Zine', id: '/', start_url: '/', scope: '/' });
  });

  test.each([
    ['https://api-next.myzine.app/next/', 'https://myzine.app/'],
    ['https://api-next.myzine.app/next', 'https://myzine.app/'],
    ['https://api-next.myzine.app/next/?bookmark=itm_1', 'https://myzine.app/?bookmark=itm_1'],
  ])('moves %s to myzine.app', async (from, to) => {
    const response = await get(from);
    expect(response.status).toBe(308);
    expect(response.headers.get('location')).toBe(to);
  });

  test('still serves files at the old address, so installed copies can update', async () => {
    const response = await get('https://api-next.myzine.app/next/sw.js');
    expect(await response.text()).toBe('/sw.js');
    expect(response.headers.get('service-worker-allowed')).toBe('/next/');
  });

  test('keeps previews under /next/', async () => {
    expect(await (await get('https://next-my-branch.myzine.app/next/')).text()).toBe('/index.html');
    expect(
      await (await get('https://next-my-branch.myzine.app/next/icons/icon-192.png')).text()
    ).toBe('/icons/icon-192.png');
    expect((await get('https://next-my-branch.myzine.app/v1/me')).status).toBe(404);
  });
});
