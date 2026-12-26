import { Hono, type Context } from 'hono';
import { z } from 'zod4';
import { bylineOf } from './byline';
import { clientImages } from './image-proxy';
import { getItem } from './items';
import { libraryDigest, peopleCreators, peopleEntities } from './library';
import {
  ApiError,
  all,
  atomicOwnerWrite,
  digest as hash,
  id,
  now,
  operationGeneration,
  parseBody,
  stmt,
} from './lib';
import {
  creatorFacts,
  derivePeopleAndHidden,
  emptyEdits,
  fullName,
  joinKey,
  handleMatches,
  mentionsOf,
  normName,
  sameNameSuggestions,
  socialProfile,
  withJointAuthors,
  type CreatorFacts,
  type Mention,
  type Person,
  type PersonEdits,
  type SocialPlatform,
} from './people-derive';
import {
  DEFAULT_LOOKUPS_PER_DAY,
  noteProfiles,
  profileKey,
  profileStamp,
  worksOf,
} from './people-profiles';
import { xAvatarNow, xAvatars } from './people-avatars';
import { noteSources, resolutionStamp, sourceFacts, sourceKey } from './people-sources';
import {
  lately,
  latelyCards,
  latelyEntries,
  type LatelyEntry,
  type PoolItem,
} from './people-lately';
import { makeQuote, QUOTES_PER_REQUEST, quoteKey, quotesFor } from './people-quotes';
import {
  followBodySchema,
  followPerson,
  notThem,
  notThemSchema,
  personFollows,
  PersonFollows,
  unfollowPerson,
} from './people-follow';
import {
  makeRounds,
  roundsBursts,
  roundsPicks,
  roundsViews,
  withoutRounds,
  type RoundsView,
} from './people-rounds';
import { peopleSuggestions, personConnections } from './people-edges';
import { personPosts, postedLately } from './people-posts';
import { diagnostic } from './diagnostics';
import type { AppEnv, Env } from './types';

/**
 * The People tab (docs/people.md): your inner circle (people you exchanged zines with), the people
 * behind your subscriptions (Following) and everyone else behind your saves (Network). People are
 * worked out from the library by `people-derive.ts`, cached per owner until the library changes,
 * and corrected by the owner (merge, "not them", rename, hide, link or unlink a show or a social).
 */

/** `mentions`: missing from builds cached before people named on saves. */
type Build = { creators: CreatorFacts[]; mentions?: Mention[] };
/** Bumped when what a build holds changes, so cached builds are made again. */
const BUILD_VERSION = 4;

/** Runs work after the response (`waitUntil`). */
type Later = (work: Promise<unknown>) => void;
const later =
  (c: Context<AppEnv>): Later =>
  (work) => {
    try {
      c.executionCtx.waitUntil(work);
    } catch {
      // No execution context (a direct call): let it finish on its own.
    }
  };
/**
 * Whether an older build may be shown while a new one is made: the same version, and the same
 * number of follows, so a follow or unfollow shows in People at once.
 */
const showable = (cached: string, wanted: string) => {
  const parts = (digest: string) => {
    const [version, , , follows] = digest.split('|');
    return `${version}|${follows}`;
  };
  return parts(cached) === parts(wanted);
};
/** Rebuilds this isolate has under way, by owner and digest, so opening People starts one, not three. */
const rebuilding = new Map<string, number>();
const REBUILD_GIVE_UP_MS = 60_000;

/** Changes whenever any source or person is newly looked up, for everyone. */
const lookupStamps = async (env: Env) =>
  (await Promise.all([resolutionStamp(env), profileStamp(env)])).join('|');
/** What the owner's build should be made from now: rebuilt when any part changes. */
const wantedDigest = async (env: Env, owner: string, stamps: Promise<string>) => {
  const [library, looked] = await Promise.all([libraryDigest(env, owner), stamps]);
  return `v${BUILD_VERSION}|${library}|${looked}`;
};

/**
 * The owner's build. When it is out of date the last one is returned at once (`stale`) and a new
 * one is made after the response; without `after`, or a build worth showing, the new one is
 * waited for. `digest` is the returned build's own.
 */
async function build(
  env: Env,
  owner: string,
  after?: Later
): Promise<{ data: Build; digest: string; stale: boolean }> {
  const [digest, cached] = await Promise.all([
    wantedDigest(env, owner, lookupStamps(env)),
    stmt(
      env.DB,
      'SELECT library_digest,data_json FROM people_builds WHERE owner_id=?',
      owner
    ).first<{ library_digest: string; data_json: string }>(),
  ]);
  if (
    !cached ||
    (cached.library_digest !== digest && !(after && showable(cached.library_digest, digest)))
  )
    return { data: await rebuild(env, owner, digest), digest, stale: false };
  const stale = cached.library_digest !== digest;
  const key = `${owner}|${digest}`;
  if (stale && after && (rebuilding.get(key) ?? 0) < Date.now() - REBUILD_GIVE_UP_MS) {
    rebuilding.set(key, Date.now());
    after(
      refresh(env, owner, digest)
        .catch((error) =>
          console.warn(JSON.stringify({ event: 'people_rebuild_failed', ...diagnostic(error) }))
        )
        .finally(() => rebuilding.delete(key))
    );
  }
  return { data: JSON.parse(cached.data_json) as Build, digest: cached.library_digest, stale };
}

/** Makes the owner's build and their finished list, ready for the next look. */
async function refresh(env: Env, owner: string, digest: string) {
  const [generation, data, corrections] = await Promise.all([
    operationGeneration(env, owner),
    rebuild(env, owner, digest),
    editRows(env, owner),
  ]);
  await keepList(env, owner, generation, await listKey(env, digest, corrections), {
    ...derivePeopleAndHidden(data.creators, editsOf(corrections), data.mentions ?? []),
  });
}

/** Accounts whose People is checked per cron run, and how many are made again. */
const REFRESH_CHECKS = 50;
const REFRESHES_PER_RUN = 5;
/**
 * Lookups are shared by everyone and arrive nearly every run, so on their own they make an
 * account's People again at most this often. Opening People still picks them up right after.
 */
