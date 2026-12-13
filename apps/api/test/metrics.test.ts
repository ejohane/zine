import { describe, expect, it, vi } from 'vitest';
import { app } from '../src/index';
import { recordCron, recordJob, recordRequest } from '../src/metrics';
import type { Env } from '../src/types';

function capture() {
  const points: AnalyticsEngineDataPoint[] = [];
  const env = {
    RELEASE_SHA: 'abc123',
    METRICS: { writeDataPoint: (point: AnalyticsEngineDataPoint) => points.push(point) },
  } as unknown as Env;
  return { env, points };
}

describe('operational metrics', () => {
  it('writes one data point per request, job and cron run in the documented layout', () => {
    const { env, points } = capture();
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const log = vi.spyOn(console, 'log').mockImplementation(() => undefined);
    recordRequest(env, {
      route: 'GET /v1/items/:itemId',
      status: 200,
      ms: 12,
      source: 'app',
      requestId: 'req_1',
    });
    recordRequest(env, {
      route: 'POST /v1/saves',
      status: 503,
      ms: 40,
      source: 'mcp',
      requestId: 'req_2',
    });
    recordJob(env, {
      kind: 'enrich:understanding',
      status: 'failed',
      code: 'rate_limited',
      ms: 900,
      attempt: 3,
    });
    recordCron(env, { status: 'succeeded', ms: 1500 });
    expect(points).toEqual([
      {
        indexes: ['request'],
        blobs: ['GET /v1/items/:itemId', '2xx', 'app', 'abc123'],
        doubles: [12, 200],
      },
      {
        indexes: ['request'],
        blobs: ['POST /v1/saves', '5xx', 'mcp', 'abc123'],
        doubles: [40, 503],
      },
      {
        indexes: ['job'],
        blobs: ['enrich:understanding', 'failed', 'rate_limited', 'abc123'],
        doubles: [900, 3],
      },
      { indexes: ['cron'], blobs: ['cron', 'succeeded', '', 'abc123'], doubles: [1500, 0] },
    ]);
    // Only the failed request is logged; healthy fast ones are left to the invocation log.
    expect(warn).toHaveBeenCalledTimes(1);
    expect(JSON.parse(warn.mock.calls[0][0] as string)).toMatchObject({
      event: 'request_error',
      route: 'POST /v1/saves',
      status: 503,
    });
    expect(log).toHaveBeenCalledTimes(1);
    warn.mockRestore();
    log.mockRestore();
  });

  it('never fails the work when the dataset is missing or throws', () => {
    const throwing = {
      METRICS: {
        writeDataPoint: () => {
          throw new Error('unavailable');
        },
      },
    } as unknown as Env;
    expect(() =>
      recordRequest(throwing, {
        route: 'GET /health',
        status: 200,
        ms: 1,
        source: 'anonymous',
        requestId: 'r',
      })
    ).not.toThrow();
    expect(() =>
      recordCron({} as Env, { status: 'failed', ms: 1, code: 'database' })
    ).not.toThrow();
  });

  it('labels a request by its route template, not its path', async () => {
    const { env, points } = capture();
    const response = await app.request('/openapi.json', {}, env);
    expect(response.status).toBe(200);
    expect(points).toHaveLength(1);
    expect(points[0].blobs!.slice(0, 3)).toEqual(['GET /openapi.json', '2xx', 'anonymous']);
  });
});
