import test from 'node:test';
import assert from 'node:assert/strict';
import {
  classifyDnsServer,
  classifyResolvedIp,
  parseLinuxResolvConf,
  parseMacScutilDns,
  runDnsConnectivityCheck,
} from '../src/checks/dns-connectivity.mjs';

test('recognizes Clash Fake-IP 198.18.0.0/15 separately from DNS hijack', () => {
  assert.equal(classifyResolvedIp('198.18.0.15'), 'fake_ip');
  assert.equal(classifyResolvedIp('198.19.255.1'), 'fake_ip');
  assert.equal(classifyResolvedIp('127.0.0.1'), 'loopback');
  assert.equal(classifyResolvedIp('0.0.0.0'), 'unspecified');
  assert.equal(classifyResolvedIp('192.168.1.1'), 'private');
  assert.equal(classifyResolvedIp('160.79.104.10'), 'public');
});

test('passes with Clash Fake-IP and reachable TLS endpoints (even on HTTP 403 challenge)', async () => {
  const res = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async () => [{ address: '198.18.0.42', family: 4 }],
      httpClient: async () => ({
        statusCode: 403,
        timingMs: 110,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(res.status, 'pass');
  assert.equal(res.hasFakeIp, true);
  assert.equal(res.hasHijack, false);
});

test('fails on loopback DNS hijack', async () => {
  const res = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async () => [{ address: '127.0.0.1', family: 4 }],
      httpClient: async () => {
        throw new Error('ECONNREFUSED');
      },
    }
  );
  assert.equal(res.status, 'fail');
  assert.equal(res.hasHijack, true);
});

test('passes at 1400ms and warns only when RTT exceeds 2000ms', async () => {
  const normal = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, timeoutMs: 3000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 1400,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(normal.status, 'pass');

  const slow = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, timeoutMs: 3000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 2250,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(slow.status, 'warn');
  assert.equal(slow.maxRttMs, 2250);
});

test('parses OS DNS configs and classifies domestic public resolvers', () => {
  assert.equal(classifyDnsServer('114.114.114.114'), 'domestic_cn');
  assert.equal(classifyDnsServer('223.5.5.5'), 'domestic_cn');
  assert.equal(classifyDnsServer('198.18.0.2'), 'local_proxy');
  assert.equal(classifyDnsServer('1.1.1.1'), 'overseas_public');

  const macServers = parseMacScutilDns(`
resolver #1
  nameserver[0] : 114.114.114.114
  nameserver[1] : 8.8.8.8
resolver #2
  nameserver[0] : 114.114.114.114
`);
  assert.deepEqual(macServers, ['114.114.114.114', '8.8.8.8']);

  const linuxServers = parseLinuxResolvConf('# comment\nnameserver 223.5.5.5\nnameserver 1.1.1.1\n');
  assert.deepEqual(linuxServers, ['223.5.5.5', '1.1.1.1']);
});

test('does not suppress unsupported resolver evidence when both targets return Fake-IP', async () => {
  const leakRes = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, activeEgressCountry: 'US', timeoutMs: 1000 },
    {
      platform: 'darwin',
      execFile: async () => ({ stdout: 'nameserver[0] : 114.114.114.114\n' }),
      dnsResolveTxt: async () => [['ns', '112.25.12.139']],
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      httpClient: async (url) => {
        if (url.includes('ipwho.is/112.25.12.139')) {
          return { statusCode: 200, body: JSON.stringify({ success: true, ip: '112.25.12.139', country_code: 'CN' }) };
        }
        return { statusCode: 200, timingMs: 120, tlsAuthorized: true, body: '' };
      },
    }
  );
  assert.equal(leakRes.leakStatus, 'leak_unsupported');
  assert.equal(leakRes.status, 'fail');

  const safeFakeIp = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, activeEgressCountry: 'US', timeoutMs: 1000 },
    {
      platform: 'darwin',
      execFile: async () => ({ stdout: 'nameserver[0] : 114.114.114.114\n' }),
      dnsResolveTxt: async () => [['ns', '112.25.12.139']],
      dnsLookup: async () => [{ address: '198.18.0.10', family: 4 }],
      httpClient: async (url) => {
        if (url.includes('ipwho.is/112.25.12.139')) {
          return { statusCode: 200, body: JSON.stringify({ success: true, ip: '112.25.12.139', country_code: 'CN' }) };
        }
        return { statusCode: 200, timingMs: 90, tlsAuthorized: true, body: '' };
      },
    }
  );
  assert.equal(safeFakeIp.leakStatus, 'leak_unsupported');
  assert.equal(safeFakeIp.status, 'fail');
});