const REFRESH_FOR_LOOKUPS_MS = 60 * 60 * 1000;
/** The part of a digest that is the account's own library, without the shared lookups. */
const libraryPart = (digest: string) => digest.split('|').slice(0, 4).join('|');
/**
 * Every cron run: makes People again for accounts whose library changed since (or, hourly, when
 * people were looked up), so the next look finds it ready. Only accounts that have opened People.
 */
export async function refreshPeople(env: Env) {
  const [stamps, builds] = await Promise.all([
    lookupStamps(env),
    all<{ owner_id: string; library_digest: string; built_at: string }>(
      env.DB,
      // Random order: past the limit, every account still gets its turn.
      'SELECT owner_id,library_digest,built_at FROM people_builds ORDER BY RANDOM() LIMIT ?',
      REFRESH_CHECKS
    ),
  ]);
  const recent = new Date(Date.now() - REFRESH_FOR_LOOKUPS_MS).toISOString();
  let refreshed = 0;
  for (const { owner_id: owner, library_digest: made, built_at: builtAt } of builds) {
    if (refreshed >= REFRESHES_PER_RUN) break;
    const digest = await wantedDigest(env, owner, Promise.resolve(stamps));
    if (digest === made) continue;
    if (libraryPart(digest) === libraryPart(made) && builtAt > recent) continue;
    refreshed++;
    // One account's failure leaves the others.
    await refresh(env, owner, digest).catch((error) =>
      console.warn(JSON.stringify({ event: 'people_rebuild_failed', ...diagnostic(error) }))
    );
  }
  return refreshed;
}

async function rebuild(env: Env, owner: string, digest: string): Promise<Build> {
  const generation = await operationGeneration(env, owner);
  const [inputs, named] = await Promise.all([
    peopleCreators(env, owner),
    peopleEntities(env, owner),
  ]);
  const resolved = await noteSources(env, inputs.map(sourceFacts));
  const resolutionOf = (input: (typeof inputs)[number]) =>
    withJointAuthors(input, resolved.get(sourceKey(input.platform, input.name)) ?? null);
  // The real people resolved sources name, so their socials get looked up (once, for everyone).
  const socials = await noteProfiles(
    env,
    inputs.flatMap((input) =>
      (resolutionOf(input)?.people ?? [])
        .filter((person) => fullName(person.name))
        .map((person) => ({
          name: person.name,
          source: {
            name: input.name,
            platform: input.platform,
            url: input.url,
            role: person.role,
            works: worksOf(input),
          },
          following: input.following,
        }))
    )
  );
  const creators = inputs.map((input) => {
    const resolution = resolutionOf(input);
    return {
      ...creatorFacts(input),
      resolution: resolution && {
        ...resolution,
        people: resolution.people.map((person) => {
          const found = socials.get(profileKey(person.name));
          return { ...person, socials: found?.socials ?? [], photo: found?.photo ?? null };
        }),
      },
    };
  });
  const data: Build = { creators, mentions: mentionsOf(named) };
  const write = stmt(
    env.DB,
    `INSERT INTO people_builds(owner_id,library_digest,built_at,data_json) VALUES(?,?,?,?)
      ON CONFLICT(owner_id) DO UPDATE SET library_digest=excluded.library_digest,built_at=excluded.built_at,data_json=excluded.data_json`,
    owner,
    digest,
    now(),
    JSON.stringify(data)
  );
  // Never kept for an account erased meanwhile.
  await atomicOwnerWrite(env, owner, [write], generation);
  return data;
}

type EditRow = {
  kind: 'merge' | 'split' | 'person' | 'creator' | 'link';
  part_key: string;
  other_key: string | null;
  action: 'add' | 'remove' | null;
  value_json: string | null;
};
const editRows = (env: Env, owner: string) =>
  all<EditRow>(
    env.DB,
    'SELECT kind,part_key,other_key,action,value_json FROM person_edits WHERE owner_id=? ORDER BY created_at,id',
    owner
  );
function editsOf(rows: EditRow[]): PersonEdits {
  const result = emptyEdits();
  for (const row of rows) {
    const value = row.value_json ? (JSON.parse(row.value_json) as Record<string, unknown>) : {};
    if (row.kind === 'merge' && row.other_key) result.merges.push([row.part_key, row.other_key]);
    if (row.kind === 'split' && row.other_key) result.splits.push([row.part_key, row.other_key]);
    if (row.kind === 'person') {
      const before = result.people.get(row.part_key) ?? { name: null, hidden: false };
      result.people.set(row.part_key, {
        name: 'name' in value ? ((value.name as string | null) ?? null) : before.name,
        hidden: 'hidden' in value ? Boolean(value.hidden) : before.hidden,
      });
    }
    if (row.kind === 'creator' && row.action)
      result.creators.push({
        key: row.part_key,
        creator: String(value.creator),
        action: row.action,
      });
    if (row.kind === 'link' && row.action)
      result.links.push({
        key: row.part_key,
        platform: value.platform as SocialPlatform,
        handle: String(value.handle),
        action: row.action,
      });
  }
  return result;
}

/**
 * The X handle a person's picture comes from: one the owner added, else one that matches their
 * name (a show's own account, such as a podcast's, would put its logo on them), else the first.
 */
const xHandleOf = (person: Person) => {
  const x = person.links.filter((link) => link.platform === 'x');
  return (
    x.find((link) => link.source === 'owner') ??
    x.find((link) => handleMatches(link.handle, person.name)) ??
    x[0]
  )?.handle.toLowerCase();
};

type List = ReturnType<typeof derivePeopleAndHidden>;
/** Names what a kept list was made from; a new release works lists out again. */
const listKey = (env: Env, digest: string, corrections: EditRow[]) =>
  hash(JSON.stringify([env.RELEASE_SHA ?? '', digest, corrections]));
async function keepList(env: Env, owner: string, generation: number, key: string, list: List) {
  await atomicOwnerWrite(
    env,
    owner,
    [
      stmt(
        env.DB,
        `INSERT INTO people_lists(owner_id,list_key,data_json) VALUES(?,?,?)
          ON CONFLICT(owner_id) DO UPDATE SET list_key=excluded.list_key,data_json=excluded.data_json`,
        owner,
        key,
        JSON.stringify(list)
      ),
    ],
    generation
  );
}

