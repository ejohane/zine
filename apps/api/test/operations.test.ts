import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { runtimeHarness } from '../scripts/runtime-harness';
import { checkOperations, listAlerts } from '../src/operations';
import { scheduled } from '../src/jobs';
import { eraseAccountData } from '../src/portability';
import { now, ownerGeneration, stmt } from '../src/lib';
import type { Env } from '../src/types';

describe('owner operations and durable alert lifecycle', () => {
  let runtime: Awaited<ReturnType<typeof runtimeHarness>>, env: Env;
  beforeAll(async () => {
    runtime = await runtimeHarness();
    env = {
      DB: runtime.db,
      ARTIFACTS: await runtime.mf.getR2Bucket('ARTIFACTS'),
      JOBS: await runtime.mf.getQueueProducer('JOBS'),
      ENVIRONMENT: 'verification',
    } as Env;
  });
  afterAll(async () => runtime?.close());
  async function call(token: string, path: string, method = 'GET', body?: unknown) {
    const response = await runtime.mf.dispatchFetch('http://localhost/v1' + path, {
      method,
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: response.status, body: JSON.parse(await response.text()) };
  }
  it('detects failures, resolves after recovery, deduplicates repeats and isolates owners', async () => {
    const owner = 'ops-fixture',
      timestamp = now();
    await stmt(
      env.DB,
      `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES('ops-failed',?,'sync','{}','failed',?,?,?)`,
      owner,
      timestamp,
      timestamp,
      timestamp
    ).run();
    const first = await checkOperations(env, owner);
    expect(first.status.conditions.jobs_failed).toBe(true);
    expect(first.status.conditions.cron_stale).toBe(true);
    await checkOperations(env, owner);
    expect((await listAlerts(env, owner)).every((alert) => alert.occurrences === 1)).toBe(true);
    expect(await listAlerts(env, 'ops-other')).toEqual([]);
    await stmt(env.DB, "UPDATE jobs SET status='cancelled' WHERE id='ops-failed'").run();
    await scheduled({} as ScheduledController, env);
    await checkOperations(env, owner);
    const recovered = await listAlerts(env, owner);
    expect(recovered).toHaveLength(2);
    expect(recovered.every((alert) => alert.status === 'resolved' && alert.resolvedAt)).toBe(true);
    await stmt(env.DB, "UPDATE jobs SET status='failed' WHERE id='ops-failed'").run();
    const reopened = await checkOperations(env, owner);
    expect(reopened.alerts.find((alert) => alert.code === 'jobs_failed')).toMatchObject({
      status: 'open',
      occurrences: 2,
      resolvedAt: null,
    });
  });
  it('excludes intentional future work from a stalled backlog and recognizes expired leases', async () => {
    const owner = 'ops-backlog',
      old = '2020-01-01T00:00:00.000Z',
      future = '2030-01-01T00:00:00.000Z';
    await stmt(
      env.DB,
      `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES('ops-future',?,'sync','{}','pending',?,?,?)`,
      owner,
      future,
      old,
      old
    ).run();
    expect((await checkOperations(env, owner)).status.conditions.queue_stalled).toBe(false);
    await stmt(
      env.DB,
      "UPDATE jobs SET status='running',lease_until=? WHERE id='ops-future'",
      old
    ).run();
    expect((await checkOperations(env, owner)).status.conditions.queue_stalled).toBe(true);
  });
  it('enforces read/manage scopes and returns only the authenticated owner aggregates', async () => {
    const session = await runtime.token('ops-fixture');
    const read = await call(session, '/tokens', 'POST', {
      name: 'Ops observer',
      scopes: ['ops:read'],
    });
    expect((await call(read.body.token, '/ops/status')).body.jobs.failed).toBe(1);
    expect((await call(read.body.token, '/ops/usage')).status).toBe(200);
    const pictures = await call(read.body.token, '/ops/people-pictures');
    expect(pictures.status).toBe(200);
    expect(pictures.body).toMatchObject({
      handles: expect.any(Number),
      source: 'unavatar',
      dailyCap: 22,
      errors: [],
    });
    expect((await call(read.body.token, '/ops/check', 'POST')).status).toBe(403);
    const otherSession = await runtime.token('ops-unrelated');
    expect((await call(otherSession, '/ops/status')).body.jobs.failed).toBe(0);
    const manager = await call(session, '/tokens', 'POST', {
      name: 'Ops check',
      scopes: ['ops:manage'],
    });
    expect((await call(manager.body.token, '/ops/check', 'POST')).status).toBe(200);
  });
  it('alerts on jobs that failed in the last day and only counts older ones', async () => {
    const owner = 'ops-history',
      timestamp = now(),
      old = new Date(Date.now() - 3 * 86_400_000).toISOString();
    for (const [id, at] of [
      ['ops-history-1', old],
      ['ops-history-2', old],
    ])
      await stmt(
        env.DB,
        `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES(?,?,'sync','{}','failed',?,?,?)`,
        id,
        owner,
        at,
        at,
        at
      ).run();
    const history = await checkOperations(env, owner);
    expect(history.status.conditions.jobs_failed).toBe(false);
    expect(history.status.jobs).toMatchObject({ failed: 0, failedTotal: 2 });
    expect(history.alerts.find((alert) => alert.code === 'jobs_failed')).toBeUndefined();
    await stmt(
      env.DB,
      `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES('ops-history-3',?,'sync','{}','failed',?,?,?)`,
      owner,
      timestamp,
      timestamp,
      timestamp
    ).run();
    const recent = await checkOperations(env, owner);
    expect(recent.status.conditions.jobs_failed).toBe(true);
    expect(recent.status.jobs).toMatchObject({ failed: 1, failedTotal: 3 });
  });
  it('erases alert state and fences a check captured before erasure', async () => {
    const owner = 'ops-erasure';
    await checkOperations(env, owner);
    const epoch = await ownerGeneration(env, owner);
    await eraseAccountData(env, owner);
    await expect(
      checkOperations({ ...env, OPERATION_EPOCH: { owner, generation: epoch } }, owner)
    ).rejects.toMatchObject({ code: 'account_data_erased' });
    expect(await listAlerts(env, owner)).toEqual([]);
  });
  it('checks every owner of jobs or subscriptions and expires old events on a scheduled run', async () => {
    const timestamp = now(),
      old = '2020-01-01T00:00:00.000Z';
    for (const [id, owner] of [
      ['scan-1', 'scan-a'],
      ['scan-2', 'scan-a'],
      ['scan-3', 'scan-b'],
    ])
      await stmt(
        env.DB,
        `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES(?,?,'sync','{}','failed',?,?,?)`,
        id,
        owner,
        timestamp,
        timestamp,
        timestamp
      ).run();
    for (const [id, at] of [
      ['scan-old-1', old],
      ['scan-old-2', old],
      ['scan-new', timestamp],
    ])
      await stmt(
        env.DB,
        "INSERT INTO service_events(id,owner_id,type,subject_id,data_json,occurred_at) VALUES(?,'scan-a','item.updated','x','{}',?)",
        id,
        at
      ).run();
    const lastExpired = await stmt(
      env.DB,
      "SELECT sequence FROM service_events WHERE id='scan-old-2'"
    ).first<number>('sequence');
    await scheduled({} as ScheduledController, env);
    for (const owner of ['scan-a', 'scan-b'])
      expect(
        (await listAlerts(env, owner)).find((alert) => alert.code === 'jobs_failed')
      ).toMatchObject({ status: 'open' });
    expect(
      (
        await stmt(env.DB, "SELECT id FROM service_events WHERE id LIKE 'scan-%'").all<{
          id: string;
        }>()
      ).results
    ).toEqual([{ id: 'scan-new' }]);
    expect(
      await stmt(
        env.DB,
        "SELECT min_sequence FROM event_retention WHERE owner_id='scan-a'"
      ).first<number>('min_sequence')
    ).toBe(lastExpired);
  });
  it('keeps the scheduler queries off full scans of jobs history and events', async () => {
    const plan = async (sql: string) =>
      (await env.DB.prepare('EXPLAIN QUERY PLAN ' + sql).all<{ detail: string }>()).results
        .map((row) => row.detail)
        .join('\n');
    expect(
      await plan(
        "SELECT owner_id,MAX(sequence) FROM service_events INDEXED BY service_events_retention WHERE occurred_at<'2026' GROUP BY owner_id"
      )
    ).toContain('SEARCH service_events USING INDEX service_events_retention');
    expect(
      await plan(
        'SELECT r.item_id FROM index_requests r JOIN personal_items p ON p.id=r.item_id WHERE r.requested_revision>r.indexed_revision LIMIT 100'
      )
    ).toContain('index_requests_dirty');
    expect(
      await plan(
        'SELECT r.item_id FROM understanding_requests r JOIN personal_items p ON p.id=r.item_id WHERE r.requested_revision>r.processed_revision LIMIT 30'
      )
    ).toContain('understanding_requests_dirty');
    // The status check reads only unfinished jobs, from the index alone.
    expect(
      await plan(
        "SELECT SUM(status='failed'),MIN(CASE WHEN status='pending' THEN available_at END),SUM(lease_until<'2026') FROM jobs INDEXED BY jobs_unfinished WHERE owner_id='o' AND status IN ('pending','running','failed')"
      )
    ).toContain('SEARCH jobs USING COVERING INDEX jobs_unfinished (owner_id=? AND status=?)');
  });
});