test('ignores macOS scoped DNS when global DNS exists and avoids false dns_hijack when explicit proxy succeeds', async () => {
  const macScoped = parseMacScutilDns(`
DNS configuration
resolver #1
  nameserver[0] : 198.18.0.2
DNS configuration (for scoped queries)
resolver #1
  nameserver[0] : 114.114.114.114
`);
  assert.deepEqual(macScoped, ['198.18.0.2']);

  // Pure HTTP proxy resolves DNS remotely; poisoned local ISP DNS must NOT trigger -25 dns_hijack if HTTPS via proxy works
  const proxied = await runDnsConnectivityCheck(
    { full: true, proxyUrl: 'http://127.0.0.1:7890', timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async () => [{ address: '127.0.0.1', family: 4 }],
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 120,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(proxied.status, 'pass');
  assert.equal(proxied.hasHijack, false);
  assert.equal(proxied.endpoints[0].localDnsPoisoned, true);
});

test('default proxy mode does not falsely penalize domestic OS DNS when Fake-IP lookup is skipped', async () => {
  const deps = {
    platform: 'darwin',
    execFile: async () => ({ stdout: 'nameserver[0] : 223.5.5.5\n' }),
    dnsLookup: async () => {
      throw new Error('local dnsLookup must not run in proxy mode');
    },
    dnsResolveTxt: async () => {
      throw new Error('local dnsResolveTxt must not run in proxy mode');
    },
    httpClient: async () => ({ statusCode: 403, timingMs: 180, tlsAuthorized: true, body: '' }),
  };

  // Explicit proxy in default proxy mode: no false domestic_resolver penalty
  const withProxy = await runDnsConnectivityCheck(
    { full: false, offline: false, proxyUrl: 'http://127.0.0.1:7890', timeoutMs: 1000 },
    deps
  );
  assert.equal(withProxy.leakStatus, 'unverified');
  assert.equal(withProxy.status, 'pass');
  assert.equal(withProxy.systemDns.hasDomesticCn, true);

  // TUN-only (no explicit proxy) in default proxy mode: stays info/unverified, not warn/domestic_resolver
  const noProxy = await runDnsConnectivityCheck(
    { full: false, offline: false, proxyUrl: null, timeoutMs: 1000 },
    deps
  );
  assert.equal(noProxy.leakStatus, 'unverified');
  assert.equal(noProxy.status, 'info');

  // Offline mode still warns about domestic OS DNS
  const offlineRes = await runDnsConnectivityCheck(
    { full: false, offline: true, proxyUrl: null, timeoutMs: 1000 },
    deps
  );
  assert.equal(offlineRes.leakStatus, 'domestic_resolver');
  assert.equal(offlineRes.status, 'warn');
});

test('full mode keeps leakStatus clean when Fake-IP + domestic OS DNS still resolves via verified matching US resolver', async () => {
  const res = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, activeEgressCountry: 'US', timeoutMs: 1000 },
    {
      platform: 'darwin',
      execFile: async () => ({ stdout: 'nameserver[0] : 223.5.5.5\n' }),
      dnsLookup: async () => [{ address: '198.18.0.10', family: 4 }],
      dnsResolveTxt: async () => [['ns', '1.1.1.1']],
      httpClient: async (url) => {
        if (url.includes('ipwho.is/1.1.1.1')) {
          return { statusCode: 200, body: '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"org":"Cloudflare"}}' };
        }
        return { statusCode: 403, timingMs: 110, tlsAuthorized: true, body: '' };
      },
    }
  );
  assert.equal(res.leakStatus, 'clean');
  assert.equal(res.status, 'pass');
});

test('v0.6.0 probes auxiliary Anthropic hosts, detects Fake-IP bypass and Stripe route split without double-penalizing primary failures or slow aux RTT', async () => {
  // 1) Primary healthy + Fake-IP, aux host bypassed Fake-IP + Stripe bypassed Fake-IP
  const splitRes = await runDnsConnectivityCheck(
    { full: true, proxyUrl: null, activeEgressCountry: 'US', timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      dnsLookup: async (host) => {
        if (host === 'assets-proxy.anthropic.com' || host === 'checkout.stripe.com') {
          return [{ address: '104.18.22.10', family: 4 }];
        }
        return [{ address: '198.18.0.42', family: 4 }];
      },
      httpClient: async (url) => ({
        statusCode: 200,
        timingMs: url.includes('claude.com') ? 2600 : 120,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(splitRes.status, 'warn');
  assert.equal(splitRes.maxRttMs, 120, 'Aux host >2000ms RTT must NOT inflate primary maxRttMs');
  assert.ok(splitRes.auxIssues.some((i) => i.host === 'assets-proxy.anthropic.com' && i.reason === 'fakeip_bypass'));
  assert.equal(splitRes.stripeCheck.split, true);

  // 2) Primary host unreachable must NOT emit auxIssues (no double penalty)
  const primFail = await runDnsConnectivityCheck(
    { full: false, proxyUrl: 'http://127.0.0.1:7890', timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      httpClient: async () => ({ statusCode: 503, timingMs: 80, tlsAuthorized: true, body: '' }),
    }
  );
  assert.equal(primFail.status, 'fail');
  assert.deepEqual(primFail.auxIssues, []);
  assert.equal(primFail.stripeCheck.split, false);

  // 3) Primary reachable + aux host returns 503 -> auxIssues records unreachable
  const auxFail = await runDnsConnectivityCheck(
    { full: false, proxyUrl: 'http://127.0.0.1:7890', timeoutMs: 1000 },
    {
      skipSystemDns: true,
      skipDnsEgress: true,
      httpClient: async (url) => ({
        statusCode: url.includes('console.anthropic.com') ? 503 : 403,
        timingMs: 100,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(auxFail.status, 'warn');
  assert.ok(auxFail.auxIssues.some((i) => i.host === 'console.anthropic.com' && i.reason === 'unreachable'));
});