async function people(env: Env, owner: string, after?: Later) {
  const [generation, { data, digest, stale }, rows, kept] = await Promise.all([
    operationGeneration(env, owner),
    build(env, owner, after),
    editRows(env, owner),
    stmt(env.DB, 'SELECT list_key,data_json FROM people_lists WHERE owner_id=?', owner).first<{
      list_key: string;
      data_json: string;
    }>(),
  ]);
  const corrections = editsOf(rows);
  const key = await listKey(env, digest, rows);
  let worked: List;
  if (kept?.list_key === key) worked = JSON.parse(kept.data_json) as List;
  else {
    worked = derivePeopleAndHidden(data.creators, corrections, data.mentions ?? []);
    // Written out before pictures are added below. A stale build's list is about to be replaced.
    if (after && !stale)
      after(
        keepList(env, owner, generation, key, structuredClone(worked)).catch((error) =>
          console.warn(JSON.stringify({ event: 'people_list_failed', ...diagnostic(error) }))
        )
      );
  }
  const { people: list, hidden } = worked;
  // Pictures: their X avatar first, then their own channel or account picture, then the web.
  const avatars = await xAvatars(
    env,
    list.flatMap((person) => xHandleOf(person) ?? [])
  );
  for (const person of list) {
    const handle = xHandleOf(person);
    const avatar = handle ? avatars.get(handle) : undefined;
    if (avatar) person.image = avatar;
  }
  return { creators: data.creators, edits: corrections, people: list, hidden, stale };
}

const toBase64Url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
/** A person's id: their naming part's key, so ids stay put as the library changes. */
export const personId = (key: string) => `per_${toBase64Url(new TextEncoder().encode(key))}`;
function keyOf(value: string) {
  if (!/^per_[A-Za-z0-9_-]{2,600}$/.test(value)) return null;
  try {
    const base64 = value.slice(4).replace(/-/g, '+').replace(/_/g, '/');
    const binary = atob(base64 + '='.repeat((4 - (base64.length % 4)) % 4));
    return new TextDecoder('utf-8', { fatal: true }).decode(
      Uint8Array.from(binary, (char) => char.charCodeAt(0))
    );
  } catch {
    return null;
  }
}
function find(list: Person[], personIdValue: string) {
  const key = keyOf(personIdValue);
  const person = key ? list.find((candidate) => candidate.parts.includes(key)) : undefined;
  if (!person) throw new ApiError(404, 'not_found', 'Person not found');
  return person;
}

type Image = (stored: string | null) => Promise<string | null>;
/** A stored `itemId\nimage` reference, through that item's image proxy. */
function imageFor(c: Context<AppEnv>): Image {
  return async (stored) => {
    if (!stored) return null;
    // An X avatar: `xavatar:<handle>:<hash>`, served by the X avatar image route.
    const avatar = /^xavatar:([a-z0-9_]{1,15}):([a-f0-9]{8})$/.exec(stored);
    if (avatar) {
      const url = new URL(c.req.url);
      return `${url.origin}/v1/img/x/${avatar[1]}?v=${avatar[2]}`;
    }
    // A photo found on the web: `person:<key>:<hash>`, served by the people image route.
    const photo = /^person:([a-z0-9]+):([a-f0-9]{8})$/.exec(stored);
    if (photo) {
      const url = new URL(c.req.url);
      return `${url.origin}/v1/img/people/${photo[1]}?v=${photo[2]}`;
    }
    const at = stored.indexOf('\n');
    if (at < 0) return stored;
    const { content } = await clientImages(c, {
      id: stored.slice(0, at),
      content: { creatorImageUrl: stored.slice(at + 1) },
    });
    return content.creatorImageUrl ?? null;
  };
}

async function summary(
  person: Person,
  creators: Map<string, CreatorFacts>,
  image: Image,
  follows: PersonFollows = new PersonFollows()
) {
  return {
    id: personId(person.key),
    name: person.name,
    imageUrl: await image(person.image),
    makes: person.makes.map((make) => {
      const creator = creators.get(make.creator);
      return {
        creator: make.creator,
        role: make.role,
        platform: creator?.platform ?? null,
        kind: creator?.kind ?? null,
        following: creator?.following ?? false,
      };
    }),
    links: person.links.map(({ platform, handle, url, source }) => ({
      platform,
      handle,
      url,
      source,
    })),
    following: person.following,
    total: person.total,
    newCount: person.makes.reduce((n, make) => n + (creators.get(make.creator)?.inbox ?? 0), 0),
    latestAt: person.latestAt,
    /** How many saves name them; someone with no shows is known only from these. */
    mentioned: person.mentioned,
    /** Followed everywhere: their guest spots and talks on any show come to the Inbox. */
    followedEverywhere: follows.has(person),
  };
}
async function detail(
  person: Person,
  all: Person[],
  creators: Map<string, CreatorFacts>,
  corrections: PersonEdits,
  image: Image,
  follows: PersonFollows = new PersonFollows()
) {
  const base = await summary(person, creators, image, follows);
  return {
    person: {
      ...base,
      followOptions: follows.options(person),
      // The saves that name them, newest first.
      mentionedIn: person.mentionedIn.slice(0, 12),
      makes: await Promise.all(
        person.makes.map(async (make) => {
          const creator = creators.get(make.creator);
          return {
            creator: make.creator,
            role: make.role,
            platform: creator?.platform ?? null,
            kind: creator?.kind ?? null,
            url: creator?.url ?? null,
            imageUrl: await image(creator?.image ?? null),
            following: creator?.following ?? false,
            total: creator?.total ?? 0,
            newCount: creator?.inbox ?? 0,
            // Who else makes it with them (a show with several hosts).
            with: all
              .filter(
                (other) =>
                  other.key !== person.key && other.makes.some((m) => m.creator === make.creator)
              )
              .map((other) => ({ id: personId(other.key), name: other.name })),
          };
        })
      ),
    },
    suggestions: await Promise.all(
      sameNameSuggestions(person, all, corrections.splits)
        .slice(0, 5)
        .map((other) => summary(other, creators, image, follows))
    ),
  };
}

