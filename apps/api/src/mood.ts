import { z } from 'zod4';
import { itemCards, PICK_TYPES } from './home';
import { all } from './lib';
import { filterSchema, filterSql } from './query';
import type { Env } from './types';

/**
 * Pick for me as a deck of cards: a swipe right means "in the mood for something like this", a
 * swipe left "not this". Each swipe narrows the open saves to the ones closest to that mood until
 * a few are left. Nothing is stored: the client sends its swipes with every read and they are
 * replayed, so the same swipes always lead to the same place and undo is one swipe fewer.
 *
 * Likeness comes from what is already kept about each save (words, topics, format, length,
 * creator). No model runs, so a swipe costs two D1 reads and the cards it shows.
 */

/** Few enough left to choose from at a glance. */
export const MOOD_FINALISTS = 3;
/** Of the saves left, the share a swipe keeps. */
const KEEP_LIKED = 0.5;
const KEEP_PASSED = 0.7;
/** Until something is liked a pass drops little: "not this one" says less than "like this". */
const KEEP_BEFORE_LIKE = 0.85;
/** More open saves than this and each deck draws from its own random part of them. */
export const MOOD_POOL = 800;
export const MOOD_SWIPES = 60;

export type Swipe = { id: string; liked: boolean };
export type MoodSave = {
  id: string;
  type: string;
  title?: string;
  text?: string;
  topics: string[];
  creator?: string;
  seconds?: number;
};

export const homeMoodQuerySchema = z
  .object({
    type: z
      .string()
      .optional()
      .transform((value) => value?.split(',').filter(Boolean))
      .pipe(z.array(z.string().max(100)).max(30).optional()),
    seed: z.coerce.number().int().min(0).max(999_999).default(0),
    swipes: z
      .string()
      .regex(/^itm_[a-f0-9]+:(like|pass)(,itm_[a-f0-9]+:(like|pass))*$/)
      .optional()
      .transform((value): Swipe[] =>
        (value?.split(',') ?? []).map((swipe) => {
          const [id, answer] = swipe.split(':');
          return { id, liked: answer === 'like' };
        })
      )
      .pipe(z.array(z.object({ id: z.string(), liked: z.boolean() })).max(MOOD_SWIPES)),
  })
  .strict();

// MARK: Likeness

const STOPWORDS = new Set(
  `a about after all also an and any are as at be because been before being but by can could did do
  does for from get had has have he her him his how i if in into is it its just like more most my new
  no not now of on one or our out over she should so some than that the their them then there these
  they this those through to too up us use using very was we were what when where which while who why
  will with would you your http https www com co discusses discuss discussion author article video
  episode podcast post show shares various including text user users`.split(/\s+/)
);

