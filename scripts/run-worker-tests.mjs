import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { setTimeout } from 'node:timers/promises';

// The pinned workerd runner can exhaust macOS loopback connections when all
// files start together. Sequential shards retain per-file runtime and storage
// isolation while running the same complete test selection.
const args = process.argv.slice(2);
const hasShard = args.some((arg) => arg === '--shard' || arg.startsWith('--shard='));
// ZINE_WORKER_TEST_SHARDS does the same for other small machines, where every file starting at once
// makes slow first imports time out.
const defaultShards = process.platform === 'darwin' ? 10 : 1;
const shardCount = hasShard ? 1 : Number(process.env.ZINE_WORKER_TEST_SHARDS) || defaultShards;
const root = fileURLToPath(new URL('../', import.meta.url));

for (let shard = 1; shard <= shardCount; shard += 1) {
  const shardArgs = shardCount > 1 ? [`--shard=${shard}/${shardCount}`] : [];
  const result = spawnSync('bun', ['run', '--cwd', 'apps/worker', 'test:run', ...args, ...shardArgs], {
    cwd: root,
    stdio: 'inherit',
  });
  if (result.error) {
    console.error(result.error.message);
    process.exit(1);
  }
  if (result.status !== 0) process.exit(result.status ?? 1);
  // Allow macOS TIME_WAIT sockets to drain before opening the next batch.
  if (shard < shardCount && process.platform === 'darwin') await setTimeout(20_000);
}