/** The profile keys of the real people resolved sources name. */
function profileKeys(creators: CreatorFacts[]) {
  return [
    ...new Set(
      creators.flatMap((creator) =>
        (creator.resolution?.people ?? [])
          .filter((person) => fullName(person.name))
          .map((person) => profileKey(person.name))
      )
    ),
  ];
}

/** How far Claude has got with this owner's shows and the people in them. */
async function progress(env: Env, creators: CreatorFacts[], list: Person[]) {
  const sourceKeys = creators.map((creator) => sourceKey(creator.platform, creator.name));
  const day = new Date(Date.now() - 86_400_000).toISOString();
  const handles = [...new Set(list.flatMap((person) => xHandleOf(person) ?? []))];
  const [sources, people, today, pictures] = await Promise.all([
    stmt(
      env.DB,
      `SELECT COUNT(*) AS total,COALESCE(SUM(s.resolved_at IS NOT NULL),0) AS resolved,
        COALESCE(SUM(s.resolved_at IS NULL AND s.attempts>0),0) AS failing,MAX(s.resolved_at) AS lastAt
        FROM json_each(?) j JOIN people_sources s ON s.key=j.value`,
      JSON.stringify(sourceKeys)
    ).first<{ total: number; resolved: number; failing: number; lastAt: string | null }>(),
    stmt(
      env.DB,
      `SELECT COUNT(*) AS total,COALESCE(SUM(p.looked_up_at IS NOT NULL),0) AS lookedUp,
        COALESCE(SUM(COALESCE(json_array_length(p.profile_json,'$.socials'),0)>0),0) AS withSocials,
        COALESCE(SUM(json_extract(p.profile_json,'$.photo.url') IS NOT NULL),0) AS withPhoto,
        COALESCE(SUM(p.looked_up_at IS NULL AND p.attempts>0),0) AS failing,MAX(p.looked_up_at) AS lastAt
        FROM json_each(?) j JOIN people_profiles p ON p.key=j.value`,
      JSON.stringify(profileKeys(creators))
    ).first<{
      total: number;
      lookedUp: number;
      withSocials: number;
      withPhoto: number;
      failing: number;
      lastAt: string | null;
    }>(),
    stmt(env.DB, 'SELECT COUNT(*) AS n FROM people_profiles WHERE claimed_at>?', day).first<{
      n: number;
    }>(),
    stmt(
      env.DB,
      `SELECT COUNT(*) AS total,COALESCE(SUM(a.url IS NOT NULL),0) AS found,
        COALESCE(SUM(a.checked_at IS NOT NULL),0) AS checked,
        COALESCE(SUM(a.attempts>0),0) AS failing,
        (SELECT error FROM people_x_avatars WHERE error IS NOT NULL ORDER BY checked_at DESC LIMIT 1) AS lastError
        FROM json_each(?) j JOIN people_x_avatars a ON a.handle=j.value`,
      JSON.stringify(handles)
    ).first<{
      total: number;
      found: number;
      checked: number;
      failing: number;
      lastError: string | null;
    }>(),
  ]);
  const last = [sources?.lastAt, people?.lastAt].filter(Boolean).sort().at(-1) ?? null;
  return {
    sources: {
      total: sources?.total ?? 0,
      resolved: sources?.resolved ?? 0,
      failing: sources?.failing ?? 0,
    },
    people: {
      total: people?.total ?? 0,
      lookedUp: people?.lookedUp ?? 0,
      withSocials: people?.withSocials ?? 0,
      withPhoto: people?.withPhoto ?? 0,
      failing: people?.failing ?? 0,
    },
    today: {
      lookups: today?.n ?? 0,
      cap: Number(env.PEOPLE_LOOKUPS_PER_DAY) || DEFAULT_LOOKUPS_PER_DAY,
    },
    lastActivityAt: last,
    // X pictures (from unavatar.io) for the people you see with an X link.
    pictures: {
      total: pictures?.total ?? 0,
      checked: pictures?.checked ?? 0,
      found: pictures?.found ?? 0,
      failing: pictures?.failing ?? 0,
      lastError: pictures?.lastError ?? null,
    },
  };
}

const byLatest = (a: Person, b: Person) =>
  (b.latestAt ?? '').localeCompare(a.latestAt ?? '') || a.name.localeCompare(b.name);
const byTotal = (a: Person, b: Person) => b.total - a.total || byLatest(a, b);

/** Your inner circle and what passed between you: zines they sent you and yours they opened. */
async function circle(env: Env, owner: string) {
  const [members, received, opened] = await Promise.all([
    all<{ memberId: string; name: string | null; joinedAt: string }>(
      env.DB,
      'SELECT member_id AS memberId,name,joined_at AS joinedAt FROM circle_members WHERE owner_id=? ORDER BY joined_at DESC LIMIT 500',
      owner
    ),
    all<{ memberId: string; code: string; title: string; at: string }>(
      env.DB,
      `SELECT i.owner_id AS memberId,i.code,z.title,i.claimed_at AS at FROM zine_invites i JOIN zines z ON z.id=i.zine_id
        WHERE i.claimed_by=? AND z.published_json IS NOT NULL ORDER BY i.claimed_at DESC LIMIT 200`,
      owner
    ),
    all<{ memberId: string; title: string; at: string }>(
      env.DB,
      `SELECT i.claimed_by AS memberId,z.title,i.claimed_at AS at FROM zine_invites i JOIN zines z ON z.id=i.zine_id
        WHERE i.owner_id=? AND i.claimed_by IS NOT NULL AND i.claimed_by!='erased' ORDER BY i.claimed_at DESC LIMIT 200`,
      owner
    ),
  ]);
  const names = new Map(members.map((member) => [member.memberId, member.name]));
  const activity = [
    ...received.map((row) => ({ kind: 'received' as const, ...row })),
    ...opened.map((row) => ({ kind: 'opened' as const, code: null, ...row })),
  ]
    .filter((row) => names.has(row.memberId))
    .sort((a, b) => b.at.localeCompare(a.at))
    .map((row) => ({
      kind: row.kind,
      memberId: row.memberId,
      name: names.get(row.memberId) ?? null,
      zineTitle: row.title,
      code: row.code,
      at: row.at,
    }));
  return {
    members: members
      .map((member) => {
        const mine = activity.filter((row) => row.memberId === member.memberId);
        return {
          memberId: member.memberId,
          name: member.name,
          joinedAt: member.joinedAt,
          received: mine.filter((row) => row.kind === 'received').length,
          opened: mine.filter((row) => row.kind === 'opened').length,
          lastAt: mine[0]?.at ?? member.joinedAt,
        };
      })
      .sort((a, b) => b.lastAt.localeCompare(a.lastAt)),
    activity: activity.slice(0, 20),
  };
}

