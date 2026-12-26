import test from 'node:test';
import assert from 'node:assert/strict';
import {
  parseMacScutilProxy,
  parseWindowsRegProxy,
  parseLinuxGsettingsProxy,
  parseMacNetstatTun,
  parseLinuxIpRouteTun,
  parseWindowsRouteTun,
  checkLoopbackBypass,
  readEnvProxies,
  checkNoProxyRisk,
  detectProxyConfig,
  evaluateProxySplit,
} from '../src/checks/proxy-split.mjs';
import { redactProxyUrl } from '../src/net/redact.mjs';

test('redacts credentials in proxy URLs including passwords containing @', () => {
  assert.equal(redactProxyUrl('http://alice:s3cr3t@127.0.0.1:7890'), 'http://***@127.0.0.1:7890');
  assert.equal(redactProxyUrl('http://alice:p@ss@127.0.0.1:7890'), 'http://***@127.0.0.1:7890');
  assert.equal(redactProxyUrl('alice:p@ss@127.0.0.1:7890'), '***@127.0.0.1:7890');
  assert.equal(redactProxyUrl('socks5://user:pass@proxy.local:1080/'), 'socks5://***@proxy.local:1080');
  assert.equal(redactProxyUrl('http://127.0.0.1:7890'), 'http://127.0.0.1:7890');
});

test('parses macOS scutil --proxy output', () => {
  const sample = `<dictionary> {
  HTTPEnable : 1
  HTTPPort : 7890
  HTTPProxy : 127.0.0.1
  HTTPSEnable : 1
  HTTPSPort : 7890
  HTTPSProxy : 127.0.0.1
  SOCKSEnable : 0
}`;
  const parsed = parseMacScutilProxy(sample);
  assert.equal(parsed.enabled, true);
  assert.equal(parsed.url, 'http://127.0.0.1:7890');
});

test('parses Windows reg query proxy output', () => {
  const sample = `
HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings
    ProxyEnable    REG_DWORD    0x1
    ProxyServer    REG_SZ    127.0.0.1:7897
`;
  const parsed = parseWindowsRegProxy(sample);
  assert.equal(parsed.enabled, true);
  assert.equal(parsed.url, 'http://127.0.0.1:7897');
});

test('parses Linux gsettings proxy values', () => {
  const parsed = parseLinuxGsettingsProxy({
    mode: "'manual'",
    httpsHost: "'127.0.0.1'",
    httpsPort: '8080',
  });
  assert.equal(parsed.enabled, true);
  assert.equal(parsed.url, 'http://127.0.0.1:8080');
});

test('detects classic proxy split (system proxy ON, terminal env empty, direct unsupported)', () => {
  const result = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true },
      env: { enabled: false },
      noProxyRisk: { bypassed: false },
    },
    egress: {
      direct: { ip: '1.2.3.4', countryCode: 'CN', regionStatus: 'unsupported' },
      systemProxy: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
    },
  });
  assert.equal(result.status, 'fail');
  assert.equal(result.code, 'system_on_env_empty_split');
});

test('detects TUN-masked missing terminal env as warn rather than fail', () => {
  const result = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true },
      env: { enabled: false },
      noProxyRisk: { bypassed: false },
    },
    egress: {
      direct: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
      systemProxy: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
    },
  });
  assert.equal(result.status, 'warn');
  assert.equal(result.code, 'system_on_env_empty_tun_masked');
});

test('flags NO_PROXY wildcard or anthropic bypass as fail', () => {
  assert.equal(checkNoProxyRisk('localhost,127.0.0.1,anthropic.com').bypassed, true);
  assert.equal(checkNoProxyRisk('*').bypassed, true);
  assert.equal(checkNoProxyRisk('localhost,127.0.0.1,192.168.0.0/16').bypassed, false);

  const envRead = readEnvProxies({
    HTTPS_PROXY: 'http://bob:secret@127.0.0.1:7890',
    NO_PROXY: 'localhost,.claude.ai',
  });
  assert.equal(envRead.primary, 'http://***@127.0.0.1:7890');
  assert.equal(envRead.rawPrimary, 'http://bob:secret@127.0.0.1:7890');

  const evalRes = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true },
      env: envRead,
      noProxyRisk: checkNoProxyRisk(envRead.noProxy),
    },
    egress: {},
  });
  assert.equal(evalRes.status, 'fail');
  assert.equal(evalRes.code, 'no_proxy_bypass');
});

