import test from 'node:test';
import assert from 'node:assert/strict';
import { runEnvCheck } from '../src/index.mjs';

test('full mocked pipeline: masks IP by default and separates Fake-IP from route evidence', async () => {
  const report = await runEnvCheck(
    { full: true, timeoutMs: 1000 },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {},
      intlResolved: { timeZone: 'Asia/Shanghai', locale: 'zh-CN' },
      execFile: async () => ({
        stdout: 'HTTPEnable : 0\n',
      }),
      networkInterfaces: () => ({}),
      dnsLookup: async () => [{ address: '198.18.0.11', family: 4 }],
      dnsResolveTxt: async () => [],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url, opts) => {
        if (url.includes('ipwho.is')) {
          return {
            statusCode: 200,
            timingMs: 80,
            body: JSON.stringify({
              success: true,
              ip: '73.15.44.88',
              country_code: 'US',
              country: 'United States',
              city: 'San Jose',
              connection: { asn: 7922, org: 'Comcast Cable', isp: 'Comcast' },
              timezone: { id: 'America/Los_Angeles' },
            }),
          };
        }
        if (opts.family === 6) {
          throw new Error('ENETUNREACH');
        }
        return { statusCode: 403, timingMs: 120, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.equal(report.score, 85);
  assert.deepEqual(report.scoreCap, { value: 85, reason: 'unverified' });
  assert.equal(report.grade, 'low_risk');
  assert.equal(report.masked, true);
  assert.equal(report.checks.egress.activeSource, 'direct');
  assert.equal(report.checks.egress.active.ip, '73.15.*.*');
  assert.ok(!JSON.stringify(report).includes('73.15.44.88'));
});

test('full mocked pipeline: --show-ip (maskIp: false) returns full IP', async () => {
  const report = await runEnvCheck(
    { full: true, maskIp: false, timeoutMs: 1000 },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {
        HTTPS_PROXY: 'http://alice:secretpass@127.0.0.1:7890',
      },
      intlResolved: { timeZone: 'Asia/Shanghai', locale: 'zh-CN' },
      execFile: async () => ({
        stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n',
      }),
      networkInterfaces: () => ({}),
      dnsLookup: async () => [{ address: '198.18.0.11', family: 4 }],
      dnsResolveTxt: async () => [],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url, opts) => {
        if (url.includes('ipwho.is')) {
          return {
            statusCode: 200,
            timingMs: 80,
            body: JSON.stringify({
              success: true,
              ip: '73.15.44.88',
              country_code: 'US',
              connection: { asn: 7922, org: 'Comcast Cable' },
            }),
          };
        }
        if (opts.family === 6) throw new Error('ENETUNREACH');
        return { statusCode: 403, timingMs: 120, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.equal(report.masked, false);
  assert.equal(report.checks.egress.active.ip, '73.15.44.88');
  assert.ok(!JSON.stringify(report).includes('secretpass'));
});

test('full mocked pipeline: claude.ai trace + ipwho.is enrichment + api.anthropic.com split', async () => {
  const report = await runEnvCheck(
    { full: true, timeoutMs: 1000 },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {},
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      execFile: async () => ({ stdout: 'HTTPEnable : 0\n' }),
      networkInterfaces: () => ({}),
      dnsLookup: async () => [{ address: '198.18.0.5', family: 4 }],
      dnsResolveTxt: async () => [],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url, opts) => {
        if (url === 'https://claude.ai/cdn-cgi/trace' && opts.family !== 6) {
          return {
            statusCode: 200,
            timingMs: 65,
            body: 'h=claude.ai\nip=170.100.192.113\ncolo=EWR\nloc=US\nwarp=off\n',
          };
        }
        if (url === 'https://ipwho.is/170.100.192.113') {
          return {
            statusCode: 200,
            timingMs: 40,
            body: JSON.stringify({
              success: true,
              ip: '170.100.192.113',
              country_code: 'US',
              connection: { asn: 33659, org: 'Example Residential ISP', isp: 'Example Residential ISP' },
            }),
          };
        }
        if (url === 'https://api.anthropic.com/cdn-cgi/trace') {
          return {
            statusCode: 200,
            timingMs: 70,
            body: 'h=api.anthropic.com\nip=114.80.10.20\ncolo=SHA\nloc=CN\nwarp=off\n',
          };
        }
        if (opts.family === 6) throw new Error('ENETUNREACH');
        return { statusCode: 403, timingMs: 110, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.equal(report.checks.egress.activeSource, 'direct');
  assert.equal(report.checks.egress.active.provider, 'claude.ai-trace');
  assert.equal(report.checks.egress.active.colo, 'EWR');
  assert.equal(report.checks.egress.active.ip, '170.100.*.*');
  assert.equal(report.checks.egress.webApiSplit.code, 'region_split');
  assert.equal(report.score, 30);
  assert.ok(report.findings.some((f) => f.id === 'anthropic_web_api_region_split'));
});

test('full mocked pipeline: proxy split + IPv6 leak triggers high_risk', async () => {
  const report = await runEnvCheck(
    { full: true, timeoutMs: 1000 },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {},
      intlResolved: { timeZone: 'Asia/Shanghai', locale: 'zh-CN' },
      execFile: async () => ({
        stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n',
      }),
      networkInterfaces: () => ({
        en0: [{ family: 'IPv6', address: '240e:1234:5678::1', internal: false }],
      }),
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      dnsResolveTxt: async () => [],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url, opts) => {
        if (url.includes('ipwho.is') && opts.proxyUrl) {
          return {
            statusCode: 200,
            timingMs: 90,
            body: JSON.stringify({
              success: true,
              ip: '45.76.10.20',
              country_code: 'JP',
              connection: { asn: 20473, org: 'The Constant Company (Vultr)' },
            }),
          };
        }
        if (url.includes('ipwho.is') && !opts.proxyUrl) {
          return {
            statusCode: 200,
            timingMs: 40,
            body: JSON.stringify({
              success: true,
              ip: '114.80.10.20',
              country_code: 'CN',
              connection: { asn: 4134, org: 'ChinaNet' },
            }),
          };
        }
        if (opts.family === 6) {
          return {
            statusCode: 200,
            timingMs: 55,
            body: JSON.stringify({ ip: '240e:1234:5678::1', country_code: 'CN' }),
          };
        }
        return { statusCode: 200, timingMs: 140, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.equal(report.grade, 'high_risk');
  assert.ok(report.score < 60);
  assert.equal(report.checks.proxy.code, 'system_on_env_empty_split');
  assert.equal(report.checks.ipv6.code, 'ipv6_unsupported_leak');
});

test('offline mode skips external network calls cleanly', async () => {
  let httpCalled = false;
  const report = await runEnvCheck(
    { offline: true },
    {
      platform: 'linux',
      homeDir: '/nonexistent',
      env: {},
      execFile: async () => {
        throw new Error('no gsettings');
      },
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async () => {
        httpCalled = true;
        throw new Error('Must not call network in offline mode');
      },
    }
  );
  assert.equal(httpCalled, false);
  assert.equal(report.offline, true);
  assert.equal(report.scored, false);
  assert.equal(report.score, null);
  assert.equal(report.grade, 'unscored');
});

test('full mocked pipeline: detects route TUN interface and masks DNS leak resolver IP', async () => {
  const report = await runEnvCheck(
    { full: true, maskIp: true },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {},
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      execFile: async (cmd) => {
        if (cmd === 'scutil') return { stdout: 'nameserver[0] : 114.114.114.114\n' };
        if (cmd === 'netstat') return { stdout: 'default link#20 UCSg utun1024\n198.18.0/16 link#20 UCS utun1024\n' };
        return { stdout: '' };
      },
      networkInterfaces: () => ({}),
      dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
      dnsResolveTxt: async () => [['ns', '112.25.12.139']],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url) => {
        if (url.includes('ipwho.is/112.25.12.139')) {
          return {
            statusCode: 200,
            timingMs: 40,
            body: JSON.stringify({ success: true, ip: '112.25.12.139', country_code: 'CN' }),
          };
        }
        if (url.includes('cdn-cgi/trace')) {
          return { statusCode: 200, timingMs: 65, body: 'ip=73.15.20.44\nloc=US\ncolo=SJC\nwarp=off\n' };
        }
        if (url.includes('ipwho.is/73.15.20.44')) {
          return {
            statusCode: 200,
            timingMs: 70,
            body: JSON.stringify({
              success: true,
              ip: '73.15.20.44',
              country_code: 'US',
              connection: { asn: 7922, org: 'Comcast Cable' },
            }),
          };
        }
        return { statusCode: 200, timingMs: 120, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.equal(report.checks.egress.activeSource, 'tun_proxy');
  assert.equal(report.checks.proxy.tunActive, true);
  assert.equal(report.checks.dns.leakStatus, 'leak_unsupported');
  assert.equal(report.checks.dns.dnsEgress.resolverIp, '112.25.*.*');
  assert.ok(!JSON.stringify(report).includes('112.25.12.139'));
});

test('full mocked pipeline: upgrades unknown ASN via real-time IP risk fallback and caps unresolved unknown at 95', async () => {
  const mkDeps = (riskHandler) => ({
    platform: 'linux',
    homeDir: '/nonexistent',
    env: {},
    intlResolved: { timeZone: 'Asia/Tokyo', locale: 'ja-JP' },
    execFile: async () => ({ stdout: '' }),
    networkInterfaces: () => ({}),
    dnsLookup: async () => [{ address: '160.79.104.10', family: 4 }],
    dnsResolveTxt: async () => [['ns', '94.177.118.5']],
    readFile: async () => {
      const err = new Error('ENOENT');
      err.code = 'ENOENT';
      throw err;
    },
    httpClient: async (url, opts = {}) => {
      if (opts.family === 6) throw new Error('ENETUNREACH');
      if (url.includes('cdn-cgi/trace')) {
        return { statusCode: 200, timingMs: 60, body: 'ip=94.177.118.5\nloc=JP\ncolo=NRT\nwarp=off\n' };
      }
      if (url.includes('ipwho.is/94.177.118.5')) {
        return {
          statusCode: 200,
          timingMs: 50,
          body: JSON.stringify({
            success: true,
            ip: '94.177.118.5',
            country_code: 'JP',
            connection: { asn: 64512, org: 'Example Unlisted ISP' },
          }),
        };
      }
      if (url.includes('api.ipquery.io') || url.includes('api.ipapi.is')) {
        return riskHandler(url);
      }
      return { statusCode: 200, timingMs: 120, tlsAuthorized: true, body: '' };
    },
  });

  const dcReport = await runEnvCheck(
    { full: true, maskIp: true },
    mkDeps((url) => {
      if (url.includes('api.ipquery.io')) {
        return {
          statusCode: 200,
          timingMs: 40,
          body: JSON.stringify({ risk: { is_datacenter: true, is_vpn: false, is_proxy: false, is_mobile: false } }),
        };
      }
      return { statusCode: 500, body: '' };
    })
  );
  assert.equal(dcReport.checks.egress.active.asnProfile.type, 'datacenter');
  assert.equal(dcReport.checks.egress.status, 'warn');
  assert.equal(dcReport.score, 75);

  const fallbackReport = await runEnvCheck(
    { full: true, maskIp: true },
    mkDeps((url) => {
      if (url.includes('api.ipquery.io')) {
        return {
          statusCode: 200,
          timingMs: 40,
          body: JSON.stringify({ risk: { is_datacenter: false, is_vpn: false, is_proxy: false, is_mobile: false } }),
        };
      }
      return {
        statusCode: 200,
        timingMs: 45,
        body: JSON.stringify({ is_datacenter: true, is_proxy: false, is_mobile: false, company: 'Cloud Telecom LLC' }),
      };
    })
  );
  assert.equal(fallbackReport.checks.egress.active.asnProfile.type, 'datacenter');
  assert.equal(fallbackReport.score, 75);

  const unknownReport = await runEnvCheck(
    { full: true, maskIp: true },
    mkDeps(() => ({ statusCode: 500, body: '' }))
  );
  assert.equal(unknownReport.checks.egress.active.asnProfile.type, 'unknown');
  assert.equal(unknownReport.checks.egress.status, 'info');
  assert.equal(unknownReport.score, 95);
});

test('full mocked pipeline: detects dead terminal env proxy even when OS system proxy works, with zero plaintext HTTP calls', async () => {
  const seenUrls = [];
  const report = await runEnvCheck(
    { full: true, timeoutMs: 1000 },
    {
      platform: 'darwin',
      homeDir: '/nonexistent',
      env: {
        HTTPS_PROXY: 'http://127.0.0.1:19999',
        NO_PROXY: 'localhost,127.0.0.1',
      },
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      execFile: async (cmd) => {
        if (cmd === 'scutil') {
          return {
            stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\nExcludeSimpleHostnames : 1\nExceptionsList : <array> {\n 0 : 127.0.0.1\n}\n',
          };
        }
        return { stdout: '' };
      },
      networkInterfaces: () => ({}),
      dnsLookup: async () => [{ address: '198.18.0.11', family: 4 }],
      dnsResolveTxt: async () => [],
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
      httpClient: async (url, opts) => {
        seenUrls.push(url);
        if (opts.proxyUrl === 'http://127.0.0.1:19999') {
          throw new Error('ECONNREFUSED');
        }
        if (url.includes('cdn-cgi/trace') && opts.family !== 6) {
          return { statusCode: 200, timingMs: 50, body: 'ip=73.15.44.88\nloc=US\ncolo=SJC\nwarp=off\n' };
        }
        if (url.includes('ipwho.is/73.15.44.88')) {
          return {
            statusCode: 200,
            timingMs: 50,
            body: JSON.stringify({
              success: true,
              ip: '73.15.44.88',
              country_code: 'US',
              connection: { asn: 7922, org: 'Comcast Cable' },
            }),
          };
        }
        if (opts.family === 6) throw new Error('ENETUNREACH');
        return { statusCode: 200, timingMs: 90, tlsAuthorized: true, body: '' };
      },
    }
  );

  assert.ok(seenUrls.every((u) => u.startsWith('https://')), `Unexpected plaintext HTTP probe: ${seenUrls.join(', ')}`);
  assert.equal(report.checks.proxy.code, 'env_proxy_unreachable');
  assert.ok(report.findings.some((f) => f.id === 'proxy_env_unreachable' && f.deduction === 15));
  assert.equal(report.score, 80);
});

test('v0.6.0 detects UTC clock skew (>120s) from cdn-cgi/trace ts= with zero extra requests', async () => {
  const mkClockReport = async (skewSec) => {
    const fixedNowMs = 1760000000 * 1000;
    const serverTs = 1760000000 - skewSec;
    return runEnvCheck(
      { full: true, timeoutMs: 1000 },
      {
        platform: 'darwin',
        homeDir: '/nonexistent',
        env: {},
        nowMs: () => fixedNowMs,
        intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
        execFile: async () => ({ stdout: 'HTTPEnable : 0\n' }),
        networkInterfaces: () => ({}),
        dnsLookup: async () => [{ address: '198.18.0.11', family: 4 }],
        dnsResolveTxt: async () => [['ns', '73.15.44.88']],
        readFile: async () => {
          const err = new Error('ENOENT');
          err.code = 'ENOENT';
          throw err;
        },
        httpClient: async (url, opts) => {
          if (url.includes('cdn-cgi/trace') && opts.family !== 6) {
            return {
              statusCode: 200,
              timingMs: 60,
              body: `ip=73.15.44.88\nloc=US\ncolo=SJC\nwarp=off\nts=${serverTs}.123\n`,
            };
          }
          if (url.includes('ipwho.is/73.15.44.88')) {
            return {
              statusCode: 200,
              timingMs: 50,
              body: JSON.stringify({
                success: true,
                ip: '73.15.44.88',
                country_code: 'US',
                connection: { asn: 7922, org: 'Comcast Cable' },
              }),
            };
          }
          if (opts.family === 6) throw new Error('ENETUNREACH');
          return { statusCode: 403, timingMs: 100, tlsAuthorized: true, body: '' };
        },
      }
    );
  };

  const okClock = await mkClockReport(45);
  assert.equal(okClock.checks.env.clockSkewSec, 45);
  assert.equal(okClock.checks.env.clockSkewWarning, false);
  assert.ok(!okClock.findings.some((f) => f.id === 'system_clock_skew'));
  assert.equal(okClock.score, 100);

  const badClock = await mkClockReport(320);
  assert.equal(badClock.checks.env.clockSkewSec, 320);
  assert.equal(badClock.checks.env.clockSkewWarning, true);
  assert.equal(badClock.checks.env.status, 'warn');
  assert.ok(badClock.findings.some((f) => f.id === 'system_clock_skew' && f.deduction === 10));
  assert.equal(badClock.score, 90);
});