const listQuery = z.object({
  section: z.enum(['following', 'network']).optional(),
  creator: z.string().min(1).max(300).optional(),
  item: z
    .string()
    .regex(/^itm_[a-f0-9]{32,40}$/)
    .optional(),
  limit: z.coerce.number().int().min(1).max(200).default(50),
  cursor: z
    .string()
    .regex(/^\d{1,6}$/)
    .optional(),
});

export const peopleRoutes = new Hono<AppEnv>();

/** Who an item is shown as being by (`byline.ts`), or null: its own creator line stands. */
async function byline(env: Env, owner: string, itemId: string, list: Person[], image: Image) {
  // The page asks beside reading the item, which reports a missing one.
  const item = await getItem(env, owner, itemId, ['structuredData']).catch((error) => {
    if (error instanceof ApiError && error.status === 404) return null;
    throw error;
  });
  const found = item && bylineOf(item.content, list);
  if (!found) return null;
  if (found.kind === 'person')
    return {
      kind: found.kind,
      name: found.person.name,
      imageUrl: await image(found.person.image),
      personId: personId(found.person.key),
    };
  return {
    kind: found.kind,
    name: found.name,
    imageUrl: await image(found.image && `${item.id}\n${found.image}`),
    personId: null,
  };
}

peopleRoutes.get('/people', async (c) => {
  const owner = c.get('principal').userId;
  const query = listQuery.parse(c.req.query());
  const image = imageFor(c);
  const [found, follows] = await Promise.all([
    people(c.env, owner, later(c)),
    personFollows(c.env, owner),
  ]);
  // Asked about a creator the last build has never seen (something just saved): worth the wait.
  const unseen =
    found.stale &&
    !!query.creator &&
    !found.creators.some((creator) => creator.name === query.creator);
  const { creators, people: list } = unseen ? await people(c.env, owner) : found;
  const byName = new Map(creators.map((creator) => [creator.name, creator]));
  const pick = async (chosen: Person[]) =>
    Promise.all(chosen.map((person) => summary(person, byName, image, follows)));
  // `name` (repeatable): the people an item names, so a bookmark page can open their pages.
  const asked =
    c.req
      .queries('name')
      ?.slice(0, 40)
      .map((name) => name.slice(0, 300)) ?? [];
  const names = new Set(asked.map(normName).filter(Boolean));
  // Also as people join: middle initials and quoted nicknames aside.
  const joined = new Set(asked.map(joinKey).filter(Boolean));
  // And a name that is someone's handle run together ("Chris Willx" for @chriswillx).
  const handleOf = (person: Person) =>
    person.links.some((link) => names.has(link.handle.toLowerCase().replace(/[^a-z0-9]/g, '')));
  if (query.creator || names.size || query.item)
    return c.json({
      ...(query.item ? { byline: await byline(c.env, owner, query.item, list, image) } : {}),
      people: await pick(
        list
          .filter(
            (person) =>
              (query.creator && person.makes.some((make) => make.creator === query.creator)) ||
              names.has(normName(person.name)) ||
              joined.has(joinKey(person.name)) ||
              handleOf(person) ||
              // Also by the names they were joined from, so a renamed or merged person still matches.
              person.parts.some((part) => names.has(part.slice(2)))
          )
          .sort(byTotal)
      ),
      nextCursor: null,
    });
  const following = list.filter((person) => person.following).sort(byLatest);
  const network = list.filter((person) => !person.following).sort(byTotal);
  if (query.section) {
    const chosen = query.section === 'following' ? following : network;
    const start = Number(query.cursor ?? 0);
    const end = start + query.limit;
    return c.json({
      people: await pick(chosen.slice(start, end)),
      nextCursor: end < chosen.length ? String(end) : null,
    });
  }
  const [inner, followingShown, networkShown, status] = await Promise.all([
    circle(c.env, owner),
    pick(following.slice(0, 8)),
    pick(network.slice(0, 12)),
    progress(c.env, creators, list),
  ]);
  return c.json({
    circle: inner,
    following: { total: following.length, people: followingShown },
    network: { total: network.length, people: networkShown },
    status,
  });
});

const latelyQuery = z.object({
  kind: z.enum(['appeared', 'made', 'mentioned', 'rounds', 'posted']).optional(),
  person: z.string().min(1).max(700).optional(),
  /** `1`: the client shows `rounds` cards, so their guest spots leave `entries`. */
  rounds: z.enum(['0', '1']).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
  cursor: z
    .string()
    .regex(/^\d{1,5}$/)
    .optional(),
});

/** The owner's Lately: their People matched against their own recent items, minus dismissals. */
/**
 * Content Lately leaves out: what the owner dismissed, except an appearance a follow brought that
 * Zine took back out of the Inbox itself (automatic) and the finder still counts as found. One
 * that failed the check is not in the finder's pool, so it stays hidden.
 */
export function latelySkip(
  mine: { content_id: string; status: string; decision_origin: string | null }[],
  pool: Pick<PoolItem, 'contentId' | 'found'>[]
) {
  const found = new Set(pool.filter((item) => item.found).map((item) => item.contentId));
  return new Set(
    mine
      .filter(
        (row) =>
          row.status === 'dismissed' &&
          !(row.decision_origin === 'automatic' && found.has(row.content_id))
      )
      .map((row) => row.content_id)
  );
}

