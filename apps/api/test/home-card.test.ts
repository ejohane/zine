import { describe, expect, it } from 'vitest';
import { homeCard, openingText, PAGE_PREVIEW_LIMIT, withReadingFacts } from '../src/home';

type Item = Parameters<typeof homeCard>[0];
const item = (content: Record<string, unknown>, fields: Record<string, unknown> = {}) =>
  ({
    id: 'itm_1',
    status: 'saved',
    archived: false,
    savedAt: '2026-11-15T00:00:00Z',
    enrichment: { fields, components: [] },
    progress: { position: null, unit: null, completedAt: null, updatedAt: null },
    content: {
      id: 'cnt_1',
      url: 'https://example.com/a',
      platform: 'web',
      type: 'article',
      ...content,
    },
  }) as unknown as Item;

describe('Home card opening text', () => {
  it('keeps whole paragraphs while they fit', () => {
    const text = 'First paragraph here.\n\nSecond one.\n\nThird.';
    expect(openingText(text)).toBe(text);
  });

  it('cuts a long paragraph at a sentence boundary', () => {
    const sentence = 'This sentence has exactly some words in it. ';
    const preview = openingText(sentence.repeat(40), 200)!;
    expect(preview.length).toBeLessThanOrEqual(200);
    expect(preview.endsWith('in it.')).toBe(true);
  });

  it('falls back to a word boundary with an ellipsis', () => {
    const preview = openingText('word '.repeat(300), 100)!;
    expect(preview.length).toBeLessThanOrEqual(100);
    expect(preview.endsWith('word…')).toBe(true);
  });
});

describe('homeCard', () => {
  it('adds reading time and a preview from complete article text without returning the text', () => {
    const text = Array.from({ length: 5 }, () => 'word '.repeat(100).trim()).join('\n\n');
    const card = homeCard(item({ title: 'T', article: { text, coverage: 'complete' } }));
    expect(card.content.readMinutes).toBe(3);
    expect(card.content.preview).toBeTruthy();
    expect(card.content).not.toHaveProperty('article');
  });

  it('omits reading time for partial articles and uses the summary when there is no text', () => {
    const partial = homeCard(item({ article: { text: 'Short text.', coverage: 'partial' } }));
    expect(partial.content.readMinutes).toBeUndefined();
    expect(partial.content.preview).toBe('Short text.');
    const bare = homeCard(item({ summary: 'A summary.' }));
    expect(bare.content.preview).toBe('A summary.');
    expect(bare.content.readMinutes).toBeUndefined();
  });

  it('uses the author’s own thread from the saved post and counts its posts', () => {
    const card = homeCard(
      item({
        type: 'post',
        platform: 'x',
        thread: {
          selectedId: '2',
          posts: [
            { id: '1', author_id: 'other', text: 'Parent from someone else' },
            { id: '2', author_id: 'a', text: 'Saved post' },
            { id: '3', author_id: 'a', text: 'Follow-up' },
          ],
        },
      })
    );
    expect(card.content.preview).toBe('Saved post\n\nFollow-up');
    expect(card.content.threadPosts).toBe(2);
    expect(card.content).not.toHaveProperty('thread');
  });

  it('carries what the bookmark hero opens with, named as on the item', () => {
    const thread = { contributionId: 'enr_t', category: 'source', provenance: {} };
    const card = homeCard(
      item(
        {
          type: 'post',
          platform: 'x',
          title: 'T',
          description: 'A description.',
          publishedAt: '2026-11-01T10:00:00Z',
          chapters: [{ startSeconds: 0, title: 'Intro' }],
          links: [{ url: 'https://example.com' }],
        },
        { thread, title: { contributionId: 'enr_title', category: 'source', provenance: {} } }
      )
    );
    expect(card).toMatchObject({
      id: 'itm_1',
      status: 'saved',
      archived: false,
      content: { description: 'A description.', publishedAt: '2026-11-01T10:00:00Z' },
      enrichment: { fields: { thread } },
    });
    expect(Object.keys(card.enrichment.fields)).toEqual(['thread']);
    expect(card.content).not.toHaveProperty('chapters');
    expect(card.content).not.toHaveProperty('links');
    const plain = homeCard(item({ title: 'No thread' }));
    expect(plain.enrichment).toEqual({ fields: {} });
    // Absent values are omitted from the JSON, as on the item.
    const wire = JSON.parse(JSON.stringify(plain)).content;
    expect(wire).not.toHaveProperty('description');
    expect(wire).not.toHaveProperty('publishedAt');
  });
});

describe('withReadingFacts', () => {
  const text = Array.from({ length: 5 }, () => 'word '.repeat(100).trim()).join('\n\n');
  const single = (content: Record<string, unknown>) =>
    ({ id: 'itm_1', content: { id: 'cnt_1', type: 'article', ...content } }) as {
      id: string;
      content: Record<string, unknown>;
    };

  it('adds reading time and opening text, and drops the article unless asked for', () => {
    const item = withReadingFacts(single({ article: { text, coverage: 'complete' } }), false);
    expect(item.content.readMinutes).toBe(3);
    expect(item.content.preview).toBeTruthy();
    expect((item.content.preview as string).length).toBeLessThanOrEqual(PAGE_PREVIEW_LIMIT);
    expect(item.content).not.toHaveProperty('article');
    const kept = withReadingFacts(single({ article: { text, coverage: 'complete' } }), true);
    expect(kept.content).toHaveProperty('article');
    expect(kept.content.readMinutes).toBe(3);
  });

  it('gives opening text but no reading time for partial text, and nothing without text', () => {
    const partial = withReadingFacts(
      single({ article: { text: 'Short.', coverage: 'partial' } }),
      false
    );
    expect(partial.content.preview).toBe('Short.');
    expect(partial.content.readMinutes).toBeUndefined();
    const video = withReadingFacts(single({ type: 'video', summary: 'A summary.' }), false);
    expect(video.content).not.toHaveProperty('preview');
    expect(video.content).not.toHaveProperty('readMinutes');
  });
});
