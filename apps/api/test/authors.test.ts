import { describe, expect, it } from 'vitest';
import { authorLine, jointAuthors, separatePeople } from '../src/authors';
import { creatorFacts, derivePeople, withJointAuthors } from '../src/people-derive';
import { parseFeed } from '../src/providers/feed';
import { extractWebDocument } from '../src/providers/web';

describe('several authors in one creator line', () => {
  it.each([
    ['Bradley Hope, Tom Wright', ['Bradley Hope', 'Tom Wright']],
    ['Ben Gilbert and David Rosenthal', ['Ben Gilbert', 'David Rosenthal']],
    ['By Jane Doe, John Q. Roe, and Ana de Armas', ['Jane Doe', 'John Q. Roe', 'Ana de Armas']],
    ['Jane Doe, PhD; Conan O’Brien, Jr.', ['Jane Doe', 'Conan O’Brien']],
    ['Zoë Schiffer & Łukasz Błoński et al.', []],
    ['Jane Doe, John Roe, et al.', ['Jane Doe', 'John Roe']],
    ['Ai Weiwei, Ludwig van Beethoven', ['Ai Weiwei', 'Ludwig van Beethoven']],
    [{ name: 'Jane Doe & John Roe', url: 'https://example.com' }, ['Jane Doe', 'John Roe']],
  ])('%j names %j', (line, names) => expect(jointAuthors(line)).toEqual(names));

  it.each([
    'Tom Wright',
    'by Sam Kriss,',
    'Andrew D. Huberman, Ph.D.',
    'Simon & Schuster',
    'Smith, John',
    'Hope, Bradley, Wright, Tom',
    'Amp, Inc.',
    'Rhett & Link',
    'Jane Doe, Senior Editor',
    'Jane Doe, The New York Times',
    'Jane Doe, New York',
    'Food and Wine Magazine',
    'Real Estate and Personal Finance',
    'All-In with Chamath, Jason, Sacks & Friedberg',
    'James StrykerFounder & CEO, DrawSolve | Ex-Apple',
    'Jane Doe, Jane Doe',
    '',
    undefined,
  ])('%j stays one creator', (line) => expect(jointAuthors(line)).toEqual([]));

  it('never takes an X account apart', () =>
    expect(jointAuthors('Jane Doe and John Roe', 'x')).toEqual([]));

  it('writes one line from authors stated apart, and leaves a single one as stated', () => {
    expect(authorLine(['Hope, Bradley', undefined, 'Tom Wright', 'tom wright'])).toBe(
      'Bradley Hope, Tom Wright'
    );
    expect(authorLine(['Smith, John'])).toBe('Smith, John');
    expect(authorLine([undefined, ' '])).toBeUndefined();
    expect(authorLine(['Bradley Hope, Tom Wright', 'Jane Doe'])).toBe(
      'Bradley Hope, Tom Wright, Jane Doe'
    );
    expect(authorLine(['Bradley Hope, Tom Wright', 'Tom Wright'])).toBe('Bradley Hope, Tom Wright');
    expect(authorLine(['Amp, Inc.', 'Jane Doe'])).toBe('Amp, Inc., Jane Doe');
  });

  it('gives a person entity that names two people as two', () =>
    expect(
      separatePeople([
        { name: 'Tom Wright and Bradley Hope', kind: 'Person' },
        { name: 'Goldman Sachs, Morgan Stanley', kind: 'company' },
      ])
    ).toEqual([
      { name: 'Tom Wright', kind: 'Person' },
      { name: 'Bradley Hope', kind: 'Person' },
      { name: 'Goldman Sachs, Morgan Stanley', kind: 'company' },
    ]));
});

