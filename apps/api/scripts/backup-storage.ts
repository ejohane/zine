import assert from 'node:assert/strict';
import { chmod, readFile, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { quietCommand } from './quiet-command';
/** Under Wrangler's 300 MiB upload limit, with room to spare. */
export const PART_BYTES = 256 * 1024 * 1024;

export async function archiveBackup(directory: string) {
  assert.ok(directory.startsWith('.local-data/backups/') && !directory.includes('..'));
  const manifest = JSON.parse(await readFile(directory + '/manifest.json', 'utf8')) as {
    environment: string;
    startedAt: string;
    completedAt: string;
    counts: Record<string, number>;
    artifacts: unknown[];
    sqlSha256: string;
  };
  assert.ok(['production', 'staging'].includes(manifest.environment));
  const archive = directory + '.tar.gz';
  await quietCommand('tar', [
    '-czf',
    archive,
    '-C',
    directory,
    'database.sql',
    'database.sqlite',
    'snapshot-metadata.json',
    'manifest.json',
    'objects',
  ]);
  await chmod(archive, 0o600);
  const bytes = await readFile(archive),
    sha256 = createHash('sha256').update(bytes).digest('hex');
  const key =
    'backups/' +
    manifest.environment +
    '/' +
    manifest.startedAt.replace(/[:.]/g, '-') +
    '/' +
    sha256 +
    '.tar.gz';
  // Wrangler uploads at most 300 MiB per object, so a larger archive is stored as numbered parts
  // (`<key>.part000`, ...) that concatenate back to the archive. Each part is read back and
  // checked, and the whole archive's hash is checked against the parts joined again.
  const parts: { key: string; sha256: string; bytes: number }[] = [];
  const joined: Buffer[] = [];
  const count = Math.max(1, Math.ceil(bytes.length / PART_BYTES));
  for (let index = 0; index < count; index++) {
    const slice = bytes.subarray(index * PART_BYTES, (index + 1) * PART_BYTES);
    const partKey = count === 1 ? key : key + '.part' + String(index).padStart(3, '0');
    const file = count === 1 ? archive : archive + '.part' + String(index).padStart(3, '0');
    if (count > 1) {
      await writeFile(file, slice);
      await chmod(file, 0o600);
    }
    await quietCommand('bunx', [
      'wrangler@4.158.0',
      'r2',
      'object',
      'put',
      'zine-api-next-backups/' + partKey,
      '--remote',
      '--file',
      file,
    ]);
    const readback = file + '.readback';
    await quietCommand('bunx', [
      'wrangler@4.158.0',
      'r2',
      'object',
      'get',
      'zine-api-next-backups/' + partKey,
      '--remote',
      '--file',
      readback,
    ]);
    await chmod(readback, 0o600);
    const remote = await readFile(readback);
    const partSha256 = createHash('sha256').update(slice).digest('hex');
    assert.equal(
      createHash('sha256').update(remote).digest('hex'),
      partSha256,
      'Remote backup archive differs'
    );
    joined.push(remote);
    parts.push({ key: partKey, sha256: partSha256, bytes: slice.length });
  }
  assert.equal(
    createHash('sha256').update(Buffer.concat(joined)).digest('hex'),
    sha256,
    'Remote backup archive differs'
  );
  const report = {
    at: new Date().toISOString(),
    environment: manifest.environment,
    bucket: 'zine-api-next-backups',
    key,
    archiveSha256: sha256,
    remoteArchiveHashVerified: true,
    bytes: bytes.length,
    // Present only when the archive was split; concatenate in order to restore it.
    ...(parts.length > 1 ? { parts } : {}),
    items: manifest.counts.personal_items,
    referencedObjects: manifest.artifacts.length,
    snapshotSqlSha256: manifest.sqlSha256,
    retentionDays: 30,
    scope:
      'Private content-addressed R2 archive. No raw database, library text, credentials or object bodies are included in this public summary.',
  };
  await writeFile('evidence/backup-latest.json', JSON.stringify(report, null, 2) + '\n');
  return report;
}
