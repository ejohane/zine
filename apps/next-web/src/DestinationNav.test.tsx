import { describe, expect, test } from 'bun:test';
import { renderToStaticMarkup } from 'react-dom/server';
import { DestinationNav } from './DestinationNav';

describe('tab bar', () => {
  test('lists the iPhone tabs in order, with Search in its own circle', () => {
    const markup = renderToStaticMarkup(<DestinationNav current="Home" choose={() => {}} />);
    const labels = [...markup.matchAll(/aria-label="([A-Za-z]+)"/g)].map((match) => match[1]);
    expect(labels).toEqual(['Destinations', 'Home', 'Library', 'People', 'Inbox', 'Search']);
    expect(markup).toContain('class="tab-bar__search"');
  });

  test('marks the current tab', () => {
    const markup = renderToStaticMarkup(<DestinationNav current="People" choose={() => {}} />);
    expect(markup).toMatch(/aria-label="People" aria-current="page"/);
    expect(markup.match(/aria-current/g)).toHaveLength(1);
  });
});
