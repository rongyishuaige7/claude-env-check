import test from 'node:test';
import assert from 'node:assert/strict';
import { probeWatchTick, runWatchMode } from '../src/watch.mjs';

function toLocalClock(iso) {
  const d = new Date(iso);
  const pad2 = (n) => String(n).padStart(2, '0');
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
}

test('probeWatchTick classifies ok, leak, drift, and proxy unavailable states with IP masking', async () => {
  const fixedIso = '2026-12-17T08:00:00.000Z';
  const okTick = await probeWatchTick(
    { proxyUrl: 'http://proxy.invalid', maskIp: true },
    {
      now: () => new Date(fixedIso),
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 75,
        body: 'ip=73.15.20.44\nloc=US\ncolo=SJC\n',
      }),
    }
  );
  assert.equal(okTick.state, 'ok');
  assert.equal(okTick.ip, '73.15.*.*');
  assert.equal(okTick.clock, toLocalClock(fixedIso));

  const baseline = { rawIp: okTick.rawIp, countryCode: okTick.countryCode };

  const driftTick = await probeWatchTick(
    { proxyUrl: 'http://proxy.invalid', maskIp: true, baseline },
    {
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 80,
        body: 'ip=45.76.10.20\nloc=JP\ncolo=NRT\n',
      }),
    }
  );
  assert.equal(driftTick.state, 'drift');
  assert.equal(driftTick.ip, '45.76.*.*');

  const leakTick = await probeWatchTick(
    { proxyUrl: 'http://proxy.invalid', maskIp: true, baseline },
    {
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 30,
        body: 'ip=114.80.10.20\nloc=CN\ncolo=PVG\n',
      }),
    }
  );
  assert.equal(leakTick.state, 'leak');

  const failedTick = await probeWatchTick(
    { proxyUrl: 'http://proxy.invalid', maskIp: true, baseline },
    {
      httpClient: async () => {
        throw new Error('ECONNREFUSED');
      },
    }
  );
  assert.equal(failedTick.state, 'proxy_down');
});

test('runWatchMode emits formatted text lines and NDJSON events cleanly across --count ticks', async () => {
  const responses = [
    { statusCode: 200, timingMs: 60, body: 'ip=73.15.20.44\nloc=US\ncolo=SJC\n' },
    { statusCode: 200, timingMs: 90, body: 'ip=45.76.10.20\nloc=JP\ncolo=NRT\n' },
    { statusCode: 200, timingMs: 25, body: 'ip=114.80.10.20\nloc=CN\ncolo=PVG\n' },
    new Error('ETIMEDOUT'),
  ];

  const textLogs = [];
  let idx = 0;
  const textRes = await runWatchMode(
    { full: true, count: 4, intervalSec: 3, lang: 'zh', noColor: true, maskIp: true, json: false },
    {
      platform: 'darwin',
      env: {},
      execFile: async () => ({ stdout: '' }),
      sleep: async () => {},
      registerSignals: false,
      now: () => new Date('2026-12-17T08:00:05.000Z'),
      log: (line) => textLogs.push(line),
      httpClient: async () => {
        const next = responses[idx++];
        if (next instanceof Error) throw next;
        return next;
      },
    }
  );

  assert.equal(textRes.stats.ticks, 4);
  assert.equal(textRes.stats.ok, 1);
  assert.equal(textRes.stats.drifts, 1);
  assert.equal(textRes.stats.leaks, 1);
  assert.equal(textRes.stats.errors, 1);
  assert.ok(textLogs.some((l) => l.includes(toLocalClock('2026-12-17T08:00:05.000Z')) && l.includes('73.15.*.*')));
  assert.ok(!textLogs.join('\n').includes('73.15.20.44'));
  assert.ok(!textLogs.join('\n').includes('undefined'));

  const jsonLogs = [];
  idx = 0;
  await runWatchMode(
    { full: true, count: 2, intervalSec: 3, json: true, maskIp: true },
    {
      platform: 'darwin',
      env: {},
      execFile: async () => ({ stdout: '' }),
      sleep: async () => {},
      registerSignals: false,
      log: (line) => jsonLogs.push(line),
      httpClient: async () => {
        const next = responses[idx++];
        if (next instanceof Error) throw next;
        return next;
      },
    }
  );
  assert.equal(jsonLogs.length, 2);
  const parsed0 = JSON.parse(jsonLogs[0]);
  const parsed1 = JSON.parse(jsonLogs[1]);
  assert.equal(parsed0.state, 'ok');
  assert.equal(parsed0.ip, '73.15.*.*');
  assert.equal(parsed1.state, 'drift');
});

test('runWatchMode refreshes OS system proxy per tick so quitting proxy exposes direct CN leak instead of false BLOCKED', async () => {
  let scutilCalls = 0;
  const seenProxyUrls = [];
  const res = await runWatchMode(
    { full: true, count: 2, intervalSec: 1, json: true, maskIp: true },
    {
      platform: 'darwin',
      env: {},
      sleep: async () => {},
      registerSignals: false,
      log: () => {},
      execFile: async (cmd) => {
        if (cmd === 'scutil') {
          scutilCalls += 1;
          // Tick 1: System Proxy ON; Tick 2: proxy app quit -> System Proxy OFF!
          return {
            stdout: scutilCalls === 1
              ? 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n'
              : 'HTTPEnable : 0\n',
          };
        }
        return { stdout: '' };
      },
      httpClient: async (_url, opts) => {
        seenProxyUrls.push(opts.proxyUrl);
        if (opts.proxyUrl) {
          return { statusCode: 200, timingMs: 60, body: 'ip=73.15.20.44\nloc=US\ncolo=SJC\n' };
        }
        // Direct connection leaks CN IP!
        return { statusCode: 200, timingMs: 25, body: 'ip=114.80.10.20\nloc=CN\ncolo=PVG\n' };
      },
    }
  );

  assert.deepEqual(seenProxyUrls, ['http://127.0.0.1:7890', null]);
  assert.equal(res.stats.ok, 1);
  assert.equal(res.stats.leaks, 1);
  assert.equal(res.stats.errors, 0);
});