test('detectProxyConfig runs with mocked macOS scutil and env', async () => {
  const cfg = await detectProxyConfig({
    platform: 'darwin',
    env: { https_proxy: 'http://user:pw@127.0.0.1:7890' },
    execFile: async (cmd) => {
      if (cmd === 'scutil') {
        return { stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n' };
      }
      return { stdout: '' };
    },
  });
  assert.equal(cfg.system.enabled, true);
  assert.equal(cfg.env.primary, 'http://***@127.0.0.1:7890');
});

test('detects TUN interfaces from macOS netstat, Linux ip route, and Windows Get-NetRoute', () => {
  assert.deepEqual(
    parseMacNetstatTun('default            link#20            UCSg              utun1024\n198.18.0/16        link#20            UCS               utun4\n'),
    { active: true, iface: 'utun1024', mode: 'route_table' }
  );
  assert.deepEqual(
    parseLinuxIpRouteTun('default dev mihomo0 scope link\n'),
    { active: true, iface: 'mihomo0', mode: 'route_table' }
  );
  assert.deepEqual(
    parseWindowsRouteTun(JSON.stringify([
      { DestinationPrefix: '0.0.0.0/1', InterfaceAlias: 'Clash' },
      { DestinationPrefix: '128.0.0.0/1', InterfaceAlias: 'Clash' },
    ])),
    { active: true, iface: 'Clash', mode: 'route_table' }
  );
  assert.equal(
    parseWindowsRouteTun(JSON.stringify([{ DestinationPrefix: '0.0.0.0/1', InterfaceAlias: 'Clash' }])).active,
    false
  );
  assert.equal(
    parseWindowsRouteTun(JSON.stringify([
      { DestinationPrefix: '0.0.0.0/0', InterfaceAlias: 'Ethernet', RouteMetric: 10 },
      { DestinationPrefix: '198.18.0.0/15', InterfaceAlias: 'Clash', RouteMetric: 1 },
    ])).active,
    false
  );
  assert.equal(parseMacNetstatTun('default 192.168.1.1 UGScg en0\n').active, false);
});

test('checks OAuth localhost bypass, env case/port conflicts, and missing TUN warning', () => {
  const missing = checkLoopbackBypass('192.168.0.0/16,10.0.0.0/8');
  assert.equal(missing.missingLoopback, true);
  assert.deepEqual(missing.missingItems, ['localhost', '127.0.0.1']);

  assert.equal(checkLoopbackBypass('localhost,127.0.0.1,::1').missingLoopback, false);

  const envRead = readEnvProxies({
    HTTPS_PROXY: 'http://127.0.0.1:7890',
    https_proxy: 'http://127.0.0.1:7897',
    ALL_PROXY: 'socks5://127.0.0.1:1080',
  });
  assert.ok(envRead.conflicts.includes('HTTPS_PROXY vs https_proxy'));
  assert.ok(envRead.conflicts.includes('HTTPS_PROXY vs ALL_PROXY'));

  const splitEval = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true },
      env: envRead,
      tun: { active: false, iface: null },
      noProxyRisk: { bypassed: false },
      loopbackRisk: { missing: true, sources: ['env'], missingItems: ['localhost', '127.0.0.1'] },
    },
    egress: {
      direct: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
      systemProxy: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
      envProxy: { ip: '5.6.7.8', countryCode: 'US', regionStatus: 'supported' },
    },
    dnsHasFakeIp: false,
  });
  assert.equal(splitEval.missingTunWarning, true);
  assert.equal(splitEval.loopbackMissing, true);
  assert.ok(splitEval.envConflicts.length >= 1);
});