async function latelyFor(env: Env, owner: string, after: Later) {
  const [{ creators, people: list }, pool] = await Promise.all([
    people(env, owner, after),
    lately(env, owner),
  ]);
  const ids = JSON.stringify(pool.map((item) => item.contentId));
  const mine = await all<{
    id: string;
    content_id: string;
    status: string;
    decision_origin: string | null;
  }>(
    env.DB,
    `SELECT id,content_id,status,decision_origin FROM personal_items WHERE owner_id=? AND status IN ('saved','received','dismissed')
      AND content_id IN (SELECT value FROM json_each(?))`,
    owner,
    ids
  );
  const owned = new Map(mine.map((row) => [row.content_id, row]));
  const skip = latelySkip(mine, pool);
  return { creators, list, owned, entries: latelyEntries(pool, list, { skip }) };
}

/** Who is making the rounds (`people-rounds.ts`); missing explanations are worked out after. */
async function latelyRounds(
  c: Context<AppEnv>,
  owner: string,
  { creators, list, owned, entries }: Awaited<ReturnType<typeof latelyFor>>
) {
  const bursts = roundsBursts(entries, new Map(list.map((person) => [person.key, person])));
  const { views, missing } = await roundsViews(c.env, owner, bursts, creators);
  if (missing.length && c.env.ANTHROPIC_API_KEY) {
    const work = Promise.all(missing.map((burst) => makeRounds(c.env, owner, burst, owned)));
    try {
      c.executionCtx.waitUntil(work);
    } catch {
      // No execution context (a direct call): let it finish on its own.
    }
  }
  return views;
}

/** One Lately entry as the API shows it: the person, the thing, and where it lives for you. */
async function latelyJson(
  c: Context<AppEnv>,
  entry: LatelyEntry,
  person: Person,
  owned: Map<string, { id: string; status: string }>,
  image: Image,
  /** Everyone else on the same thing (`latelyCards`). */
  others: { entry: LatelyEntry; person: Person }[] = [],
  quotes: Map<string, string> = new Map()
) {
  const mine = owned.get(entry.contentId);
  const who = async (one: Person, kind: string) => ({
    id: personId(one.key),
    name: one.name,
    imageUrl: await image(one.image),
    following: one.following,
    kind,
  });
  const item = entry.item;
  // Your own copy goes through the item image proxy; a public item keeps its https URL.
  const picture =
    mine && item.thumbnail
      ? ((await clientImages(c, { id: mine.id, content: { thumbnail: item.thumbnail } })).content
          .thumbnail ?? null)
      : item.thumbnail;
  return {
    id: `${personId(person.key)}.${entry.contentId}`,
    kind: entry.kind,
    at: entry.at,
    person: {
      id: personId(person.key),
      name: person.name,
      imageUrl: await image(person.image),
      following: person.following,
    },
    title: item.title,
    creator: item.creator,
    platform: item.platform,
    contentType: item.type,
    url: item.url,
    imageUrl: picture,
    durationSeconds: item.durationSeconds,
    itemId: mine?.id ?? null,
    status: mine ? (mine.status === 'saved' ? 'saved' : 'inbox') : null,
    more: entry.more,
    /** Found by the appearance finder for someone you follow everywhere, not by any show. */
    found: item.found === true,
    /** A line they said in it, from your own transcript (`people-quotes.ts`). */
    quote:
      mine && entry.kind === 'appeared'
        ? (quotes.get(quoteKey(mine.id, person.name)) ?? null)
        : null,
    people: await Promise.all([
      who(person, entry.kind),
      ...others.map((other) => who(other.person, other.entry.kind)),
    ]),
  };
}

/**
 * Quotes for the guest spots on show that are yours. Missing ones are worked out in the
 * background, a couple per request, and show up on a later look.
 */
async function latelyQuotes(
  c: Context<AppEnv>,
  owner: string,
  owned: Map<string, { id: string; status: string }>,
  shown: { entry: LatelyEntry; person: Person }[]
) {
  const wanted = shown.flatMap(({ entry, person }) => {
    const mine = owned.get(entry.contentId);
    return entry.kind === 'appeared' && mine ? [{ itemId: mine.id, name: person.name }] : [];
  });
  const { quotes, missing } = await quotesFor(c.env, owner, wanted);
  const work = missing
    .slice(0, QUOTES_PER_REQUEST)
    .map((one) => makeQuote(c.env, owner, one.itemId, one.name));
  if (work.length) {
    try {
      c.executionCtx.waitUntil(Promise.all(work));
    } catch {
      // No execution context (a direct call): let them finish on their own.
    }
  }
  return quotes;
}

// Registered ahead of `/people/:personId`, which would otherwise take "lately" as an id.
peopleRoutes.get('/people/lately', async (c) => {
  const owner = c.get('principal').userId;
  const query = latelyQuery.parse(c.req.query());
  const [found, follows] = await Promise.all([
    latelyFor(c.env, owner, later(c)),
    personFollows(c.env, owner),
  ]);
  const { creators, list, owned } = found;
  const byKey = new Map(list.map((person) => [person.key, person]));
  const only = query.person ? find(list, query.person) : null;
  // People on the rounds: one card each, alongside guest spots (`people-rounds.ts`).
  const views =
    !query.kind || query.kind === 'appeared' || query.kind === 'rounds'
      ? (await latelyRounds(c, owner, found)).filter(
          (view) => !only || view.burst.person === only.key
        )
      : [];
  const timeline =
    query.kind === 'rounds'
      ? []
      : query.rounds === '1'
        ? withoutRounds(
            found.entries,
            views.map((view) => view.burst)
          )
        : found.entries;
  // Their own posts and writing (`people-posts.ts`), for people you follow; a person's page shows
  // them in their own section, so only `kind=posted` brings them there.
  const entries =
    query.kind !== 'rounds' && (!only || query.kind === 'posted')
      ? [
          ...timeline,
          ...(await postedLately(
            c.env,
            list,
            new Map(creators.map((creator) => [creator.name, creator])),
            { followed: (person) => follows.has(person) }
          )),
        ]
      : timeline;
  // One card per thing, with everyone on it. "All" leaves people's own things to Made, unless
  // someone else turned up on them; one person's page keeps theirs.
  const chosen = latelyCards(
    entries.filter(
      (entry) => (!query.kind || entry.kind === query.kind) && (!only || entry.person === only.key)
    ),
    byKey,
    { made: !!query.kind || !!only }
  );
  const start = Number(query.cursor ?? 0);
  const end = start + query.limit;
  const image = imageFor(c);
  const page = chosen.slice(start, end);
  const quotes = await latelyQuotes(
    c,
    owner,
    owned,
    page.map((card) => ({ entry: card.lead, person: byKey.get(card.lead.person)! }))
  );
  const episode = (view: RoundsView) => (entry: LatelyEntry) =>
    latelyJson(c, entry, byKey.get(view.burst.person)!, owned, image, [], quotes);
  return c.json({
    rounds: query.cursor
      ? []
      : await Promise.all(
          views.map(async (view) => ({
            personId: personId(view.burst.person),
            name: view.burst.name,
            imageUrl: await image(byKey.get(view.burst.person)?.image ?? null),
            showCount: view.burst.entries.length,
            days: view.burst.days,
            reason: view.reason,
            picks: await Promise.all(
              view.picked.map(async (entry, index) => ({
                ...(await episode(view)(entry)),
                why: view.picks[index]?.why ?? null,
              }))
            ),
            rest: await Promise.all(view.rest.map(episode(view))),
            sameGround: view.sameGround,
          }))
        ),
    entries: await Promise.all(
      page.map((card) =>
        latelyJson(
          c,
          card.lead,
          byKey.get(card.lead.person)!,
          owned,
          image,
          card.others.map((entry) => ({ entry, person: byKey.get(entry.person)! })),
          quotes
        )
      )
    ),
    nextCursor: end < chosen.length ? String(end) : null,
  });
});

