import { describe, expect, it } from 'vitest';
import {
  homeMoodQuerySchema,
  MOOD_FINALISTS,
  MoodDeck,
  type MoodSave,
  type Swipe,
} from '../src/mood';

const SUBJECTS = {
  agents: ['Coding agents', 'agent loops tools prompts context windows models'],
  history: ['Ancient ruins', 'archaeology pyramids egypt lost civilizations empire'],
  cooking: ['Weeknight pasta', 'kitchen recipes garlic sauce noodles dinner'],
  money: ['Index funds', 'investing stocks markets savings retirement portfolio'],
};
const FORMATS = [
  { type: 'video', seconds: 4200 },
  { type: 'podcast_episode', seconds: 3000 },
  { type: 'article', seconds: undefined },
  { type: 'post', seconds: undefined },
];
const saves: MoodSave[] = Object.entries(SUBJECTS).flatMap(([subject, [title, text]]) =>
  Array.from({ length: 24 }, (_, index) => ({
    id: `${subject}-${index}`,
    title: `${title} ${index}`,
    text,
    topics: [subject],
    creator: `${subject} maker ${index % 6}`,
    ...FORMATS[index % 4],
  }))
);

/** Swipes a whole deck, right on whatever `wants` says yes to. */
function play(seed: number, wants: (id: string, save: MoodSave) => boolean) {
  const deck = new MoodDeck(saves, seed);
  const swipes: Swipe[] = [];
  const lefts: number[] = [];
  for (;;) {
    const mood = deck.after(swipes);
    lefts.push(mood.left.length);
    if (!mood.next) return { mood, swipes, lefts };
    expect(swipes.map((swipe) => swipe.id)).not.toContain(mood.next);
    const save = saves.find(({ id }) => id === mood.next)!;
    swipes.push({ id: mood.next, liked: wants(save.id, save) });
    expect(swipes.length).toBeLessThan(40);
  }
}

describe('MoodDeck', () => {
  it.each([1, 2, 3])('narrows to the subject that was swiped right (deck %i)', (seed) => {
    const { mood, lefts } = play(seed, (id) => id.startsWith('history'));
    expect(mood.left.length).toBeGreaterThan(0);
    expect(mood.left.length).toBeLessThanOrEqual(MOOD_FINALISTS);
    for (const id of mood.left) expect(id).toMatch(/^history/);
    expect(mood.leaning).toContain('History');
    for (let index = 1; index < lefts.length; index++)
      expect(lefts[index]).toBeLessThan(lefts[index - 1]);
  });

  it("says neither a channel's own tags nor one thing twice", () => {
    const tagged = saves.map((save, index) =>
      save.id.startsWith('history')
        ? {
            ...save,
            topics: ['Podcast', 'history', 'history podcast', ...(index % 6 ? [] : ['makerzero'])],
          }
        : save
    );
    const deck = new MoodDeck(tagged, 1);
    const { leaning } = deck.after(
      ['history-0', 'history-6'].map((id): Swipe => ({ id, liked: true }))
    );
    expect(leaning.filter((label) => /history/i.test(label))).toHaveLength(1);
    expect(leaning).not.toContain('Makerzero');
    expect(leaning).not.toContain('Podcast');
  });

  it('ends even when everything is passed on', () => {
    const { mood } = play(4, () => false);
    expect(mood.liked).toEqual([]);
    expect(mood.leaning).toEqual([]);
    expect(mood.left.length).toBeLessThanOrEqual(MOOD_FINALISTS);
  });

  it('goes back exactly one step when the last swipe is left out', () => {
    const { swipes } = play(5, (id) => id.startsWith('money'));
    const deck = new MoodDeck(saves, 5);
    const before = deck.after(swipes.slice(0, 2));
    expect(before.next).toBe(swipes[2].id);
    expect(deck.after(swipes.slice(0, 2))).toEqual(before);
  });

  it('starts another deck somewhere else', () => {
    const first = [1, 2, 3, 4, 5, 6].map((seed) => new MoodDeck(saves, seed).after([]).next);
    expect(new Set(first).size).toBeGreaterThan(1);
  });

  it('ignores a swipe on a save that is gone, and needs none for a handful', () => {
    const deck = new MoodDeck(saves, 1);
    expect(deck.after([{ id: 'finished-since', liked: true }])).toEqual(deck.after([]));
    expect(new MoodDeck(saves.slice(0, 3), 1).after([])).toMatchObject({ next: undefined });
    expect(new MoodDeck([], 1).after([])).toEqual({
      next: undefined,
      left: [],
      liked: [],
      leaning: [],
    });
  });

  it('shows the same thing saved twice only once', () => {
    const twice = [...saves, { ...saves[0], id: 'again' }];
    const { left } = new MoodDeck(twice, 1).after([{ id: 'again', liked: true }]);
    expect(left).not.toContain(saves[0].id);
  });
});

describe('homeMoodQuerySchema', () => {
  it('reads swipes in order and refuses anything else', () => {
    expect(homeMoodQuerySchema.parse({ swipes: 'itm_a1:like,itm_b2:pass', seed: '7' })).toEqual({
      type: undefined,
      seed: 7,
      swipes: [
        { id: 'itm_a1', liked: true },
        { id: 'itm_b2', liked: false },
      ],
    });
    for (const swipes of ['itm_a1', 'itm_a1:maybe', 'nope:like'])
      expect(homeMoodQuerySchema.safeParse({ swipes }).success).toBe(false);
    const many = Array.from({ length: 61 }, (_, index) => `itm_${index}:pass`).join(',');
    expect(homeMoodQuerySchema.safeParse({ swipes: many }).success).toBe(false);
  });
});
