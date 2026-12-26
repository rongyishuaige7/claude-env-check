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

test('output omits bypass lists, URL suffixes, raw errors and resolver addresses', async () => {
  const secret = 'sentinel';
  const deps = {
    ...local, env: { HTTPS_PROXY: 'http://alice:sentinel@127.0.0.1:7890/sentinel?k=sentinel',
      NO_PROXY: 'localhost,internal.sentinel,127.0.0.8' },
    execFile: async (cmd, args) => ({ stdout: args[0] === '--dns' ? 'nameserver[0] : 114.114.114.114'
      : 'ExceptionsList : <array> {\\n 0 : internal.sentinel\\n}' }),
    httpClient: async () => { throw new Error('TLS sentinel 192.0.2.1'); },
    readFile: async () => JSON.stringify({ env: { NO_PROXY: 'internal.sentinel',
      ANTHROPIC_BASE_URL: 'https://relay.invalid/sentinel?key=sentinel' } }),
  };
  for (const maskIp of [true, false]) {
    const report = await runEnvCheck({ maskIp }, deps);
    assert.ok(!JSON.stringify(report).includes(secret));
    assert.equal(JSON.stringify(report).includes('114.114.114.114'), !maskIp);
    assert.equal(report.checks.proxy.loopbackMissing, true);
    assert.ok(report.coverage.missing.includes('upstream'));
  }
});

test('local settings override flags and use the shell proxy priority without authorizing traffic', async () => {
  const calls = [];
  const report = await runEnvCheck({}, {
    ...local, env: { CLAUDE_CODE_USE_BEDROCK: '1', NODE_TLS_REJECT_UNAUTHORIZED: '0' },
    readFile: async () => JSON.stringify({ env: {
      CLAUDE_CODE_USE_BEDROCK: false, NODE_TLS_REJECT_UNAUTHORIZED: '1',
      ALL_PROXY: 'socks5://proxy.invalid:1080', HTTP_PROXY: 'http://proxy.invalid:80',
      ANTHROPIC_BASE_URL: 'http://[::1]:8787',
    } }),
    httpClient: async url => calls.push(url),
    probeLocalTcpPort: async () => true,
  });
  assert.deepEqual(calls, []);
  const code = report.checks.env.claudeCode;
  assert.equal(code.settingsProxy, 'socks5://proxy.invalid:1080');
  assert.equal(code.localGatewayReachable, true);
  assert.equal(code.tlsVerificationDisabled, false);
  assert.deepEqual(code.cloudProviderOverride, []);
  assert.ok(report.coverage.missing.includes('upstream'));
  assert.ok(report.coverage.missing.includes('settings_proxy'));
});

test('refused proxy stops retries, including endpoint and provider fallbacks', async () => {
  let calls = 0;
  const report = await runEnvCheck({}, { ...local, env,
    httpClient: async () => { calls++; throw new Error('ECONNREFUSED'); } });
  assert.equal(calls, 1);
  assert.equal(report.coverage.complete, false);
});

test('metadata is reused for the same resolver and exit only on the same route and run', async () => {
  const queries = [];
  const deps = { ...local, env,
    dnsResolveTxt: async () => [['ns', '192.0.2.1']],
    dnsLookup: async () => [{ address: '192.0.2.5', family: 4 }],
    httpClient: async (url, opts) => {
      if (opts.family === 6) throw new Error('ENETUNREACH');
      if (url === 'https://ipwho.is/192.0.2.1') {
        queries.push(opts.proxyUrl);
        return { statusCode: 200, body: '{"ip":"192.0.2.1","country_code":"US","connection":{"asn":7922}}' };
      }
      return trace;
    },
  };
  for (let i = 0; i < 2; i++) {
    const result = await runEnvCheck({ full: true }, deps);
    assert.equal(result.checks.dns.dnsEgress.countryCode, 'US');
  }
  assert.deepEqual(queries, [env.HTTPS_PROXY, env.HTTPS_PROXY]);
});

