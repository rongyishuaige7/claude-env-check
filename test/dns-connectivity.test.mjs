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

test('detects real DNS leak without Fake-IP vs harmless Fake-IP underlying domestic DNS', async () => {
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