/** At most three for Home: guest spots, someone several shows talked about, their new things. */
peopleRoutes.get('/people/lately/picks', async (c) => {
  const owner = c.get('principal').userId;
  const found = await latelyFor(c.env, owner, later(c));
  const { creators, list, owned, entries } = found;
  const byKey = new Map(list.map((person) => [person.key, person]));
  const saved = new Set(
    [...owned.entries()].filter(([, row]) => row.status === 'saved').map(([content]) => content)
  );
  // Someone on the rounds gets one pick, their burst's first, labelled with how many shows.
  const picks = roundsPicks(
    entries,
    await latelyRounds(c, owner, found),
    byKey,
    new Map(creators.map((creator) => [creator.name, creator])),
    saved
  );
  const image = imageFor(c);
  const quotes = await latelyQuotes(
    c,
    owner,
    owned,
    picks.map((pick) => ({ entry: pick.entry, person: byKey.get(pick.entry.person)! }))
  );
  return c.json({
    picks: await Promise.all(
      picks.map(async (pick) => ({
        kind: pick.kind,
        shows: pick.shows,
        rounds: pick.rounds,
        entry: await latelyJson(
          c,
          pick.entry,
          byKey.get(pick.entry.person)!,
          owned,
          image,
          [],
          quotes
        ),
      }))
    ),
  });
});

async function respond(c: Context<AppEnv>, owner: string, partKey: string) {
  const { creators, edits: corrections, people: list } = await people(c.env, owner, later(c));
  const person = list.find((candidate) => candidate.parts.includes(partKey));
  if (!person) return { person: null, suggestions: [] };
  return detail(
    person,
    list,
    new Map(creators.map((creator) => [creator.name, creator])),
    corrections,
    imageFor(c),
    await personFollows(c.env, owner)
  );
}

// Who they talk to (`people-edges.ts`), registered ahead of `/people/:personId`.
/** What `people-edges.ts` needs: the owner's People, whom they hid and whom they follow everywhere. */
async function edgeContext(c: Context<AppEnv>, owner: string) {
  const [{ creators, edits: corrections, people: list, hidden }, follows] = await Promise.all([
    people(c.env, owner, later(c)),
    personFollows(c.env, owner),
  ]);
  return {
    people: list,
    creators,
    edits: corrections,
    hidden,
    followed: (person: Person) => follows.has(person),
    image: imageFor(c),
    personId,
  };
}

peopleRoutes.get('/people/suggestions', async (c) => {
  const owner = c.get('principal').userId;
  return c.json(await peopleSuggestions(c.env, owner, await edgeContext(c, owner)));
});

peopleRoutes.get('/people/:personId/connections', async (c) => {
  const owner = c.get('principal').userId;
  const context = await edgeContext(c, owner);
  const person = find(context.people, c.req.param('personId'));
  return c.json(await personConnections(c.env, owner, context, person));
});

peopleRoutes.get('/people/:personId', async (c) => {
  const owner = c.get('principal').userId;
  const found = await people(c.env, owner, later(c));
  const key = keyOf(c.req.param('personId'));
  // Someone the last build does not have yet: worth the wait.
  const unseen =
    found.stale && !!key && !found.people.some((candidate) => candidate.parts.includes(key));
  let { creators, edits: corrections, people: list } = unseen ? await people(c.env, owner) : found;
  let person = find(list, c.req.param('personId'));
  // First time anyone opens them: fetch their X picture now rather than wait for the queue.
  const handle = xHandleOf(person);
  if (handle && !person.image?.startsWith('xavatar:') && (await xAvatarNow(c.env, handle))) {
    ({ creators, edits: corrections, people: list } = await people(c.env, owner, later(c)));
    person = find(list, c.req.param('personId'));
  }
  return c.json(
    await detail(
      person,
      list,
      new Map(creators.map((creator) => [creator.name, creator])),
      corrections,
      imageFor(c),
      await personFollows(c.env, owner)
    )
  );
});

/**
 * "Not an appearance" on an item a follow brought (docs/people.md, "Follow a person"): recorded
 * for the owner, dismissed, and that follow stops bringing its channel or show.
 */
peopleRoutes.post('/people/appearances/not-them', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, notThemSchema);
  return c.json(await notThem(c.env, owner, input.itemId));
});

/** Follow a person everywhere, or change what it brings (docs/people.md, "Follow a person"). */
peopleRoutes.put('/people/:personId/follow', async (c) => {
  const owner = c.get('principal').userId;
  const input = c.req.header('content-type')
    ? await parseBody(c.req.raw, followBodySchema)
    : { options: undefined };
  const person = find((await people(c.env, owner, later(c))).people, c.req.param('personId'));
  await followPerson(c.env, owner, person, input.options ?? {});
  return c.json(await respond(c, owner, person.key));
});
peopleRoutes.delete('/people/:personId/follow', async (c) => {
  const owner = c.get('principal').userId;
  const person = find((await people(c.env, owner, later(c))).people, c.req.param('personId'));
  await unfollowPerson(c.env, owner, person);
  return c.json(await respond(c, owner, person.key));
});