function tokens(text: string) {
  return (text.toLowerCase().match(/[\p{L}\p{N}][\p{L}\p{N}+#-]*/gu) ?? []).filter(
    (word) => word.length > 1 && !STOPWORDS.has(word)
  );
}

/** 0: a glance. 1: a sitting of minutes. 2: up to an hour. 3: longer. */
function lengthOf(save: MoodSave) {
  if (save.type === 'post' || save.type === 'thread') return 0;
  if (save.type === 'book') return 3;
  if (save.seconds === undefined) return save.type === 'podcast_episode' ? 2 : 1;
  return save.seconds < 20 * 60 ? 1 : save.seconds <= 60 * 60 ? 2 : 3;
}

const formatOf = (type: string) =>
  ({ thread: 'post', unknown: 'article' })[type as 'thread' | 'unknown'] ?? type;
const PLAYED = ['video', 'podcast_episode'];
const SHORT_READS = ['article', 'post'];

type Traits = {
  save: MoodSave;
  words: Map<string, number>;
  format: string;
  length: number;
  creator?: string;
};

function traitsOf(saves: readonly MoodSave[]): Traits[] {
  const counts = saves.map((save) => {
    const words = new Map<string, number>();
    const add = (text: string | undefined, weight: number) => {
      for (const word of tokens(text ?? '')) words.set(word, (words.get(word) ?? 0) + weight);
    };
    add(save.title, 2);
    add(save.topics.slice(0, 12).join(' '), 2);
    add(save.text?.slice(0, 600), 1);
    return words;
  });
  const holding = new Map<string, number>();
  for (const words of counts)
    for (const word of words.keys()) holding.set(word, (holding.get(word) ?? 0) + 1);
  return saves.map((save, index) => {
    const words = new Map<string, number>();
    let square = 0;
    for (const [word, count] of counts[index]) {
      const weight = (1 + Math.log(count)) * Math.log((saves.length + 1) / holding.get(word)!);
      words.set(word, weight);
      square += weight * weight;
    }
    const norm = Math.sqrt(square) || 1;
    for (const [word, weight] of words) words.set(word, weight / norm);
    return {
      save,
      words,
      format: formatOf(save.type),
      length: lengthOf(save),
      creator: save.creator?.trim().toLowerCase() || undefined,
    };
  });
}

const sameCreator = (a: Traits, b: Traits) => a.creator !== undefined && a.creator === b.creator;

const sameThing = (a: Traits, b: Traits) =>
  !!a.save.title && a.save.title === b.save.title && a.creator === b.creator;

type Weights = { about: number; format: number; length: number; creator: number };
const LIKED: Weights = { about: 0.55, format: 0.2, length: 0.15, creator: 0.1 };
/** Passing on a video is about its subject far more than about videos. */
const PASSED: Weights = { about: 0.75, format: 0.08, length: 0.05, creator: 0.12 };

/** How alike two saves are, 0 to 1: mostly what they are about, then format, length and creator. */
function likeness(a: Traits, b: Traits, weights = LIKED) {
  const [few, many] = a.words.size < b.words.size ? [a.words, b.words] : [b.words, a.words];
  let about = 0;
  for (const [word, weight] of few) about += weight * (many.get(word) ?? 0);
  // Two short texts on one subject share few words: a cosine near 0.3 is already a close match.
  about = Math.min(1, about * 3);
  const format =
    a.format === b.format
      ? 1
      : [PLAYED, SHORT_READS].some((kin) => kin.includes(a.format) && kin.includes(b.format))
        ? 0.5
        : 0;
  const length = 1 - Math.abs(a.length - b.length) / 3;
  const creator = sameCreator(a, b) ? 1 : 0;
  return (
    weights.about * about +
    weights.format * format +
    weights.length * length +
    weights.creator * creator
  );
}

/** A steady number in 0..<1 for an id in one deck. */
function chance(seed: number, id: string) {
  let hash = 2166136261 ^ seed;
  for (let index = 0; index < id.length; index++)
    hash = Math.imul(hash ^ id.charCodeAt(index), 16777619);
  hash = Math.imul(hash ^ (hash >>> 15), 2246822507);
  return ((hash ^ (hash >>> 13)) >>> 0) / 4294967296;
}

// MARK: The deck

export type Mood = {
  /** The card to ask about next; none once a few are left. */
  next?: string;
  /** Ids still in the running, best match first, without anything already swiped. */
  left: string[];
  /** Liked ids, latest first. */
  liked: string[];
  /** What the saves left have in common, in a few words each. */
  leaning: string[];
};

export class MoodDeck {
  private readonly traits: Traits[];
  private readonly byId: Map<string, Traits>;

  constructor(
    saves: readonly MoodSave[],
    private readonly seed: number
  ) {
    this.traits = traitsOf(saves);
    this.byId = new Map(this.traits.map((traits) => [traits.save.id, traits]));
  }

  /** Replays the swipes. One on a save that has since been finished or removed counts for nothing. */
  after(swipes: readonly Swipe[]): Mood {
    let left = this.traits;
    const score = new Map(this.traits.map((traits) => [traits, 0]));
    const best = (a: Traits, b: Traits) =>
      score.get(b)! - score.get(a)! || this.chanceOf(a) - this.chanceOf(b);
    const shown: Traits[] = [];
    const liked: Traits[] = [];
    for (const swipe of swipes) {
      const card = this.byId.get(swipe.id);
      if (!card || shown.includes(card)) continue;
      shown.push(card);
      if (swipe.liked) liked.unshift(card);
      // The same thing saved twice is one card.
      left = left.filter((traits) => traits !== card && !sameThing(traits, card));
      for (const traits of left)
        score.set(
          traits,
          score.get(traits)! +
            (swipe.liked ? likeness(traits, card) : -0.6 * likeness(traits, card, PASSED))
        );
      const share = swipe.liked ? KEEP_LIKED : liked.length ? KEEP_PASSED : KEEP_BEFORE_LIKE;
      const keep = Math.ceil(left.length * share);
      left = [...left].sort(best).slice(0, Math.max(keep, Math.min(left.length, MOOD_FINALISTS)));
    }
    left = [...left].sort(best);
    return {
      next: left.length > MOOD_FINALISTS ? this.ask(left, shown, score).save.id : undefined,
      left: left.map((traits) => traits.save.id),
      liked: liked.map((traits) => traits.save.id),
      leaning: this.leaning(left, liked),
    };
  }

  private chanceOf(traits: Traits) {
    return chance(this.seed, traits.save.id);
  }

  /**
   * The card that tells the most: a good match that stands for many of the saves left, and is
   * unlike those already shown, so the deck does not ask the same question twice.
   */
  private ask(left: Traits[], shown: Traits[], score: Map<Traits, number>) {
    const sample = [...left].sort((a, b) => this.chanceOf(a) - this.chanceOf(b)).slice(0, 40);
    const recent = shown.slice(-6);
    const value = (traits: Traits) => {
      const match = shown.length ? score.get(traits)! / shown.length : 0;
      const stands =
        sample.reduce((sum, other) => sum + likeness(traits, other), 0) / sample.length;
      const repeats = Math.max(0, ...recent.map((other) => likeness(traits, other)));
      const sameVoice = recent.slice(-2).some((other) => sameCreator(traits, other));
      // A bare link says nothing to go by.
      const blank = !traits.save.title || /^https?:\/\/\S+$/.test(traits.save.title.trim());
      return (
        match +
        0.5 * stands -
        0.4 * repeats -
        (sameVoice ? 0.2 : 0) +
        0.25 * this.chanceOf(traits) -
        (blank ? 1 : 0)
      );
    };
    let chosen = left[0];
    let top = -Infinity;
    for (const traits of left) {
      const worth = value(traits);
      if (worth > top) [chosen, top] = [traits, worth];
    }
    return chosen;
  }

  /** Traits of a liked save that the ones left share far more often than the whole deck did. */
  private leaning(left: Traits[], liked: Traits[]) {
    if (!liked.length || left.length < 2) return [];
    const share = (key: string, among: Traits[]) =>
      among.filter((traits) => labels(traits).has(key)).length / among.length;
    const wanted = new Map(liked.flatMap((traits) => [...labels(traits)]));
    // A topic only one creator uses is that channel's own tag, not something the saves share.
    const isShared = (key: string) =>
      new Set(left.filter((traits) => labels(traits).has(key)).map((traits) => traits.creator))
        .size > 1;
    const taken: string[] = [];
    return [...wanted]
      .map(([key, label]) => {
        const now = share(key, left);
        return { key, label, now, lift: now / share(key, this.traits) };
      })
      .filter(({ key, now, lift }) =>
        key.startsWith('topic:')
          ? now >= 0.2 && lift >= 1.5 && isShared(key)
          : now >= 0.6 && lift >= 1.2
      )
      .sort((a, b) => b.now * Math.log(b.lift) - a.now * Math.log(a.lift))
      .filter(({ label }) => {
        // "AI agents" says little after "AI", nor "Agent" after "Agents".
        const words = ` ${label.toLowerCase().replace(/s\b/g, '')} `;
        if (taken.some((other) => other.includes(words) || words.includes(other))) return false;
        taken.push(words);
        return true;
      })
      .slice(0, 3)
      .map(({ label }) => label);
  }
}

const FORMAT_LABELS: Record<string, string> = {
  video: 'Videos',
  podcast_episode: 'Podcasts',
  article: 'Articles',
  post: 'Posts',
  book: 'Books',
};
/** Topics that only name a kind of page: the format label says it better. */
const KINDS = new Set(
  'article articles blog link links podcast podcasts post posts tweet tweets video videos youtube'.split(
    ' '
  )
);
const LENGTH_LABELS = ['', 'Under 20 min', '20 to 60 min', 'Over an hour'];

function labels(traits: Traits) {
  const found = new Map<string, string>();
  const format = FORMAT_LABELS[traits.format];
  if (format) found.set(`format:${traits.format}`, format);
  if (PLAYED.includes(traits.format) && traits.save.seconds !== undefined)
    found.set(`length:${traits.length}`, LENGTH_LABELS[traits.length]);
  for (const topic of traits.save.topics.slice(0, 12)) {
    const key = topic.trim().toLowerCase();
    // Videos are often tagged with their own channel's name.
    if (!key || key.length > 24 || KINDS.has(key)) continue;
    if (traits.creator && key.includes(traits.creator)) continue;
    found.set(`topic:${key}`, topic.trim()[0].toUpperCase() + topic.trim().slice(1));
  }
  return found;
}

// MARK: Reading

const TRAIT_FIELDS = ['title', 'topics', 'summary', 'description', 'creator', 'durationSeconds'];

async function moodSaves(env: Env, owner: string, types: string[] | undefined, seed: number) {
  const { where, params } = filterSql(
    owner,
    filterSchema.parse({
      status: 'saved',
      archived: false,
      completed: false,
      types: types?.length ? types : PICK_TYPES,
    })
  );
  const rows = await all<{ id: string; content_id: string; type: string; total: number }>(
    env.DB,
    `SELECT p.id,p.content_id,COALESCE(p.content_type,c.kind) AS type,COUNT(*) OVER () AS total
    FROM personal_items p JOIN content_items c ON c.id=p.content_id
    WHERE ${where.join(' AND ')} ORDER BY (p.rowid*7919+?)*48271%2147483647,p.id LIMIT ?`,
    ...params,
    seed * 104729,
    MOOD_POOL
  );
  // The same precedence as every other read of an item: the first row of a field is the one shown.
  const facts = await all<{ content_id: string; field: string; value_json: string }>(
    env.DB,
    `SELECT content_id,field,substr(value_json,1,4000) AS value_json FROM contributions
    WHERE content_id IN (SELECT value FROM json_each(?)) AND (owner_id IS NULL OR owner_id=?)
      AND field IN (SELECT value FROM json_each(?)) AND value_json IS NOT NULL
    ORDER BY content_id,CASE WHEN category='correction' THEN 1 ELSE 0 END DESC,
      priority DESC,created_at ASC,id ASC`,
    JSON.stringify(rows.map((row) => row.content_id)),
    owner,
    JSON.stringify(TRAIT_FIELDS)
  );
  const known = new Map<string, Map<string, unknown>>();
  for (const { content_id, field, value_json } of facts) {
    const fields = known.get(content_id) ?? new Map<string, unknown>();
    known.set(content_id, fields);
    if (!fields.has(field)) fields.set(field, parsed(value_json));
  }
  const saves = rows.map((row): MoodSave => {
    const fields = known.get(row.content_id);
    const text = (field: string) => {
      const value = fields?.get(field);
      return typeof value === 'string' && value.trim() ? value : undefined;
    };
    const creator = fields?.get('creator') as { name?: unknown } | string | undefined;
    const name = typeof creator === 'object' ? creator?.name : creator;
    const topics = fields?.get('topics');
    const seconds = fields?.get('durationSeconds');
    return {
      id: row.id,
      type: row.type,
      title: text('title'),
      text: text('summary') ?? text('description'),
      topics: Array.isArray(topics)
        ? topics.filter((topic): topic is string => typeof topic === 'string')
        : [],
      creator: typeof name === 'string' ? name : undefined,
      seconds: typeof seconds === 'number' && seconds > 0 ? seconds : undefined,
    };
  });
  return { saves, total: rows[0]?.total ?? 0 };
}

/** A long value is cut in SQL; what was a string is still readable up to the cut. */
function parsed(json: string): unknown {
  try {
    return JSON.parse(json);
  } catch {
    return json.startsWith('"') ? json.slice(1).replace(/\\["nrt\\/]|\\u?[0-9a-f]*$/g, ' ') : null;
  }
}

/**
 * Where the swipes have led: the card to ask about now and the one each answer would bring (so
 * the next card is on screen before the next read), or, once few are left, the finalists.
 */
export async function moodForMe(
  env: Env,
  owner: string,
  { type, seed, swipes }: z.infer<typeof homeMoodQuerySchema>
) {
  const { saves, total } = await moodSaves(env, owner, type, seed);
  const deck = new MoodDeck(saves, seed);
  const mood = deck.after(swipes);
  const answer = (liked: boolean) =>
    mood.next && deck.after([...swipes, { id: mood.next, liked }]).next;
  const onLike = answer(true);
  const onPass = answer(false);
  const finalists = mood.next ? [] : mood.left;
  const liked = mood.next ? [] : mood.liked.slice(0, MOOD_FINALISTS);
  const cards = await itemCards(
    env,
    owner,
    [mood.next, onLike, onPass, ...finalists, ...liked].filter((id) => id !== undefined)
  );
  const card = (id: string | undefined) => (id && cards.get(id)) || null;
  const list = (ids: string[]) => ids.map(card).filter((found) => found !== null);
  return {
    total,
    left: swipes.length ? mood.left.length : total,
    leaning: mood.leaning,
    card: card(mood.next),
    onLike: card(onLike),
    onPass: card(onPass),
    finalists: list(finalists),
    liked: list(liked),
  };
}
