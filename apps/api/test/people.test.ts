import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { save, saveSchema } from '../src/items';
import { requiredScope } from '../src/permissions';
import { responseContract } from '../src/openapi';
import {
  AvatarLimited,
  largerAvatar,
  refreshXAvatars,
  xAvatarNow,
  type XUserLookup,
} from '../src/people-avatars';
import { ProviderError } from '../src/remote';
import { lookUpPendingProfiles, type ProfileContext } from '../src/people-profiles';
import { resolvePendingSources, type SourceFacts } from '../src/people-sources';
import { refreshPeople } from '../src/people';
import { makeQuote } from '../src/people-quotes';
import type { Env } from '../src/types';

const ORIGIN = 'https://api.test';
const OWNER = { userId: 'people-owner', contributor: 'fixture' };
type Json = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

const senraNotes =
  'Show notes https://x.com/davidsenra https://www.instagram.com/davidsenra https://www.threads.com/@davidsenra';

describe('people', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>;
  let env: Env;
  let token: string;
  let readerToken: string;
  let sequence = 0;

  async function call(path: string, method = 'GET', body?: unknown, bearer = token) {
    const response = await runtime.mf.dispatchFetch(`${ORIGIN}/v1${path}`, {
      method,
      headers: {
        authorization: `Bearer ${bearer}`,
        ...(body === undefined ? {} : { 'content-type': 'application/json' }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, body: (text ? JSON.parse(text) : null) as Json };
  }
  const contract = (method: string, path: string, status: number, body: unknown) =>
    expect(responseContract(method, path, status)!.safeParse(body).error?.issues ?? []).toEqual([]);
  async function sql(query: string, ...params: unknown[]) {
    await runtime.db
      .prepare(query)
      .bind(...params)
      .run();
  }
  /** Forgets the kept builds, so the next look is worked out from the library as it is now. */
  const forgetBuilds = () => sql('DELETE FROM people_builds');
  async function item(url: string, fields: Record<string, unknown>) {
    const saved = await save(env, OWNER, saveSchema.parse({ url }));
    for (const [field, value] of Object.entries(fields)) {
      const at = new Date(Date.UTC(2026, 0, 1, 0, 0, ++sequence)).toISOString();
      await sql(
        'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,?,?,NULL,?,?,?,0,?,?)',
        `enr_ppl${String(sequence).padStart(4, '0')}`,
        saved.body.item.contentId,
        field,
        JSON.stringify(value),
        JSON.stringify({ method: 'fixture' }),
        'fixture',
        'source',
        at,
        at
      );
    }
    return saved.body.item.id as string;
  }

  /** X handles unavatar.io was asked about, through the Worker's own fetch. */
  const unavatarAsked: string[] = [];
  /** Handles unavatar.io has a picture for; empty until a test adds one. */
  const unavatarHas = new Set<string>();
  beforeAll(async () => {
    runtime = await runtimeHarness({
      outbound: async (request) => {
        const url = new URL(request.url);
        if (url.hostname === 'unavatar.io') {
          const handle = url.pathname.split('/').pop()!;
          unavatarAsked.push(handle);
          return unavatarHas.has(handle)
            ? Response.json({
                status: 'success',
                data: { url: `https://pbs.twimg.com/profile_images/2/${handle}_normal.png` },
              })
            : new Response('not found', { status: 404 });
        }
        return new Response('offline', { status: 503 });
      },
    });
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
    } as unknown as Env;
    token = await runtime.token(OWNER.userId);
    readerToken = await runtime.token('people-friend');
    const now = new Date().toISOString();

    // A show hosted by two people, which the owner subscribes to.
    const show: string[] = [];
    for (const n of [1, 2, 3])
      show.push(
        await item(`https://example.com/two-hosts-${n}`, {
          creator: 'Two Hosts Pod',
          description: `Ep ${n} https://x.com/annalee https://x.com/bomartin`,
          entities: [
            { name: 'Anna Lee', kind: 'person' },
            { name: 'Bo Martin', kind: 'person' },
            { name: `Guest ${n}`, kind: 'person' },
          ],
        })
      );
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_ppl',?,'url:feed','web','https://pod.example/feed','Two Hosts Pod',?)",
      OWNER.userId,
      now
    );
    await sql(
      "INSERT INTO source_routes(id,source_id,url,kind) VALUES('route_ppl','src_ppl','https://pod.example/feed','feed')"
    );
    await sql(
      "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES('sub_ppl',?,'src_ppl','route_ppl',0,'{}','active',?,?,?)",
      OWNER.userId,
      now,
      now,
      now
    );
    await sql(
      "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES('occ_ppl',?,?,'zine:subscription','subscription','sub_ppl',?)",
      OWNER.userId,
      show[0],
      now
    );
    // One person on two platforms, joined by the same X account in their notes.
    for (const n of [1, 2])
      await item(`https://example.com/senra-${n}`, {
        creator: 'David Senra',
        description: senraNotes,
      });
    for (const n of [1, 2])
      await item(`https://example.com/founders-${n}`, {
        creator: 'Founders Podcast',
        description: senraNotes,
      });
    await item('https://example.com/imani-1', { creator: 'Imani Hart' });
    await item('https://example.com/imani-2', { creator: 'Hart, Imani' });
    // A guest named on two saves from different makers; Anna Lee named once more elsewhere.
    await item('https://example.com/carla-1', {
      creator: 'Some Blog',
      entities: [
        { name: 'Carla Ruiz', kind: 'person' },
        { name: 'Anna Lee', kind: 'person' },
      ],
    });
    await item('https://example.com/carla-2', {
      creator: 'Other Blog',
      entities: [
        { name: 'Dr. Carla Ruiz', kind: 'person' },
        { name: 'Carla Ruiz', kind: 'person' },
      ],
    });
  });
  afterAll(async () => runtime?.close());

  it('uses library scopes', () => {
    expect(requiredScope('GET', '/v1/people')).toBe('library:read');
    expect(requiredScope('POST', '/v1/people/per_x/merge')).toBe('library:write');
  });

  it('lists your circle, the people you follow and the rest of your network', async () => {
    // A friend opens a personal link of the owner's.
    const zine = await call('/zines', 'POST', { title: 'For you' });
    await call(`/zines/${zine.body.id}`, 'PATCH', {
      sections: [
        {
          id: 's1',
          title: 'Start',
          layout: 'lead',
          items: [{ itemId: (await call('/items?limit=1')).body.items[0].id }],
        },
      ],
    });
    await call(`/zines/${zine.body.id}/publish`, 'POST', {});
    const invite = await call(`/zines/${zine.body.id}/invites`, 'POST');
    expect(
      (await call(`/zine-links/${invite.body.code}/open`, 'POST', { name: 'Sam' }, readerToken))
        .status
    ).toBe(200);

    const overview = await call('/people');
    expect(overview.status).toBe(200);
    contract('GET', '/v1/people', 200, overview.body);
    expect(overview.body.circle.members).toMatchObject([{ name: 'Sam', opened: 1, received: 0 }]);
    expect(overview.body.circle.activity).toMatchObject([
      { kind: 'opened', name: 'Sam', zineTitle: 'For you' },
    ]);
    expect(overview.body.following.people.map((p: Json) => p.name).sort()).toEqual([
      'Anna Lee',
      'Bo Martin',
    ]);
    const anna = overview.body.following.people.find((p: Json) => p.name === 'Anna Lee');
    expect(anna.makes).toMatchObject([{ creator: 'Two Hosts Pod', role: 'host', following: true }]);
    expect(anna.links).toMatchObject([{ platform: 'x', handle: 'annalee' }]);
    const network = overview.body.network.people.map((p: Json) => p.name);
    expect(network).toContain('David Senra');
    expect(network).not.toContain('Founders Podcast');

    // And the other side sees the owner in their circle, with the zine they received.
    const theirs = await call('/people', 'GET', undefined, readerToken);
    expect(theirs.body.circle.activity).toMatchObject([
      { kind: 'received', zineTitle: 'For you', code: invite.body.code },
    ]);

    const page = await call('/people?section=network&limit=1');
    contract('GET', '/v1/people', 200, page.body);
    expect(page.body.people).toHaveLength(1);
    expect(page.body.nextCursor).toBe('1');
    const hosts = await call(`/people?creator=${encodeURIComponent('Two Hosts Pod')}`);
    expect(hosts.body.people.map((p: Json) => p.name).sort()).toEqual(['Anna Lee', 'Bo Martin']);
    // The people an item names, by name (case, accents and titles aside), with or without a creator.
    const named = await call(
      `/people?name=${encodeURIComponent('dr. anna LEE')}&name=Nobody%20Here&name=${encodeURIComponent('Dávid Senra')}`
    );
    contract('GET', '/v1/people', 200, named.body);
    expect(named.body.people.map((p: Json) => p.name).sort()).toEqual(['Anna Lee', 'David Senra']);
    const typed = await call('/people?q=DAV%20sen');
    contract('GET', '/v1/people', 200, typed.body);
    expect(typed.body.people.map((p: Json) => p.name)).toEqual(['David Senra']);
    expect((await call('/people?q=enra')).body.people).toEqual([]);
    const both = await call(
      `/people?creator=${encodeURIComponent('Two Hosts Pod')}&name=${encodeURIComponent('David Senra')}`
    );
    expect(both.body.people.map((p: Json) => p.name).sort()).toEqual([
      'Anna Lee',
      'Bo Martin',
      'David Senra',
    ]);
  });

  it('makes someone named on two saves a person, whose page lists those saves', async () => {
    const [carla] = (await call(`/people?name=${encodeURIComponent('Carla Ruiz')}`)).body
      .people as Json[];
    expect(carla).toMatchObject({ name: 'Carla Ruiz', makes: [], mentioned: 2, total: 2 });
    const page = await call(`/people/${carla.id}`);
    contract('GET', '/v1/people/{personId}', 200, page.body);
    expect(page.body.person.mentionedIn).toHaveLength(2);
    const urls = await Promise.all(
      page.body.person.mentionedIn.map(
        async (id: string) => (await call(`/items/${id}`)).body.content.url as string
      )
    );
    expect(urls.sort()).toEqual(['https://example.com/carla-1', 'https://example.com/carla-2']);
    // A host named on saves too stays one person, under their show's id, with both counted.
    const [anna] = (await call(`/people?name=${encodeURIComponent('Anna Lee')}`)).body
      .people as Json[];
    expect(anna).toMatchObject({ makes: [{ creator: 'Two Hosts Pod' }], mentioned: 4 });
    // Named once is not enough.
    expect((await call('/people?name=Guest%201')).body.people).toEqual([]);
  });

  it('shows where people turned up lately: your items and public ones, never whose', async () => {
    // A guest spot in the owner's own items.
    await item('https://example.com/carla-guest', {
      title: 'A long talk with Carla Ruiz',
      creator: 'Near Show',
      thumbnail: 'https://img.example/carla.jpg',
      entities: [{ name: 'Carla Ruiz', kind: 'person' }],
      transcript: {
        text: `${'Welcome back to the show, everyone. '.repeat(20)}I spent ten years building tools that nobody asked for, and every one of them taught me more than the ones people wanted. ${'Thanks for listening. '.repeat(10)}`,
      },
    });
    // Another account's items: what their subscriptions brought in from a public source (a
    // YouTube channel) shows, with only the fields Zine took from the source and matched by its
    // title; a hand save, a podcast feed's item (it may be paid), a playlist that may be private,
    // their own edits and a summary's people never do.
    const FRIEND = 'people-lately-friend';
    async function friendItem(
      url: string,
      fields: Record<string, unknown>,
      contributor: string,
      route?: { url: string; kind: string; platform: string }
    ) {
      const theirs = await save(
        env,
        { userId: FRIEND, contributor: 'fixture' },
        saveSchema.parse({ url })
      );
      for (const [field, value] of Object.entries(fields)) {
        sequence += 1;
        const at = new Date().toISOString();
        await sql(
          'INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,?,?,?,NULL,?,?,?,0,?,?)',
          `enr_lat${String(sequence).padStart(4, '0')}`,
          theirs.body.item.contentId,
          FRIEND,
          field,
          JSON.stringify(value),
          JSON.stringify({ method: 'fixture' }),
          contributor,
          'source',
          at,
          at
        );
      }
      if (route) {
        sequence += 1;
        const n = sequence;
        const at = new Date().toISOString();
        await sql(
          'INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES(?,?,?,?,?,?,?)',
          `src_lat${n}`,
          FRIEND,
          `url:${route.url}#${n}`,
          route.platform,
          route.url,
          'Feed',
          at
        );
        await sql(
          'INSERT INTO source_routes(id,source_id,url,kind) VALUES(?,?,?,?)',
          `route_lat${n}`,
          `src_lat${n}`,
          route.url,
          route.kind
        );
        await sql(
          "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES(?,?,?,?,0,'{}','active',?,?,?)",
          `sub_lat${n}`,
          FRIEND,
          `src_lat${n}`,
          `route_lat${n}`,
          at,
          at,
          at
        );
        await sql(
          "INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at) VALUES(?,?,?,'zine:subscription','subscription',?,?)",
          `occ_lat${n}`,
          FRIEND,
          theirs.body.item.id,
          `sub_lat${n}`,
          at
        );
      }
    }
    const carla = (title: string, creator: string) => ({
      title,
      creator,
      thumbnail: 'https://img.example/far.jpg',
      entities: [{ name: 'Carla Ruiz', kind: 'person' }],
    });
    const channel = {
      url: 'https://www.youtube.com/feeds/videos.xml?channel_id=UCfarawayshow0000000000',
      kind: 'youtube_feed',
      platform: 'youtube',
    };
    await friendItem(
      'https://www.youtube.com/watch?v=carlafar001',
      carla('Carla Ruiz on Faraway Show', 'Faraway Show'),
      'zine:provider',
      channel
    );
    await friendItem(
      'https://www.youtube.com/watch?v=carlasum001',
      carla('Episode two', 'Summary Show'),
      'zine:provider',
      channel
    );
    await friendItem(
      'https://example.com/carla-paid',
      carla('Carla Ruiz, members only', 'Paid Show'),
      'zine:provider',
      { url: 'https://paid.example/private/premiumsubscriberkey', kind: 'feed', platform: 'web' }
    );
    await friendItem(
      'https://www.youtube.com/watch?v=carlaply001',
      carla('Carla Ruiz on a playlist', 'Playlist Show'),
      'zine:provider',
      {
        url: 'https://www.youtube.com/playlist?list=PLsomeoneselsePrivate01',
        kind: 'youtube_playlist',
        platform: 'youtube',
      }
    );
    await friendItem(
      'https://www.youtube.com/watch?v=carlahnd001',
      carla('Carla Ruiz, saved by hand', 'Hand Show'),
      'zine:provider'
    );
    await friendItem(
      'https://www.youtube.com/watch?v=carlaedt001',
      carla('Carla Ruiz with my own title', 'Edited Show'),
      'fixture',
      channel
    );
    // A video only an uploads playlist brought in waits until YouTube, asked signed out, calls
    // it public; with no key to ask, it stays out.
    await friendItem(
      'https://www.youtube.com/watch?v=carlaown001',
      carla('Carla Ruiz, unlisted cut', 'Own Channel Show'),
      'zine:provider',
      {
        url: 'https://www.youtube.com/playlist?list=UUfriendschannel000000',
        kind: 'youtube_playlist',
        platform: 'youtube',
      }
    );
    // One the owner deleted stays gone, even though it is public.
    await friendItem(
      'https://www.youtube.com/watch?v=carlagon001',
      carla('Carla Ruiz, deleted', 'Gone Show'),
      'zine:provider',
      channel
    );
    const gone = await save(
      env,
      OWNER,
      saveSchema.parse({ url: 'https://www.youtube.com/watch?v=carlagon001' })
    );
    await sql("UPDATE personal_items SET status='deleted' WHERE id=?", gone.body.item.id);
    expect(requiredScope('GET', '/v1/people/lately')).toBe('library:read');
    const all = await call('/people/lately');
    expect(all.status).toBe(200);
    contract('GET', '/v1/people/lately', 200, all.body);
    const entries = all.body.entries as Json[];
    expect(entries.find((entry) => entry.creator === 'Faraway Show')).toMatchObject({
      kind: 'appeared',
      title: 'Carla Ruiz on Faraway Show',
      imageUrl: 'https://img.example/far.jpg',
      itemId: null,
      status: null,
    });
    expect(entries.find((entry) => entry.creator === 'Faraway Show')?.url).toContain('carlafar001');
    for (const hidden of [
      'Summary Show',
      'Gone Show',
      'Paid Show',
      'Playlist Show',
      'Hand Show',
      'Edited Show',
    ])
      expect(entries.find((entry) => entry.creator === hidden)).toBeUndefined();
    expect(JSON.stringify(all.body)).not.toContain(FRIEND);
    const guest = entries.find(
      (entry) => entry.creator === 'Near Show' && entry.person.name === 'Carla Ruiz'
    );
    expect(guest).toMatchObject({
      kind: 'appeared',
      person: { name: 'Carla Ruiz' },
      title: 'A long talk with Carla Ruiz',
      url: 'https://example.com/carla-guest',
      status: 'saved',
    });
    expect(guest!.itemId).toMatch(/^itm_/);
    // No quote yet; one is worked out from your transcript and kept only when it is word for word.
    expect(guest!.quote).toBeNull();
    const said =
      'I spent ten years building tools that nobody asked for, and every one of them taught me more than the ones people wanted.';
    const asked: string[] = [];
    const ai = (quote: string) =>
      ({
        run: async (_model: string, input: { messages: { content: string }[] }) => {
          asked.push(input.messages[0].content);
          return { response: { quote } };
        },
      }) as unknown as Env['AI'];
    await makeQuote(
      { ...env, AI: ai('Carla Ruiz said something she never said at all on this show.') },
      OWNER.userId,
      guest!.itemId as string,
      'Carla Ruiz'
    );
    let again = ((await call('/people/lately')).body.entries as Json[]).find(
      (entry) => entry.id === guest!.id
    );
    expect(again!.quote).toBeNull();
    await sql('DELETE FROM people_quotes');
    await makeQuote(
      { ...env, AI: ai(`“${said}”`) },
      OWNER.userId,
      guest!.itemId as string,
      'Carla Ruiz'
    );
    expect(asked[1]).toContain('Carla Ruiz is a guest');
    again = ((await call('/people/lately')).body.entries as Json[]).find(
      (entry) => entry.id === guest!.id
    );
    expect(again!.quote).toBe(said);
    contract('GET', '/v1/people/lately', 200, { entries: [again], nextCursor: null });
    // A newer transcript is read again.
    const [{ content_id: carlaContent }] = (
      await runtime.db
        .prepare('SELECT content_id FROM personal_items WHERE id=?')
        .bind(guest!.itemId)
        .all<{ content_id: string }>()
    ).results;
    await sql(
      "INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES('enr_quote_new',?,NULL,'transcript',?,NULL,'{}','fixture','source',5,?,?)",
      carlaContent,
      JSON.stringify({ text: 'A different transcript, read again.' }),
      new Date().toISOString(),
      new Date().toISOString()
    );
    again = ((await call('/people/lately')).body.entries as Json[]).find(
      (entry) => entry.id === guest!.id
    );
    expect(again!.quote).toBeNull();
    await sql("DELETE FROM contributions WHERE id='enr_quote_new'");
    // The same transcript, replaced in place: read again.
    await sql('DELETE FROM people_quotes');
    await makeQuote({ ...env, AI: ai(said) }, OWNER.userId, guest!.itemId as string, 'Carla Ruiz');
    await sql(
      "UPDATE contributions SET updated_at=? WHERE content_id=? AND field='transcript'",
      new Date(Date.now() + 1000).toISOString(),
      carlaContent
    );
    again = ((await call('/people/lately')).body.entries as Json[]).find(
      (entry) => entry.id === guest!.id
    );
    expect(again!.quote).toBeNull();
    // Deleted while the quote was being worked out: nothing is kept.
    await sql('DELETE FROM people_quotes');
    const vanishing = {
      run: async () => {
        await sql("UPDATE personal_items SET status='deleted' WHERE id=?", guest!.itemId);
        return { response: { quote: said } };
      },
    } as unknown as Env['AI'];
    await makeQuote({ ...env, AI: vanishing }, OWNER.userId, guest!.itemId as string, 'Carla Ruiz');
    expect(
      (await runtime.db.prepare('SELECT COUNT(*) AS n FROM people_quotes').first<{ n: number }>())!
        .n
    ).toBe(0);
    await sql("UPDATE personal_items SET status='saved' WHERE id=?", guest!.itemId);
    // People's own things are left to Made; hosts' shows count as theirs.
    expect(entries.some((entry) => entry.kind === 'made')).toBe(false);
    const made = (await call('/people/lately?kind=made')).body.entries as Json[];
    const hosted = made.find((entry) => entry.creator === 'Two Hosts Pod');
    expect(hosted).toMatchObject({ status: 'saved', person: { following: true } });

    const only = await call(`/people/lately?kind=appeared&person=${guest!.person.id}`);
    expect(only.body.entries.map((entry: Json) => entry.creator)).toEqual([
      'Faraway Show',
      'Near Show',
    ]);
    const picks = await call('/people/lately/picks');
    contract('GET', '/v1/people/lately/picks', 200, picks.body);
    expect(picks.body.picks.length).toBeLessThanOrEqual(3);
    // Deleting the item removes its quote.
    const doomed = await save(
      env,
      OWNER,
      saveSchema.parse({ url: 'https://example.com/quote-doomed' })
    );
    await sql(
      "INSERT INTO people_quotes(owner_id,item_id,person,generation,source,quote,created_at) VALUES(?,?,'Carla Ruiz',0,'enr_x','A line.',?)",
      OWNER.userId,
      doomed.body.item.id,
      new Date().toISOString()
    );
    const count = async () =>
      (await runtime.db
        .prepare('SELECT COUNT(*) AS n FROM people_quotes WHERE item_id=?')
        .bind(doomed.body.item.id)
        .first<{ n: number }>())!.n;
    expect(await count()).toBe(1);
    expect((await call(`/items/${doomed.body.item.id}`, 'DELETE')).status).toBe(204);
    expect(await count()).toBe(0);
  });

  it('shows a person, and lets the owner merge, rename, fix links and unlink shows', async () => {
    const network = (await call('/people?section=network')).body.people as Json[];
    const senra = network.find((p) => p.name === 'David Senra')!;
    const page = await call(`/people/${senra.id}`);
    expect(page.status).toBe(200);
    contract('GET', '/v1/people/{personId}', 200, page.body);
    expect(page.body.person.makes.map((m: Json) => m.creator).sort()).toEqual([
      'David Senra',
      'Founders Podcast',
    ]);
    expect(page.body.person.links.map((l: Json) => l.platform).sort()).toEqual([
      'instagram',
      'threads',
      'x',
    ]);

    const removed = await call(`/people/${senra.id}/links`, 'POST', {
      url: 'https://x.com/davidsenra',
      action: 'remove',
    });
    expect(removed.body.person.links.map((l: Json) => l.platform).sort()).toEqual([
      'instagram',
      'threads',
    ]);
    expect(
      (
        await call(`/people/${senra.id}/links`, 'POST', {
          url: 'https://example.com',
          action: 'add',
        })
      ).status
    ).toBe(422);

    const renamed = await call(`/people/${senra.id}`, 'PATCH', { name: 'David S.' });
    expect(renamed.body.person.name).toBe('David S.');
    // An item still naming him by his old name finds him.
    const byOldName = await call(`/people?name=${encodeURIComponent('David Senra')}`);
    expect(byOldName.body.people.map((p: Json) => p.name)).toEqual(['David S.']);

    const unlinked = await call(`/people/${senra.id}/creators`, 'POST', {
      creator: 'Founders Podcast',
      action: 'remove',
    });
    expect(unlinked.status).toBe(200);
    expect(unlinked.body.person.makes.map((m: Json) => m.creator)).toEqual(['David Senra']);
    expect(
      (
        await call(`/people/${senra.id}/creators`, 'POST', {
          creator: 'David Senra',
          action: 'remove',
        })
      ).status
    ).toBe(422);

    const imani = (await call('/people?section=network')).body.people.find(
      (p: Json) => p.name === 'Imani Hart'
    );
    const detail = await call(`/people/${imani.id}`);
    expect(detail.body.suggestions.map((p: Json) => p.name)).toEqual(['Hart, Imani']);
    const merged = await call(`/people/${imani.id}/merge`, 'POST', {
      personId: detail.body.suggestions[0].id,
    });
    expect(merged.body.person.makes.map((m: Json) => m.creator).sort()).toEqual([
      'Hart, Imani',
      'Imani Hart',
    ]);
    expect((await call(`/people/${imani.id}`)).body.suggestions).toEqual([]);

    const hidden = await call(`/people/${imani.id}`, 'PATCH', { hidden: true });
    expect(hidden.body.person).toBeNull();
    expect((await call(`/people/${imani.id}`)).status).toBe(404);
    expect((await call('/people/per_bogus')).status).toBe(404);
  });

  it('is private to its owner and part of export and erasure', async () => {
    const network = (await call('/people?section=network')).body.people as Json[];
    expect((await call(`/people/${network[0].id}`, 'GET', undefined, readerToken)).status).toBe(
      404
    );
    const exported = await call('/export/personEdits');
    expect(exported.status).toBe(200);
    expect(exported.body.records?.length ?? exported.body.items?.length).toBeGreaterThan(0);
  });

  it('builds people from resolved sources, shared across accounts', async () => {
    await call('/people');
    const sources = await runtime.db
      .prepare('SELECT key,name,facts_json,resolved_at FROM people_sources ORDER BY key')
      .all<{ key: string; name: string; facts_json: string; resolved_at: string | null }>();
    const pod = sources.results.find((row) => row.name === 'Two Hosts Pod')!;
    expect(pod.resolved_at).toBeNull();
    const facts = JSON.parse(pod.facts_json) as SourceFacts;
    expect(facts.items).toHaveLength(3);
    expect(facts.profiles).toEqual(['https://x.com/annalee', 'https://x.com/bomartin']);
    expect(JSON.stringify(facts)).not.toContain(OWNER.userId);

    // Without the app's Claude key nothing is resolved.
    expect(await resolvePendingSources(env)).toEqual({ resolved: 0, failed: 0 });
    const seen: string[] = [];
    const result = await resolvePendingSources(env, async (fact) => {
      seen.push(fact.name);
      if (fact.name === 'Founders Podcast') throw new Error('overloaded');
      if (fact.name === 'Two Hosts Pod')
        return {
          model: 'fixture',
          resolution: {
            kind: 'show',
            people: [
              { name: 'Anna Lee', role: 'host', evidence: 'Hosts every episode.' },
              { name: 'Zed Quinn', role: 'cohost', evidence: 'Co-hosts.' },
              { name: 'Zed', role: 'cohost', evidence: 'First name only.' },
            ],
          },
        };
      return { model: 'fixture', resolution: { kind: 'other', people: [] } };
    });
    expect(result).toEqual({ resolved: sources.results.length - 1, failed: 1 });
    expect(seen.sort()).toEqual(sources.results.map((row) => row.name).sort());
    const failed = await runtime.db
      .prepare("SELECT attempts,error FROM people_sources WHERE name='Founders Podcast'")
      .first<{ attempts: number; error: string }>();
    expect(failed).toEqual({ attempts: 1, error: 'overloaded' });

    await forgetBuilds();
    const overview = await call('/people');
    const following = overview.body.following.people.map((p: Json) => p.name);
    expect(following).toContain('Zed Quinn');
    expect(following).not.toContain('Bo Martin');
    expect(following).not.toContain('Zed');
    // A source resolved as nobody's adds no one.
    expect(overview.body.network.people.map((p: Json) => p.name)).not.toContain('Imani Hart');
    // Resolved sources are not asked about again for a month.
    expect(
      await resolvePendingSources(env, async () => {
        throw new Error('should not run');
      })
    ).toEqual({ resolved: 0, failed: 1 });
    // After three failures in a row a source waits a day, then is tried again.
    await sql(
      "UPDATE people_sources SET attempts=3,failed_at=? WHERE name='Founders Podcast'",
      new Date().toISOString()
    );
    expect(
      await resolvePendingSources(env, async () => {
        throw new Error('should not run');
      })
    ).toEqual({ resolved: 0, failed: 0 });
    await sql(
      "UPDATE people_sources SET failed_at=? WHERE name='Founders Podcast'",
      new Date(Date.now() - 2 * 86_400_000).toISOString()
    );
    expect(
      await resolvePendingSources(env, async () => ({
        model: 'fixture',
        resolution: {
          kind: 'person',
          people: [{ name: 'David Senra', role: 'owner', evidence: 'His show.' }],
        },
      }))
    ).toEqual({ resolved: 1, failed: 0 });
  });

  it("finds resolved people's socials on the web, once for everyone, within the daily cap", async () => {
    await forgetBuilds();
    await call('/people');
    const rows = await runtime.db
      .prepare('SELECT key,name,context_json,looked_up_at FROM people_profiles ORDER BY key')
      .all<{ key: string; name: string; context_json: string; looked_up_at: string | null }>();
    // Only full names from resolved sources, with the sources as public context.
    expect(rows.results.map((row) => row.name).sort()).toEqual([
      'Anna Lee',
      'David Senra',
      'Zed Quinn',
    ]);
    const anna = JSON.parse(rows.results.find((row) => row.name === 'Anna Lee')!.context_json);
    expect(anna).toEqual({
      name: 'Anna Lee',
      sources: [expect.objectContaining({ name: 'Two Hosts Pod', role: 'host' })],
    });
    expect(JSON.stringify(rows.results)).not.toContain(OWNER.userId);

    // Without the app's Claude key nobody is looked up.
    expect(await lookUpPendingProfiles(env)).toEqual({ found: 0, failed: 0 });
    // The daily cap holds lookups back.
    expect(
      await lookUpPendingProfiles({ ...env, PEOPLE_LOOKUPS_PER_DAY: '1' }, async () => ({
        model: 'fixture',
        searches: 1,
        profile: { socials: [], dropped: 0 },
      }))
    ).toEqual({ found: 1, failed: 0 });
    expect(
      await lookUpPendingProfiles({ ...env, PEOPLE_LOOKUPS_PER_DAY: '1' }, async () => {
        throw new Error('over the cap');
      })
    ).toEqual({ found: 0, failed: 0 });

    const asked: ProfileContext[] = [];
    const result = await lookUpPendingProfiles(env, async (context) => {
      asked.push(context);
      if (context.name === 'Zed Quinn') throw new Error('overloaded');
      if (context.name !== 'Anna Lee')
        return { model: 'fixture', searches: 1, profile: { socials: [], dropped: 0 } };
      return {
        model: 'fixture',
        searches: 2,
        profile: {
          socials: [
            {
              platform: 'linkedin',
              handle: 'annalee',
              url: 'https://www.linkedin.com/in/annalee',
              evidence: 'https://twohosts.example/about',
            },
          ],
          dropped: 1,
        },
      };
    });
    expect(result).toEqual({ found: 1, failed: 1 });
    // The one looked up under the cap is not asked again.
    expect(asked).toHaveLength(2);
    expect(asked.map((context) => context.name)).toContain('Zed Quinn');

    // Found socials show on the person, marked as found on the web.
    await sql(
      "UPDATE people_profiles SET profile_json=?,looked_up_at=? WHERE name='Anna Lee'",
      JSON.stringify({
        socials: [
          {
            platform: 'linkedin',
            handle: 'annalee',
            url: 'https://www.linkedin.com/in/annalee',
            evidence: 'https://twohosts.example/about',
          },
        ],
        photo: { url: 'https://twohosts.example/anna.jpg', page: 'https://twohosts.example/about' },
        dropped: 0,
      }),
      new Date().toISOString()
    );
    await forgetBuilds();
    const list = await call('/people?section=following');
    const person = list.body.people.find((p: Json) => p.name === 'Anna Lee');
    expect(person.links).toContainEqual({
      platform: 'linkedin',
      handle: 'annalee',
      url: 'https://www.linkedin.com/in/annalee',
      source: 'web',
    });
    contract('GET', '/v1/people', 200, list.body);
    // Their photo from the web, through the people image route.
    expect(person.imageUrl).toMatch(/\/v1\/img\/people\/annalee\?v=[a-f0-9]{8}$/);
    const missing = await runtime.mf.dispatchFetch(`${ORIGIN}/v1/img/people/nobodyhere`);
    expect(missing.status).toBe(404);
    await missing.text();
    // Looked-up people wait three months; a failure is retried once its claim lapses.
    expect(
      await lookUpPendingProfiles(env, async (context) => {
        expect(context.name).toBe('Zed Quinn');
        throw new Error('still overloaded');
      })
    ).toEqual({ found: 0, failed: 0 });
  });

  it('shows progress, looks again on request and redoes answers from older prompts', async () => {
    await forgetBuilds();
    const overview = await call('/people');
    contract('GET', '/v1/people', 200, overview.body);
    const { status } = overview.body;
    const sourceRows = await runtime.db
      .prepare('SELECT COUNT(*) AS n, SUM(resolved_at IS NOT NULL) AS done FROM people_sources')
      .first<{ n: number; done: number }>();
    expect(status.sources.total).toBe(sourceRows!.n);
    expect(status.sources.resolved).toBe(sourceRows!.done);
    expect(status.people.total).toBe(3);
    expect(status.people.withSocials).toBeGreaterThanOrEqual(1);
    expect(status.people.withPhoto).toBe(1);
    expect(status.today.cap).toBe(60);
    expect(status.lastActivityAt).toEqual(expect.any(String));

    // Look again: Anna Lee and Two Hosts Pod jump the queue, whatever their age.
    const anna = overview.body.following.people.find((p: Json) => p.name === 'Anna Lee');
    const refreshed = await call(`/people/${anna.id}/refresh`, 'POST');
    expect(refreshed.status).toBe(200);
    contract('POST', '/v1/people/{personId}/refresh', 200, refreshed.body);
    const requested = await runtime.db
      .prepare(
        `SELECT 'source:'||name AS what FROM people_sources WHERE requested_at IS NOT NULL
          UNION ALL SELECT 'person:'||name FROM people_profiles WHERE requested_at IS NOT NULL`
      )
      .all<{ what: string }>();
    expect(requested.results.map((row) => row.what).sort()).toEqual([
      'person:Anna Lee',
      'source:Two Hosts Pod',
    ]);
    const redone: string[] = [];
    await resolvePendingSources(
      env,
      async (fact) => {
        redone.push(fact.name);
        return {
          model: 'fixture',
          resolution: {
            kind: 'show',
            people: [
              { name: 'Anna Lee', role: 'host', evidence: 'Hosts.' },
              { name: 'Zed Quinn', role: 'cohost', evidence: 'Co-hosts.' },
            ],
          },
        };
      },
      1
    );
    expect(redone).toEqual(['Two Hosts Pod']);
    await sql('UPDATE people_profiles SET claimed_at=NULL');
    const looked: string[] = [];
    await lookUpPendingProfiles(
      env,
      async (context) => {
        looked.push(context.name);
        return { model: 'fixture', searches: 0, profile: { socials: [], dropped: 0 } };
      },
      1
    );
    expect(looked).toEqual(['Anna Lee']);
    // It found nothing this time; what was confirmed before is kept.
    const kept = await call(`/people/${anna.id}`);
    expect(kept.body.person.links).toEqual(refreshed.body.person.links);
    expect(kept.body.person.imageUrl).toBe(refreshed.body.person.imageUrl);
    expect(
      await runtime.db
        .prepare('SELECT COUNT(*) AS n FROM people_profiles WHERE requested_at IS NOT NULL')
        .first<{ n: number }>()
    ).toEqual({ n: 0 });

    // An answer from an older prompt is redone, after anything new or requested.
    await sql("UPDATE people_sources SET prompt_version=0 WHERE name='Two Hosts Pod'");
    const again: string[] = [];
    await resolvePendingSources(env, async (fact) => {
      again.push(fact.name);
      return { model: 'fixture', resolution: { kind: 'other', people: [] } };
    });
    expect(again).toContain('Two Hosts Pod');
    expect(
      await runtime.db
        .prepare("SELECT prompt_version AS v FROM people_sources WHERE name='Two Hosts Pod'")
        .first<{ v: number }>()
    ).toEqual({ v: 1 });
  });

  it("uses people's X profile pictures first, fetched in batches for everyone", async () => {
    expect(largerAvatar('https://pbs.twimg.com/profile_images/1/a_normal.jpg')).toBe(
      'https://pbs.twimg.com/profile_images/1/a_400x400.jpg'
    );
    const everyone = async () => [
      ...(await call('/people?section=following')).body.people,
      ...(await call('/people?section=network')).body.people,
    ];
    await forgetBuilds();
    const before = { body: { people: await everyone() } };
    const handles = await runtime.db
      .prepare('SELECT handle FROM people_x_avatars ORDER BY handle')
      .all<{ handle: string }>();
    expect(handles.results.map((row) => row.handle)).toContain('davidsenra');
    const senra = before.body.people.find((p: Json) => p.name === 'David Senra');
    expect(senra.imageUrl ?? '').not.toContain('/v1/img/x/');

    // A rate-limited lookup marks the handle and waits; one lookup an hour at most.
    expect(
      await refreshXAvatars(env, async () => {
        throw new AvatarLimited();
      })
    ).toEqual({ checked: 0, found: 0 });
    expect(
      await refreshXAvatars(env, async () => {
        throw new Error('should not run within the hour');
      })
    ).toEqual({ checked: 0, found: 0 });
    await sql("UPDATE people_x_avatars SET checked_at=NULL,attempts=0 WHERE handle!='davidsenra'");
    await sql(
      "UPDATE people_x_avatars SET checked_at=?,attempts=0 WHERE handle='davidsenra'",
      new Date(Date.now() - 15 * 86_400_000).toISOString()
    );
    // Never-checked handles go first; give them all an hour apart.
    const asked: string[] = [];
    const lookup = async (handle: string) => {
      asked.push(handle);
      return handle === 'davidsenra'
        ? 'https://pbs.twimg.com/profile_images/1/senra_normal.jpg'
        : null;
    };
    for (let round = 0; round < handles.results.length; round++) {
      const result = await refreshXAvatars(env, lookup);
      expect(result.checked).toBe(1);
      await sql(
        'UPDATE people_x_avatars SET checked_at=? WHERE checked_at>?',
        new Date(Date.now() - 2 * 3_600_000).toISOString(),
        new Date(Date.now() - 60_000).toISOString()
      );
    }
    expect(asked.at(-1)).toBe('davidsenra');
    expect(
      await runtime.db
        .prepare("SELECT url FROM people_x_avatars WHERE handle='davidsenra'")
        .first<{ url: string }>()
    ).toEqual({ url: 'https://pbs.twimg.com/profile_images/1/senra_400x400.jpg' });

    // Their X avatar now wins over the channel picture.
    const after = await call('/people?section=following');
    const person = (await everyone()).find((p: Json) => p.name === 'David Senra');
    expect(person.imageUrl).toMatch(/\/v1\/img\/x\/davidsenra\?v=[a-f0-9]{8}$/);
    contract('GET', '/v1/people', 200, after.body);
    const missing = await runtime.mf.dispatchFetch(`${ORIGIN}/v1/img/x/nobody_here`);
    expect(missing.status).toBe(404);
    await missing.text();
    // Everyone checked: nothing is due for two weeks.
    expect(
      await refreshXAvatars(env, async () => {
        throw new Error('should not run');
      })
    ).toEqual({ checked: 0, found: 0 });
  });

  it("fetches someone's X picture right away on first open and on Look again", async () => {
    await sql('UPDATE people_x_avatars SET checked_at=NULL,attempts=0,url=NULL');
    const everyone = [
      ...(await call('/people?section=following')).body.people,
      ...(await call('/people?section=network')).body.people,
    ];
    const someone = everyone.find((p: Json) => p.links.some((link: Json) => link.platform === 'x'));
    const handle = someone.links.find((link: Json) => link.platform === 'x').handle.toLowerCase();
    unavatarHas.add(handle);
    unavatarAsked.length = 0;
    const page = await call(`/people/${someone.id}`);
    expect(unavatarAsked).toEqual([handle]);
    expect(page.body.person.imageUrl).toMatch(new RegExp(`/v1/img/x/${handle}\\?v=[a-f0-9]{8}$`));
    // Opening again does not spend another lookup.
    await call(`/people/${someone.id}`);
    expect(unavatarAsked).toEqual([handle]);
    // Look again checks it once more, right away.
    await call(`/people/${someone.id}/refresh`, 'POST');
    expect(unavatarAsked).toEqual([handle, handle]);
    const overview = await call('/people');
    contract('GET', '/v1/people', 200, overview.body);
    expect(overview.body.status.pictures).toEqual(
      expect.objectContaining({ found: expect.any(Number), checked: expect.any(Number) })
    );
    expect(overview.body.status.pictures.found).toBeGreaterThanOrEqual(1);
    // Past the daily allowance nothing is looked up on demand.
    const recent = new Date().toISOString();
    for (let n = 0; n < 22; n++)
      await sql(
        'INSERT OR IGNORE INTO people_x_avatars(handle,checked_at,seen_at,created_at) VALUES(?,?,?,?)',
        `filler${n}`,
        recent,
        recent,
        recent
      );
    await call(`/people/${someone.id}/refresh`, 'POST');
    expect(unavatarAsked).toHaveLength(2);
  });

  it('uses the X API for everyone at once when the app has X credentials', async () => {
    await sql('UPDATE people_x_avatars SET checked_at=NULL,attempts=0,url=NULL,error=NULL');
    await sql("DELETE FROM provider_budgets WHERE scope='provider:x:people-avatars'");
    const all = (
      await runtime.db.prepare('SELECT handle FROM people_x_avatars').all<{ handle: string }>()
    ).results.map((row) => row.handle);
    const calls: string[][] = [];
    const users: XUserLookup = async (handles) => {
      calls.push(handles);
      return handles.map((handle) => ({
        id: handle,
        name: handle,
        username: handle.toUpperCase(),
        profile_image_url: `https://pbs.twimg.com/profile_images/9/${handle}_normal.jpg`,
      }));
    };
    const unavatar = async () => {
      throw new Error('unavatar is not used with X credentials');
    };
    // One call for every due handle, no hourly pace and no daily cap.
    expect(await refreshXAvatars(env, unavatar, users)).toEqual({
      checked: all.length,
      found: all.length,
    });
    expect(calls).toHaveLength(1);
    expect([...calls[0]].sort()).toEqual([...all].sort());
    expect(await refreshXAvatars(env, unavatar, users)).toEqual({ checked: 0, found: 0 });
    // Look again re-checks one handle straight away.
    expect(await xAvatarNow(env, all[0], { force: true, lookup: unavatar, users })).toBe(true);
    expect(calls.at(-1)).toEqual([all[0]]);
    // A rate limit marks the handles and backs the scope off.
    expect(
      await xAvatarNow(env, all[0], {
        force: true,
        lookup: unavatar,
        users: async () => {
          throw new ProviderError('rate_limited', true, 120);
        },
      })
    ).toBe(false);
    expect(
      await runtime.db
        .prepare('SELECT attempts,error FROM people_x_avatars WHERE handle=?')
        .bind(all[0])
        .first()
    ).toEqual({ attempts: 1, error: 'rate_limited' });
  });

  it('shows the last build at once when the library changed, and works out the new one after', async () => {
    const owner = 'people-stale';
    const bearer = await runtime.token(owner);
    const own = async (n: number, creator: string) => {
      const saved = await save(
        env,
        { userId: owner, contributor: 'fixture' },
        saveSchema.parse({ url: `https://example.com/stale-${n}` })
      );
      const at = new Date().toISOString();
      await sql(
        "INSERT INTO contributions(id,content_id,owner_id,field,value_json,artifact_key,provenance_json,contributor,category,priority,created_at,updated_at) VALUES(?,?,NULL,'creator',?,NULL,'{}','fixture','source',0,?,?)",
        `enr_stale${n}`,
        saved.body.item.contentId,
        JSON.stringify(creator),
        at,
        at
      );
    };
    const network = async () =>
      ((await call('/people?section=network', 'GET', undefined, bearer)).body.people as Json[]).map(
        (p) => p.name
      );
    await own(1, 'Nora First');
    expect(await network()).toEqual(['Nora First']);
    await own(2, 'Omar Second');
    expect(await network()).toEqual(['Nora First']);
    await expect.poll(network, { timeout: 5000 }).toContain('Omar Second');

    // Someone asked for by a creator the last build has never seen is worth the wait.
    await own(3, 'Pia Third');
    const asked = await call(
      `/people?creator=${encodeURIComponent('Pia Third')}`,
      'GET',
      undefined,
      bearer
    );
    expect(asked.body.people.map((p: Json) => p.name)).toEqual(['Pia Third']);

    // So is a follow: People shows it at once.
    const at = new Date().toISOString();
    await sql(
      "INSERT INTO sources(id,owner_id,identity_key,platform,url,name,created_at) VALUES('src_stale',?,'url:stale','web','https://stale.example','Nora First',?)",
      owner,
      at
    );
    await own(4, 'Quinn Fourth');
    await sql(
      "INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at) VALUES('sub_stale',?,'src_stale','route_ppl',0,'{}','active',?,?,?)",
      owner,
      at,
      at,
      at
    );
    expect(await network()).toContain('Quinn Fourth');

    // The cron makes it again once the library changed, so the next look has it, and then rests.
    await own(5, 'Rosa Fifth');
    await refreshPeople(env);
    expect(await refreshPeople(env)).toBe(0);

    // A lookup for anyone moves the shared stamp: that alone waits until the build is an hour old.
    await sql(
      "INSERT INTO people_profiles(key,name,context_json,seen_at,created_at,looked_up_at) VALUES('someone else','Someone Else','{}',?,?,?)",
      at,
      at,
      '2099-01-01T00:00:00.000Z'
    );
    expect(await refreshPeople(env)).toBe(0);
    await sql(
      'UPDATE people_builds SET built_at=? WHERE owner_id=?',
      new Date(Date.now() - 61 * 60_000).toISOString(),
      owner
    );
    expect(await refreshPeople(env)).toBe(1);
    const kept = () =>
      runtime.db
        .prepare('SELECT list_key,data_json FROM people_lists WHERE owner_id=?')
        .bind(owner)
        .first<{ list_key: string; data_json: string }>();
    const list = await kept();
    expect(list!.data_json).toContain('Rosa Fifth');
    expect(await network()).toContain('Rosa Fifth');
    expect((await kept())!.list_key).toBe(list!.list_key);

    // The owner's edits show at once, over the kept list.
    const [rosa] = (
      await call(`/people?creator=${encodeURIComponent('Rosa Fifth')}`, 'GET', undefined, bearer)
    ).body.people as Json[];
    await call(`/people/${rosa.id}`, 'PATCH', { hidden: true }, bearer);
    expect(await network()).not.toContain('Rosa Fifth');
  });
});