test('rejects partial 198.18/15 Fake-IP-only TUN routes, supports paired split-default, ExcludeSimpleHostnames, and adjacent dual-port loopback proxies', () => {
  // Partial Fake-IP-only route with physical default (en0) must NOT be classified as full TUN takeover
  assert.deepEqual(
    parseMacNetstatTun('default 192.168.0.1 UGScg en0\n198.18/15 198.18.0.1 UGSc utun1024 1198\n'),
    { active: false, iface: null, mode: 'none' }
  );
  // Single split half without the matching 128.0/1 half is also partial
  assert.equal(
    parseMacNetstatTun('default 192.168.0.1 UGScg en0\n0/1 198.18.0.1 UGSc utun1024\n').active,
    false
  );
  // Paired 0/1 + 128.0/1 split-default overrides physical default and IS full TUN takeover
  assert.deepEqual(
    parseMacNetstatTun('default 192.168.0.1 UGScg en0\n0/1 198.18.0.1 UGSc utun1024 1198\n128.0/1 198.18.0.1 UGSc utun1024 1198\n'),
    { active: true, iface: 'utun1024', mode: 'route_table' }
  );
  // Linux partial 198.18.0.0/15 only vs paired 0.0.0.0/1 + 128.0.0.0/1
  assert.equal(
    parseLinuxIpRouteTun('default via 192.168.1.1 dev eth0\n198.18.0.0/15 dev mihomo0 scope link\n').active,
    false
  );
  assert.deepEqual(
    parseLinuxIpRouteTun('default via 192.168.1.1 dev eth0\n0.0.0.0/1 dev mihomo0\n128.0.0.0/1 dev mihomo0\n'),
    { active: true, iface: 'mihomo0', mode: 'route_table' }
  );

  const macParsed = parseMacScutilProxy(`
<dictionary> {
  ExcludeSimpleHostnames : 1
  ExceptionsList : <array> {
    0 : 127/8
  }
  HTTPEnable : 1
  HTTPProxy : 127.0.0.1
  HTTPPort : 7890
}`);
  assert.equal(macParsed.excludeSimpleHostnames, true);
  assert.equal(
    checkLoopbackBypass(macParsed.exceptions, { excludeSimpleHostnames: macParsed.excludeSimpleHostnames }).missingLoopback,
    false
  );

  // Adjacent loopback HTTP + SOCKS5 ports (ClashX 7890/7891, v2rayN 10809/10808) are NOT conflicting tools
  const dualPort = readEnvProxies({
    HTTPS_PROXY: 'http://127.0.0.1:7890',
    ALL_PROXY: 'socks5://127.0.0.1:7891',
  });
  assert.deepEqual(dualPort.conflicts, []);

  // Dead env proxy while OS system proxy succeeds must flag env_proxy_unreachable
  const deadEnv = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true, url: 'http://127.0.0.1:7890' },
      env: { enabled: true, primary: 'http://127.0.0.1:19999' },
      noProxyRisk: { bypassed: false },
    },
    egress: {
      envProxyFailed: true,
      envProxy: { ok: false },
      systemProxy: { ok: true, countryCode: 'US' },
    },
  });
  assert.equal(deadEnv.status, 'fail');
  assert.equal(deadEnv.code, 'env_proxy_unreachable');
});

test('v0.6.0 flags expanded Anthropic/Claude NO_PROXY domains and OS PAC ignored by terminal CLI', () => {
  for (const dom of [
    'claude.com',
    'claudeusercontent.com',
    'assets-proxy.anthropic.com',
    'console.anthropic.com',
    'platform.claude.com',
  ]) {
    const res = checkNoProxyRisk(`localhost,${dom}`);
    assert.equal(res.bypassed, true, `Expected ${dom} to be flagged in NO_PROXY`);
    assert.ok(res.matchedPatterns.includes(dom));
  }

  // PAC ON + terminal env OFF + TUN OFF -> warn pac_ignored_by_cli (even offline)
  const pacWarn = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true, pacEnabled: true, url: null },
      env: { enabled: false },
      tun: { active: false, iface: null },
      noProxyRisk: { bypassed: false },
    },
    egress: { offline: true },
  });
  assert.equal(pacWarn.status, 'warn');
  assert.equal(pacWarn.code, 'pac_ignored_by_cli');
  assert.equal(pacWarn.pacIgnoredByCli, true);

  // PAC ON + TUN ON -> stays info unverified (TUN catches CLI traffic)
  const pacWithTun = evaluateProxySplit({
    proxyConfig: {
      system: { enabled: true, pacEnabled: true, url: null },
      env: { enabled: false },
      tun: { active: true, iface: 'utun1024' },
      noProxyRisk: { bypassed: false },
    },
    egress: {},
  });
  assert.equal(pacWithTun.status, 'info');
  assert.equal(pacWithTun.code, 'unverified');
  assert.equal(pacWithTun.pacIgnoredByCli, false);
});