describe('the people behind a joint creator', () => {
  const input = (name: string, over = {}) => ({
    name,
    platform: 'web',
    kind: 'publication' as const,
    url: null,
    image: null,
    total: 1,
    latestAt: '2026-12-23T00:00:00.000Z',
    following: false,
    samples: [],
    ...over,
  });
  const book = input('Bradley Hope, Tom Wright');

  it('are each a person, joined with what they make alone', () => {
    const solo = input('Tom Wright', { total: 2 });
    const people = derivePeople([
      { ...creatorFacts(book), resolution: withJointAuthors(book, null) },
      creatorFacts(solo),
    ]);
    expect(people.map((person) => person.name).sort()).toEqual(['Bradley Hope', 'Tom Wright']);
    const tom = people.find((person) => person.name === 'Tom Wright')!;
    expect(tom.total).toBe(3);
    expect(tom.makes).toEqual([
      { creator: 'Tom Wright', role: 'maker' },
      { creator: 'Bradley Hope, Tom Wright', role: 'maker' },
    ]);
  });

  it('are kept beside what the resolver says, unless it is a company', () => {
    const only = (kind: 'person' | 'publication' | 'company') => ({
      kind,
      people: [{ name: 'Thomas Q. Wright', role: 'owner' as const }],
    });
    expect(withJointAuthors(book, only('company'))).toEqual(only('company'));
    const named = withJointAuthors(book, {
      kind: 'person',
      people: [{ name: 'Tom J. Wright', role: 'owner' }],
    })!;
    expect(named.kind).toBe('other');
    expect(named.people.map((person) => person.name)).toEqual(['Tom J. Wright', 'Bradley Hope']);
    expect(withJointAuthors(input('Tom Wright'), only('person'))).toEqual(only('person'));
  });

  it('host a show credited to them', () => {
    const show = input('Ben Gilbert and David Rosenthal', { platform: 'spotify', kind: 'show' });
    expect(withJointAuthors(show, null)!.people).toEqual([
      { name: 'Ben Gilbert', role: 'host' },
      { name: 'David Rosenthal', role: 'host' },
    ]);
  });
});

describe('reading every author a source states', () => {
  const creator = (head: string) =>
    extractWebDocument({
      url: 'https://example.com/post',
      headers: new Headers({ 'content-type': 'text/html' }),
      text: `<html><head><title>Post</title>${head}</head><body><p>Hi</p></body></html>`,
    }).contributions.find((value) => value.field === 'creator')?.value;
  const article = (author: unknown) =>
    `<script type="application/ld+json">${JSON.stringify({ '@type': 'Article', author })}</script>`;
  const two = [{ name: 'Jane Doe' }, { name: 'John Roe' }];

  it('on a page', () => {
    expect(creator(article(two))).toBe('Jane Doe, John Roe');
    expect(creator(article(two[0]))).toBe('Jane Doe');
    expect(creator(`<meta name="author" content="Jane Doe">${article(two)}`)).toBe(
      'Jane Doe, John Roe'
    );
    expect(creator(`<meta name="author" content="Ann Other">${article(two)}`)).toBe('Ann Other');
    expect(
      creator(
        '<meta name="citation_author" content="Doe, Jane"><meta name="citation_author" content="Roe, John">'
      )
    ).toBe('Jane Doe, John Roe');
    expect(creator('<meta name="citation_author" content="Doe, Jane">')).toBe('Jane Doe');
  });

  it('in RSS, Atom and JSON feeds', () => {
    const first = (text: string) => parseFeed(text, 'https://example.com/feed').entries[0].creator;
    expect(
      first(
        `<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>T</title><item><title>A</title><link>https://example.com/a</link><dc:creator>Jane Doe</dc:creator><dc:creator>John Roe</dc:creator></item></channel></rss>`
      )
    ).toBe('Jane Doe, John Roe');
    expect(
      first(
        `<feed xmlns="http://www.w3.org/2005/Atom"><title>T</title><entry><id>a</id><title>A</title><link href="https://example.com/a"/><author><name>Jane Doe</name></author><author><name>John Roe</name></author></entry></feed>`
      )
    ).toBe('Jane Doe, John Roe');
    expect(
      first(
        JSON.stringify({
          version: 'https://jsonfeed.org/version/1.1',
          title: 'T',
          items: [{ id: 'a', url: 'https://example.com/a', authors: two }],
        })
      )
    ).toBe('Jane Doe, John Roe');
  });
});
