import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyResolvedIp, runDnsConnectivityCheck } from '../src/checks/dns-connectivity.mjs';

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
    { proxyUrl: null, timeoutMs: 1000 },
    {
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
    { proxyUrl: null, timeoutMs: 1000 },
    {
      dnsLookup: async () => [{ address: '127.0.0.1', family: 4 }],
      httpClient: async () => {
        throw new Error('ECONNREFUSED');
      },
    }
  );
  assert.equal(res.status, 'fail');
  assert.equal(res.hasHijack, true);
});

test('warns when RTT exceeds 800ms', async () => {
  const res = await runDnsConnectivityCheck(
    { proxyUrl: null, timeoutMs: 2000 },
    {
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      httpClient: async () => ({
        statusCode: 200,
        timingMs: 950,
        tlsAuthorized: true,
        body: '',
      }),
    }
  );
  assert.equal(res.status, 'warn');
  assert.equal(res.maxRttMs, 950);
});