test('unknown resolver regions and failed IPv6 requests leave full checks incomplete', async () => {
  for (const mixed of [false, true]) {
    const report = await runEnvCheck({ full: true }, {
      ...local, env,
      execFile: async (cmd, args) => ({ stdout: args[0] === '--dns' ? 'nameserver[0] : 223.5.5.5' : '' }),
      dnsResolveTxt: async () => [['ns', '192.0.2.5']],
      dnsLookup: async () => [{ address: '198.18.0.2', family: 4 },
        ...(mixed ? [{ address: '192.0.2.2', family: 4 }] : [])],
      httpClient: async (url, opts) => {
        if (opts.family === 6) throw new Error('ETIMEDOUT');
        if (url.includes('192.0.2.5')) return { statusCode: 200, body: '{"country_code":"XX","country":"ZZ"}' };
        return trace;
      },
    });
    assert.equal(report.checks.dns.leakStatus, mixed ? 'domestic_resolver' : 'fakeip_domestic_underlying');
    assert.equal(report.checks.ipv6.code, 'ipv6_unverified');
    assert.deepEqual(report.coverage.missing, ['dns', 'ipv6']);
  }
});

test('direct CN reference exit stays fail and API CN trace is still probed when web lookups fail', async () => {
  // 1) --full direct mode with no proxy: claude.ai fails, ipwho.is returns CN -> egress.status must be fail (not warn)
  const directCn = await runEnvCheck({ full: true }, {
    ...local,
    dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
    dnsResolveTxt: async () => [],
    httpClient: async (url, opts) => {
      if (opts.family === 6) throw new Error('ENETUNREACH');
      if (url.startsWith('https://ipwho.is')) return { statusCode: 200, body: '{"success":true,"ip":"114.80.10.5","country_code":"CN"}' };
      return { statusCode: 503, body: '' };
    },
  });
  assert.equal(directCn.checks.egress.active.evidence, 'reference');
  assert.equal(directCn.checks.egress.status, 'fail');
  assert.equal(directCn.grade, 'high_risk');

  // 2) Web + all fallbacks return 503 (non-refused), api.anthropic.com returns CN -> must catch high_risk
  const apiOnlyCn = await runEnvCheck({}, {
    ...local,
    env: { HTTPS_PROXY: 'http://127.0.0.1:7890', NO_PROXY: 'localhost,127.0.0.1' },
    httpClient: async (url) => {
      if (url.includes('api.anthropic.com/cdn-cgi/trace')) return { statusCode: 200, body: 'ip=114.80.10.5\nloc=CN\n' };
      return { statusCode: 503, body: '' };
    },
  });
  assert.equal(apiOnlyCn.checks.egress.active.ok, false);
  assert.equal(apiOnlyCn.checks.egress.apiTrace.countryCode, 'CN');
  assert.equal(apiOnlyCn.checks.egress.status, 'fail');
  assert.equal(apiOnlyCn.grade, 'high_risk');
  assert.ok(apiOnlyCn.findings.some((f) => f.id === 'egress_unsupported_region'));
});

