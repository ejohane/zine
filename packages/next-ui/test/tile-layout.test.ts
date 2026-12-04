import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { tokens } from '@zine/next-design';

const css = readFileSync(new URL('../src/cards.css', import.meta.url), 'utf8');

/** The declarations of the first rule with exactly this selector. */
function rule(selector: string): string {
  const start = css.indexOf(`${selector} {`);
  if (start < 0) throw Error(`no rule for ${selector}`);
  return css.slice(start, css.indexOf('}', start));
}

const px = (declarations: string, property: string) => {
  const match = new RegExp(`${property}:\\s*([\\d.]+)px`).exec(declarations);
  if (!match) throw Error(`no ${property}`);
  return Number(match[1]);
};

/**
 * A tile keeps fixed room for each part (as the iOS rail tile, NextTileDesign): three title lines
 * however short the title, the creator row, one line of description whether or not there is one,
 * and the footer. Those parts must fit the tile's fixed height, or the footer is cut off.
 */
describe('the tile', () => {
  const tile = rule('.zn-card--tile');
  const text = rule('.zn-card--tile:not(.zn-card--post) .zn-card__text');

  test('reserves three title lines and one description line', () => {
    expect(tile).toContain('--zn-card-title-lines: 3;');
    expect(tile).toContain('--zn-card-title: 700 16px/19px');
    expect(tile).toContain('--zn-card-summary: 400 13px/17px');
    expect(text).toContain('--zn-tile-title: calc(var(--zn-card-title-lines) * 19px + 6px);');
    expect(text).toContain('--zn-tile-summary: calc(4px + 17px);');
    expect(text).toContain(
      'grid-template-rows: var(--zn-tile-title) var(--zn-card-avatar) var(--zn-tile-summary);'
    );
  });

  test('its parts fit its height, with the footer pinned to the bottom', () => {
    const width = tokens.size.cardNarrow;
    const stage = (width * 9) / 16;
    const gap = px(tile, '--zn-card-gap');
    const avatar = px(rule('.zn-card'), '--zn-card-avatar');
    const footer = px(rule('.zn-card'), '--zn-card-footer');
    const parts = stage + gap + (3 * 19 + 6) + avatar + (4 + 17) + footer;
    expect(parts).toBeLessThanOrEqual(tokens.size.cardTile);
    expect(tokens.size.cardTile - parts).toBeLessThan(8);
    expect(text).toContain('flex: none;');
    expect(rule('.zn-card__footer')).toContain('margin-top: auto;');
  });
});
