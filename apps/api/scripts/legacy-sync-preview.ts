/**
 * Walk the whole previous-app library through the sync's decision logic without writing.
 * Both production databases are read through the Cloudflare API with SELECT only; the
 * per-item list is private and goes to ignored .local-data/.
 */
import assert from 'node:assert/strict';
import { mkdir, writeFile } from 'node:fs/promises';
import { cloudflare, environments } from './cloudflare-control';
import { syncLegacy } from '../src/legacy-sync';
import type { LegacyCursor, LegacySyncResult } from '../src/legacy-sync';
import type { Env } from '../src/types';

const owner = 'user_31ejjz59G6mTX1SIyErOi0fwu4A';
const legacyDatabase = '82911dea-5a6b-411b-ab4b-4145cb0c191d';

function readOnly(databaseId: string) {
  const statement = (sql: string, params: unknown[] = []) => {
    assert.match(sql, /^\s*(SELECT|WITH)\b/i, 'The preview only reads');
    const rows = async () => {
      const [result] = await cloudflare<{ success: boolean; results: Record<string, unknown>[] }[]>(
        `d1/database/${databaseId}/query`,
        'POST',
        { sql, params }
      );
      assert.ok(result?.success);
      return result.results;
    };
    return {
      bind: (...args: unknown[]) => statement(sql, args),
      all: async () => ({ results: await rows() }),
      first: async (column?: string) => {
        const row = (await rows())[0];
        return row === undefined ? null : column ? (row[column] ?? null) : row;
      },
    };
  };
  return { prepare: (sql: string) => statement(sql) } as unknown as D1Database;
}

const env = {
  DB: readOnly(environments.production.databaseId),
  LEGACY_DB: readOnly(legacyDatabase),
  LEGACY_SYNC_OWNER: owner,
  LEGACY_SYNC_MODE: 'off',
} as unknown as Env;

const counts: Record<string, number> = {};
const details: Record<string, number> = {};
const changes: NonNullable<LegacySyncResult['changes']> = [];
let after: LegacyCursor = { updatedAt: '', id: '' };
let rows = 0;
for (;;) {
  const result = await syncLegacy(env, { dryRun: true, after, maxRows: 200 });
  assert.equal(result.mode, 'dry-run', result.reason);
  rows += result.rows ?? 0;
  for (const [action, count] of Object.entries(result.counts ?? {}))
    counts[action] = (counts[action] ?? 0) + count;
  for (const change of result.changes ?? []) {
    const key = `${change.action}: ${change.detail ?? ''}`;
    details[key] = (details[key] ?? 0) + 1;
    changes.push(change);
  }
  after = result.cursor!;
  if (result.caughtUp || !result.rows) break;
}
await mkdir('.local-data/legacy-sync', { mode: 0o700, recursive: true });
const file = `.local-data/legacy-sync/preview-${new Date().toISOString().replaceAll(':', '-')}.json`;
await writeFile(file, JSON.stringify({ rows, counts, cursor: after, changes }), { mode: 0o600 });
console.log(JSON.stringify({ rows, counts, details, cursor: after, privateDetail: file }, null, 2));
