#!/usr/bin/env bun

import { readFile } from 'node:fs/promises';
import { XTimelineCaptureSchema } from '@zine/x-archive-schema';
import { fetchZinePeople, planListSync } from './people-list';
import { startReceiver } from './receiver';
import { resolveCollectionConfig, resolveCollectorSource } from './source-config';
import { uploadCapture } from './upload';

type Args = { _: string[]; [key: string]: string | boolean | string[] };

function parseArgs(argv: string[]): Args {
  const result: Args = { _: [] };
  for (let index = 0; index < argv.length; index++) {
    const value = argv[index]!;
    if (!value.startsWith('--')) {
      result._.push(value);
      continue;
    }
    const key = value.slice(2);
    const next = argv[index + 1];
    if (next && !next.startsWith('--')) {
      result[key] = next;
      index++;
    } else {
      result[key] = true;
    }
  }
  return result;
}

async function readInput(path: string | boolean | undefined): Promise<unknown> {
  const text = typeof path === 'string' ? await readFile(path, 'utf8') : await Bun.stdin.text();
  return JSON.parse(text) as unknown;
}

function usage(): never {
  console.error(`Usage:
  bun run --cwd apps/x-collector validate [--file capture.json]
  bun run --cwd apps/x-collector upload [--file capture.json] [--api-url URL] [--token TOKEN]
  bun run --cwd apps/x-collector receive [--count 500] [--source-type FOLLOWING|FAVORITES|LIST]
    [--source-id ID] [--source-name NAME] [--source-url URL]
    [--window-hours 24] [--safety-limit 5000]
    [--port 4319] [--api-url URL] [--token TOKEN]
  bun run --cwd apps/x-collector people-list [--members members.json]

Environment:
  ZINE_X_ARCHIVE_API_URL   defaults to https://x-archive-api.myzine.app
  ZINE_X_ARCHIVE_TOKEN     PAT with x-archive:write and preferably x-archive:read
  ZINE_API_BASE_URL        people-list only; defaults to https://api-next.myzine.app
  ZINE_API_TOKEN           people-list only; a Zine API token with library:read`);
  process.exit(2);
}

const args = parseArgs(Bun.argv.slice(2));
const command = args._[0];
if (!['validate', 'upload', 'receive', 'people-list'].includes(String(command))) usage();

try {
  if (command === 'people-list') {
    // The people followed in Zine with an X account, and (given the List's members as a JSON
    // array of usernames) whom to add and remove so the "Zine people" List matches.
    const token = process.env.ZINE_API_TOKEN;
    if (!token) throw new Error('ZINE_API_TOKEN is required');
    const people = await fetchZinePeople({
      apiUrl: process.env.ZINE_API_BASE_URL ?? 'https://api-next.myzine.app',
      token,
    });
    const members =
      typeof args.members === 'string' ? ((await readInput(args.members)) as string[]) : null;
    console.log(
      JSON.stringify(members ? { people, ...planListSync(people, members) } : { people }, null, 2)
    );
    process.exit(0);
  }
  if (command === 'receive') {
    const token =
      (typeof args.token === 'string' ? args.token : undefined) ?? process.env.ZINE_X_ARCHIVE_TOKEN;
    if (!token) throw new Error('ZINE_X_ARCHIVE_TOKEN or --token is required');
    const port = typeof args.port === 'string' ? Number.parseInt(args.port, 10) : 4319;
    const apiUrl =
      (typeof args['api-url'] === 'string' ? args['api-url'] : undefined) ??
      process.env.ZINE_X_ARCHIVE_API_URL ??
      'https://x-archive-api.myzine.app';
    const source = resolveCollectorSource({
      type: typeof args['source-type'] === 'string' ? args['source-type'] : undefined,
      id: typeof args['source-id'] === 'string' ? args['source-id'] : undefined,
      name: typeof args['source-name'] === 'string' ? args['source-name'] : undefined,
      url: typeof args['source-url'] === 'string' ? args['source-url'] : undefined,
    });
    const startedAt = new Date().toISOString();
    const collection = resolveCollectionConfig({
      source,
      count: typeof args.count === 'string' ? args.count : undefined,
      safetyLimit: typeof args['safety-limit'] === 'string' ? args['safety-limit'] : undefined,
      windowHours: typeof args['window-hours'] === 'string' ? args['window-hours'] : undefined,
      startedAt,
    });
    const receiver = startReceiver({
      requestedCount: collection.requestedCount,
      apiUrl,
      token,
      port,
      collectorVersion: 'browser-network-v4',
      source,
      startedAt,
      collectionPolicy: collection.collectionPolicy,
    });
    console.log(
      JSON.stringify({
        ready: true,
        receiverUrl: receiver.url,
        runId: receiver.runId,
        requestedCount: collection.requestedCount,
        collectionPolicy: collection.collectionPolicy,
        source,
      })
    );
    const result = await receiver.completed;
    console.log(JSON.stringify({ success: true, ...result }, null, 2));
    process.exit(0);
  }

  const raw = await readInput(typeof args.file === 'string' ? args.file : undefined);
  const capture = XTimelineCaptureSchema.parse(raw);
  if (command === 'validate') {
    console.log(
      JSON.stringify(
        {
          valid: true,
          runId: capture.runId,
          requestedCount: capture.requestedCount,
          collectedCount: capture.items.length,
          canonicalPosts: capture.posts.length,
          excludedAds: capture.excludedAds,
        },
        null,
        2
      )
    );
    process.exit(0);
  }

  const apiUrl =
    (typeof args['api-url'] === 'string' ? args['api-url'] : undefined) ??
    process.env.ZINE_X_ARCHIVE_API_URL ??
    'https://x-archive-api.myzine.app';
  const token =
    (typeof args.token === 'string' ? args.token : undefined) ?? process.env.ZINE_X_ARCHIVE_TOKEN;
  if (!token) throw new Error('ZINE_X_ARCHIVE_TOKEN or --token is required');
  const chunkSize =
    typeof args['chunk-size'] === 'string' ? Number.parseInt(args['chunk-size'], 10) : undefined;

  const result = await uploadCapture(capture, {
    apiUrl,
    token,
    chunkSize,
    verify: args['no-verify'] !== true,
  });
  console.log(JSON.stringify({ success: true, ...result }, null, 2));
} catch (error) {
  console.error(
    JSON.stringify(
      { success: false, error: error instanceof Error ? error.message : String(error) },
      null,
      2
    )
  );
  process.exit(1);
}