test('P0: default mode and default watch never send unproxied requests even with full or partial TUN; --tun opt-in probes IPv4-pinned only on full-default TUN', async () => {
  let routeTable = 'default 192.168.1.1 UGSc en0\n198.18/15 198.18.0.1 UGSc utun1024\n';
  const calls = [];
  const localDnsCalls = [];
  const deps = {
    ...local,
    execFile: async (cmd) => {
      if (cmd === 'netstat') return { stdout: routeTable };
      return { stdout: '' };
    },
    dnsLookup: async (h) => { localDnsCalls.push(h); return []; },
    dnsResolveTxt: async () => { localDnsCalls.push('TXT'); return []; },
    httpClient: async (url, opts = {}) => {
      calls.push({ url, proxyUrl: opts.proxyUrl ?? null, family: opts.family ?? null });
      if (url.includes('/cdn-cgi/trace')) return { statusCode: 200, body: 'ip=73.15.20.10\nloc=US\ncolo=SJC\n', timingMs: 120 };
      if (url.includes('ipwho.is/')) return { statusCode: 200, body: '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}', timingMs: 80 };
      return { statusCode: 403, body: '', timingMs: 90, tlsAuthorized: true };
    },
  };

  // 1) Partial Fake-IP-only TUN route: 0 requests in default mode, --tun mode, and default --watch
  const partialDefault = await runEnvCheck({}, deps);
  assert.equal(partialDefault.checks.proxy.tunActive, false);
  assert.equal(partialDefault.checks.egress.activeSource, 'unverified');
  assert.equal(calls.length, 0);

  const partialTun = await runEnvCheck({ tun: true }, deps);
  assert.equal(partialTun.mode, 'tun');
  assert.equal(partialTun.checks.egress.activeSource, 'unverified');
  assert.equal(calls.length, 0);

  const partialWatch = await runWatchMode({ count: 1, json: true }, deps);
  assert.deepEqual(partialWatch.events.map((e) => e.state), ['proxy_down']);
  assert.equal(calls.length, 0);

  // 2) Full default TUN route WITHOUT --tun: default mode & default watch still send 0 unproxied requests
  routeTable = 'default 198.18.0.1 UGSc utun1024\n';
  const fullTunDefault = await runEnvCheck({}, deps);
  assert.equal(fullTunDefault.mode, 'proxy');
  assert.equal(fullTunDefault.checks.proxy.tunActive, true);
  assert.equal(fullTunDefault.checks.egress.activeSource, 'unverified');
  assert.equal(calls.length, 0);

  const fullTunWatchDefault = await runWatchMode({ count: 1, json: true }, deps);
  assert.deepEqual(fullTunWatchDefault.events.map((e) => e.state), ['proxy_down']);
  assert.equal(calls.length, 0);

  // 3) Full default TUN route WITH explicit --tun: probes IPv4-pinned (family === 4) without IPv6/local DNS
  const report = await runEnvCheck({ tun: true }, deps);
  assert.equal(report.mode, 'tun');
  assert.equal(report.checks.egress.activeSource, 'tun_proxy');
  assert.equal(report.checks.egress.active.evidence, 'verified');
  assert.equal(report.checks.egress.direct, null);
  assert.equal(report.checks.proxy.status, 'pass');
  assert.equal(report.checks.dns.status, 'pass');
  assert.equal(report.checks.ipv6.skipped, true);
  assert.deepEqual(localDnsCalls, []);
  assert.ok(calls.length > 0 && calls.every((c) => c.proxyUrl === null && c.family === 4), `Every unproxied --tun call must pin family=4: ${JSON.stringify(calls)}`);
  assert.equal(report.score, 85);
  assert.deepEqual(report.scoreCap, { value: 85, reason: 'unverified' });
  assert.equal(report.coverage.complete, true);

  // 4) --watch --tun probes via TUN on tick 1 and stops with proxy_down if TUN drops on tick 2
  const watchCalls = [];
  const watch = await runWatchMode({ tun: true, count: 2, json: true }, {
    ...deps,
    httpClient: async (url, opts = {}) => {
      watchCalls.push({ url, family: opts.family ?? null });
      routeTable = 'default 192.168.1.1 UGSc en0\n';
      return deps.httpClient(url, opts);
    },
  });
  assert.deepEqual(watch.events.map((e) => e.state), ['ok', 'proxy_down']);
  assert.equal(watchCalls.length, 1);
  assert.equal(watchCalls[0].family, 4);

  // 5) --tun conflicts with --offline and --full
  await assert.rejects(runEnvCheck({ tun: true, offline: true }), /offline/);
  await assert.rejects(runEnvCheck({ tun: true, full: true }), /full/);
  await assert.rejects(runWatchMode({ tun: true, full: true }), /full/);
});

