import test from 'node:test';
import assert from 'node:assert/strict';
import {
  parseMacScutilProxy,
  parseWindowsRegProxy,
  parseLinuxGsettingsProxy,
  readEnvProxies,
  checkNoProxyRisk,
  detectProxyConfig,
  evaluateProxySplit,
} from '../src/checks/proxy-split.mjs';
import { redactProxyUrl } from '../src/net/redact.mjs';

test('redacts credentials in proxy URLs', () => {
  assert.equal(redactProxyUrl('http://alice:s3cr3t@127.0.0.1:7890'), 'http://***@127.0.0.1:7890');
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
    execFile: async () => ({ stdout: 'HTTPEnable : 1\nHTTPProxy : 127.0.0.1\nHTTPPort : 7890\n' }),
  });
  assert.equal(cfg.system.enabled, true);
  assert.equal(cfg.env.primary, 'http://***@127.0.0.1:7890');
});
