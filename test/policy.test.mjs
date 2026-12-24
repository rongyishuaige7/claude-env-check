import test from 'node:test';
import assert from 'node:assert/strict';
import { runEnvCheck, runWatchMode } from '../src/index.mjs';
import { runDnsConnectivityCheck } from '../src/checks/dns-connectivity.mjs';

const local = {
  platform: 'darwin', homeDir: '/nonexistent', env: {},
  networkInterfaces: () => ({}),
  readFile: async () => '{}',
  execFile: async () => ({ stdout: '' }),
  registerSignals: false, sleep: async () => {}, log: () => {},
};
const env = { HTTPS_PROXY: 'http://proxy.invalid:8000', NO_PROXY: '*' };
const system = 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n';
const trace = { statusCode: 200, body: 'ip=192.0.2.1\nloc=US\n' };

test('default mode never probes direct, local TXT, or target DNS, even with NO_PROXY=*', async () => {
  const calls = [];
  const unexpected = async () => { calls.push(null); return []; };
  const deps = { ...local, dnsLookup: unexpected, dnsResolveTxt: unexpected,
    httpClient: async (url, opts) => { calls.push(opts.proxyUrl); return trace; } };
  for (const opts of [{}, { offline: true }]) {
    const result = await runEnvCheck(opts, deps);
    assert.equal(result.coverage.complete, false);
    assert.equal(result.checks.dns.leakStatus, 'unverified');
    assert.deepEqual(calls, []);
  }
  const result = await runEnvCheck({}, { ...deps, env });
  assert.ok(calls.length > 0 && calls.every(p => p === env.HTTPS_PROXY));
  assert.equal(result.checks.proxy.code, 'no_proxy_bypass');
  assert.equal(result.checks.egress.direct, null);
  assert.equal(result.checks.ipv6.skipped, true);
  await assert.rejects(runEnvCheck({ full: true, offline: true }), /offline/);
  await assert.rejects(runWatchMode({ offline: true }), /offline/);
});

test('watch stops sending requests after losing the OS proxy, and never treats failures as protection', async () => {
  let proxy = system;
  const replies = [trace, ...[403, 429, 503].map(statusCode => ({ statusCode })),
    { statusCode: 200, body: 'ip=bad\nloc=US' }, { statusCode: 200, body: 'ip=192.0.2.2\nloc=XX' },
    new Error('TLS 192.0.2.3'), new Error('ETIMEDOUT')];
  const result = await runWatchMode({ count: 9, json: true }, {
    ...local, execFile: async () => ({ stdout: proxy }),
    httpClient: async () => {
      const next = replies.shift();
      if (!replies.length) proxy = '';
      if (next instanceof Error) throw next;
      return next;
    },
  });
  assert.deepEqual(result.events.map(e => e.state), ['ok', 'http_error', 'http_error', 'http_error',
    'unknown', 'unknown', 'unknown', 'timeout', 'proxy_down']);
  assert.equal(result.stats.errors, 8);
  assert.ok(!JSON.stringify(result).includes('192.0.2.3'));
});

test('system proxy failure and unsupported secondary exit cannot be hidden by ENV', async () => {
  for (const failure of ['system', 'both', 'unsupported']) {
    const result = await runEnvCheck({}, { ...local, env: { HTTPS_PROXY: env.HTTPS_PROXY },
      execFile: async () => ({ stdout: system }),
      httpClient: async (url, opts) => {
        if (failure === 'both' || opts.proxyUrl !== env.HTTPS_PROXY) {
          if (failure === 'unsupported') return { statusCode: 200, body: 'ip=192.0.2.3\nloc=CN' };
          throw new Error('ECONNREFUSED');
        }
        return trace;
      } });
    if (failure === 'unsupported') assert.equal(result.grade, 'high_risk');
    else {
      assert.equal(result.coverage.complete, false);
      assert.equal(result.checks.proxy.code, failure === 'both' ? 'both_proxies_unreachable' : 'system_proxy_unreachable');
    }
  }
});

test('third party fallback and HTTP 503 cannot verify the actual web or API path', async () => {
  const report = await runEnvCheck({}, { ...local, env, httpClient: async url => {
    if (url.startsWith('https://ipwho.is')) return { statusCode: 200, body: '{"ip":"192.0.2.1","country_code":"US"}' };
    if (url.includes('api.anthropic.com/cdn')) return { statusCode: 200, body: 'ip=192.0.2.2\nloc=JP' };
    return { statusCode: 503 };
  } });
  assert.equal(report.checks.egress.active.evidence, 'reference');
  assert.equal(report.checks.egress.webApiSplit.code, 'unavailable');
  assert.deepEqual(report.coverage.missing, ['web_trace', 'connectivity']);
});

test('full DNS check bounds lookups and retains unsupported resolver evidence with partial Fake-IP', async () => {
  const result = await runDnsConnectivityCheck({ full: true, timeoutMs: 50 }, { ...local,
    dnsLookup: async host => host === 'claude.ai' ? [{ address: '198.18.0.2', family: 4 }] : new Promise(() => {}),
    dnsResolveTxt: async () => [['ns', '192.0.2.5']],
    httpClient: async () => ({ statusCode: 200, body: '{"country_code":"CN"}' }),
  });
  assert.equal(result.endpoints[1].dnsError, 'timeout');
  assert.equal(result.leakStatus, 'leak_unsupported');
});
