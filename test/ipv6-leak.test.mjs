import test from 'node:test';
import assert from 'node:assert/strict';
import { runIpv6LeakCheck } from '../src/checks/ipv6-leak.mjs';

test('passes when direct IPv6 is unreachable', async () => {
  const res = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      skipWifiSetting: true,
      networkInterfaces: () => ({ en0: [{ family: 'IPv4', address: '192.168.1.10', internal: false }] }),
      httpClient: async () => {
        throw new Error('ENETUNREACH');
      },
    }
  );
  assert.equal(res.status, 'pass');
  assert.equal(res.reachable, false);
});

test('fails when direct IPv6 leaks in unsupported region', async () => {
  const res = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      skipWifiSetting: true,
      networkInterfaces: () => ({
        en0: [{ family: 'IPv6', address: '240e:1234:5678::1', internal: false }],
      }),
      httpClient: async () => ({
        statusCode: 200,
        body: JSON.stringify({ ip: '240e:1234:5678::1', country_code: 'CN' }),
      }),
    }
  );
  assert.equal(res.status, 'fail');
  assert.equal(res.code, 'ipv6_unsupported_leak');
  assert.equal(res.hasLocalGlobalV6, true);
});

test('warns when direct IPv6 exits in a different supported region', async () => {
  const res = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      skipWifiSetting: true,
      networkInterfaces: () => ({}),
      httpClient: async () => ({
        statusCode: 200,
        body: JSON.stringify({ ip: '2001:4860:4860::8888', country_code: 'JP' }),
      }),
    }
  );
  assert.equal(res.status, 'warn');
  assert.equal(res.code, 'ipv6_region_split');
});

test('warns ipv6_local_enabled when unreachable but local NIC holds global CN IPv6 (boolean-only, zero leak)', async () => {
  const secretLocalV6 = '2408:8207:cafe:babe::1234';
  const res = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      skipWifiSetting: true,
      networkInterfaces: () => ({
        en0: [{ family: 'IPv6', address: secretLocalV6, internal: false }],
      }),
      httpClient: async () => {
        throw new Error('ETIMEDOUT');
      },
    }
  );
  assert.equal(res.status, 'warn');
  assert.equal(res.code, 'ipv6_local_enabled');
  assert.equal(res.hasLocalGlobalV6, true);
  assert.equal(res.hasCnGlobalV6, true);
  assert.ok(!JSON.stringify(res).includes(secretLocalV6));
});

test('warns ipv6_unknown_region when fallback returns reachable IPv6 with null countryCode, detects CERNET2, and short-circuits ENETUNREACH', async () => {
  const unknownRes = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      networkInterfaces: () => ({}),
      httpClient: async (url) => {
        if (url.includes('ipify.org')) {
          return { statusCode: 200, body: JSON.stringify({ ip: '240e:1234::99' }) };
        }
        throw new Error('ETIMEDOUT');
      },
    }
  );
  assert.equal(unknownRes.reachable, true);
  assert.equal(unknownRes.status, 'warn');
  assert.equal(unknownRes.code, 'ipv6_unknown_region');

  let calls = 0;
  const cernetRes = await runIpv6LeakCheck(
    { activeIpv4Egress: { countryCode: 'US' }, timeoutMs: 1000 },
    {
      networkInterfaces: () => ({
        en0: [{ family: 'IPv6', address: '2001:da8:1000::1', internal: false }],
      }),
      httpClient: async () => {
        calls += 1;
        const err = new Error('connect ENETUNREACH');
        err.code = 'ENETUNREACH';
        throw err;
      },
    }
  );
  assert.equal(calls, 1, 'ENETUNREACH must short-circuit remaining IPv6 providers');
  assert.equal(cernetRes.hasCnGlobalV6, true);
  assert.equal(cernetRes.code, 'ipv6_local_enabled');
});