test('P1-1 & P1-2: full direct IPv4 failure caps at 85 and fails strict; reference-only secondary proxy cannot claim aligned; unscored runs return score=null', async () => {
  // 1) --full with healthy residential proxy, API, DNS & IPv6, but direct IPv4 times out
  const directTimeout = await runEnvCheck({ full: true }, {
    ...local,
    env: { HTTPS_PROXY: 'http://127.0.0.1:7890', NO_PROXY: 'localhost,127.0.0.1' },
    execFile: async (cmd, args) => {
      if (cmd === 'netstat') return { stdout: 'default 198.18.0.1 UGSc utun4\n' };
      if (cmd === 'scutil' && args?.[0] === '--dns') return { stdout: 'nameserver[0] : 1.1.1.1\n' };
      return { stdout: '' };
    },
    dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
    dnsResolveTxt: async () => [['ns', '1.1.1.1']],
    httpClient: async (url, opts = {}) => {
      if (opts.family === 6) throw new Error('ENETUNREACH');
      if (!opts.proxyUrl) throw new Error('ETIMEDOUT');
      if (url.includes('/cdn-cgi/trace')) return { statusCode: 200, body: 'ip=73.15.20.10\nloc=US\ncolo=SJC\n', timingMs: 80 };
      if (url.includes('ipwho.is/73.15.20.10')) return { statusCode: 200, body: '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}', timingMs: 60 };
      if (url.includes('ipwho.is/1.1.1.1')) return { statusCode: 200, body: '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"asn":13335,"org":"Cloudflare"}}', timingMs: 60 };
      return { statusCode: 403, body: '', timingMs: 90, tlsAuthorized: true };
    },
  });
  assert.equal(directTimeout.scored, true);
  assert.equal(directTimeout.coverage.complete, false);
  assert.ok(directTimeout.coverage.missing.includes('direct'), `Expected direct in missing: ${JSON.stringify(directTimeout.coverage.missing)}`);
  assert.equal(directTimeout.score, 85);
  assert.deepEqual(directTimeout.scoreCap, { value: 85, reason: 'unverified' });

  // 2) Dual proxy: ENV proxy verified (claude.ai), System proxy fails claude.ai and falls back to third-party ipwho.is reference
  const sysRefOnly = await runEnvCheck({}, {
    ...local,
    env: { HTTPS_PROXY: 'http://127.0.0.1:8000', NO_PROXY: 'localhost,127.0.0.1' },
    execFile: async (cmd) => {
      if (cmd === 'scutil') return { stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\nExcludeSimpleHostnames : 1\nExceptionsList : <array> {\n 0 : 127.0.0.1\n}\n' };
      if (cmd === 'netstat') return { stdout: 'default 198.18.0.1 UGSc utun4\n' };
      return { stdout: '' };
    },
    httpClient: async (url, opts = {}) => {
      if (opts.proxyUrl === 'http://127.0.0.1:7890') {
        if (url.includes('ipwho.is')) return { statusCode: 200, body: '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}' };
        return { statusCode: 503, body: '' };
      }
      if (url.includes('/cdn-cgi/trace')) return { statusCode: 200, body: 'ip=73.15.20.10\nloc=US\ncolo=SJC\n', timingMs: 80 };
      if (url.includes('ipwho.is/')) return { statusCode: 200, body: '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}', timingMs: 60 };
      return { statusCode: 403, body: '', timingMs: 90, tlsAuthorized: true };
    },
  });
  assert.equal(sysRefOnly.checks.egress.systemProxy.evidence, 'reference');
  assert.equal(sysRefOnly.checks.proxy.code, 'unverified');
  assert.equal(sysRefOnly.checks.proxy.status, 'info');
  assert.equal(sysRefOnly.coverage.complete, false);
  assert.ok(sysRefOnly.coverage.missing.includes('system_proxy'), `Expected system_proxy in missing: ${JSON.stringify(sysRefOnly.coverage.missing)}`);
  assert.equal(sysRefOnly.score, 85);

  // 3) Unscored runs (no proxy default & --offline) emit scored=false, score=null, grade=unscored
  const noProxy = await runEnvCheck({}, { ...local, httpClient: async () => { throw new Error('unexpected'); } });
  assert.equal(noProxy.scored, false);
  assert.equal(noProxy.score, null);
  assert.equal(noProxy.grade, 'unscored');
  assert.equal(noProxy.scoreCap, null);

  const offlineRisky = await runEnvCheck({ offline: true }, {
    ...local,
    env: { HTTPS_PROXY: 'http://127.0.0.1:7890', NO_PROXY: '*' },
    httpClient: async () => { throw new Error('unexpected'); },
  });
  assert.equal(offlineRisky.scored, false);
  assert.equal(offlineRisky.score, null);
  assert.equal(offlineRisky.grade, 'medium_risk');
  assert.ok(offlineRisky.findings.some((f) => f.id === 'no_proxy_bypass'));
});