async function record(
  env: Env,
  owner: string,
  kind: EditRow['kind'],
  partKey: string,
  values: { other?: string; action?: 'add' | 'remove'; value?: unknown }
) {
  await atomicOwnerWrite(env, owner, [
    stmt(
      env.DB,
      'INSERT INTO person_edits(id,owner_id,kind,part_key,other_key,action,value_json,created_at) VALUES(?,?,?,?,?,?,?,?)',
      id('ped'),
      owner,
      kind,
      partKey,
      values.other ?? null,
      values.action ?? null,
      values.value === undefined ? null : JSON.stringify(values.value),
      now()
    ),
  ]);
}

const personUpdate = z
  .object({
    name: z.string().trim().min(1).max(200).nullable().optional(),
    hidden: z.boolean().optional(),
  })
  .strict();
const postsQuery = z.object({
  kind: z.enum(['post', 'writing']).optional(),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z
    .string()
    .regex(/^\d{1,4}$/)
    .optional(),
});
/** In their own words: their posts and writing on platforms Zine can read (`people-posts.ts`). */
peopleRoutes.get('/people/:personId/posts', async (c) => {
  const owner = c.get('principal').userId;
  const query = postsQuery.parse(c.req.query());
  const { creators, people: list } = await people(c.env, owner, later(c));
  const person = find(list, c.req.param('personId'));
  return c.json(
    await personPosts(
      c.env,
      person,
      new Map(creators.map((creator) => [creator.name, creator])),
      query
    )
  );
});

peopleRoutes.patch('/people/:personId', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, personUpdate);
  const person = find((await people(c.env, owner, later(c))).people, c.req.param('personId'));
  await record(c.env, owner, 'person', person.key, { value: input });
  if (input.hidden) return c.json({ person: null, suggestions: [] });
  return c.json(await respond(c, owner, person.key));
});

const otherPerson = z.object({ personId: z.string().min(1).max(700) }).strict();
for (const kind of ['merge', 'split'] as const)
  peopleRoutes.post(`/people/:personId/${kind}`, async (c) => {
    const owner = c.get('principal').userId;
    const input = await parseBody(c.req.raw, otherPerson);
    const list = (await people(c.env, owner, later(c))).people;
    const person = find(list, c.req.param('personId'));
    const other = find(list, input.personId);
    if (other.key === person.key) throw new ApiError(422, 'same_person', 'That is the same person');
    await record(c.env, owner, kind, person.key, { other: other.key });
    return c.json(await respond(c, owner, person.key));
  });

const creatorChange = z
  .object({ creator: z.string().min(1).max(300), action: z.enum(['add', 'remove']) })
  .strict();
peopleRoutes.post('/people/:personId/creators', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, creatorChange);
  const { creators, people: list } = await people(c.env, owner, later(c));
  const person = find(list, c.req.param('personId'));
  if (input.action === 'add' && !creators.some((creator) => creator.name === input.creator))
    throw new ApiError(404, 'not_found', 'No creator by that name in your library');
  if (input.action === 'remove' && person.makes.length <= 1)
    throw new ApiError(
      422,
      'last_creator',
      'Merge or hide this person instead of unlinking their only show'
    );
  await record(c.env, owner, 'creator', person.key, {
    action: input.action,
    value: { creator: input.creator },
  });
  return c.json(await respond(c, owner, person.key));
});

/**
 * Look again: the person's shows and the person are first in line on the next background run,
 * whatever their age or failures. Socials still count against the daily cap.
 */
peopleRoutes.post('/people/:personId/refresh', async (c) => {
  const owner = c.get('principal').userId;
  const { creators, people: list } = await people(c.env, owner, later(c));
  const person = find(list, c.req.param('personId'));
  const byName = new Map(creators.map((creator) => [creator.name, creator]));
  const made = person.makes.flatMap((make) => byName.get(make.creator) ?? []);
  const sourceKeys = made.map((creator) => sourceKey(creator.platform, creator.name));
  const names = new Set([person.name, ...person.parts.filter((part) => part.startsWith('h:'))]);
  for (const creator of made)
    for (const named of creator.resolution?.people ?? [])
      if (
        creator.resolution?.kind === 'person' ||
        person.parts.includes(`h:${profileKey(named.name)}`) ||
        named.name === person.name
      )
        names.add(named.name);
  const keys = [...names].map((name) => (name.startsWith('h:') ? name.slice(2) : profileKey(name)));
  const at = now();
  await c.env.DB.batch([
    stmt(
      c.env.DB,
      'UPDATE people_sources SET requested_at=? WHERE key IN (SELECT value FROM json_each(?))',
      at,
      JSON.stringify(sourceKeys)
    ),
    stmt(
      c.env.DB,
      'UPDATE people_profiles SET requested_at=? WHERE key IN (SELECT value FROM json_each(?))',
      at,
      JSON.stringify(keys)
    ),
  ]);
  // Their X picture is checked again right away.
  const handle = xHandleOf(person);
  if (handle) await xAvatarNow(c.env, handle, { force: true });
  return c.json(await respond(c, owner, person.key));
});

const linkChange = z
  .object({ url: z.string().url().max(500), action: z.enum(['add', 'remove']) })
  .strict();
peopleRoutes.post('/people/:personId/links', async (c) => {
  const owner = c.get('principal').userId;
  const input = await parseBody(c.req.raw, linkChange);
  const profile = socialProfile(input.url);
  if (!profile)
    throw new ApiError(
      422,
      'unsupported_link',
      'Use a profile link on X, Instagram, Threads, LinkedIn, TikTok or Bluesky'
    );
  const person = find((await people(c.env, owner, later(c))).people, c.req.param('personId'));
  await record(c.env, owner, 'link', person.key, {
    action: input.action,
    value: { platform: profile.platform, handle: profile.handle },
  });
  return c.json(await respond(c, owner, person.key));
});
