import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { classifyBaseUrl, probeLocalTcpPort, runEnvConsistencyCheck } from '../src/checks/env-consistency.mjs';

test('classifies ANTHROPIC_BASE_URL into official, local_gateway, and remote_gateway', () => {
  assert.equal(classifyBaseUrl('https://api.anthropic.com'), 'official');
  assert.equal(classifyBaseUrl('http://127.0.0.1:15721'), 'local_gateway');
  assert.equal(classifyBaseUrl('http://localhost:3456'), 'local_gateway');
  assert.equal(classifyBaseUrl('https://relay.example.com'), 'remote_gateway');
});

test('marks timezone mismatch as harmless info and NEVER leaks secrets from ~/.claude/settings.json', async () => {
  const fakeSettings = JSON.stringify({
    env: {
      ANTHROPIC_API_KEY: 'sk-ant-SUPER-SECRET-KEY-DO-NOT-LEAK',
      ANTHROPIC_BASE_URL: 'http://127.0.0.1:15721/v1?token=secret123',
      HTTPS_PROXY: 'http://user:password@127.0.0.1:7890',
    },
  });

  const res = await runEnvConsistencyCheck(
    {
      activeEgress: { countryCode: 'US' },
      shellProxyPrimary: 'http://***@127.0.0.1:7890',
    },
    {
      homeDir: '/mock/home',
      env: {},
      intlResolved: { timeZone: 'Asia/Shanghai', locale: 'zh-CN' },
      probeLocalTcpPort: async () => true,
      readFile: async (targetPath) => {
        const norm = targetPath.replace(/\\/g, '/');
        if (norm.endsWith('/.claude/settings.json')) {
          return fakeSettings;
        }
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
    }
  );

  assert.equal(res.timezoneMismatch, true);
  assert.equal(res.status, 'info');
  assert.equal(res.claudeCode.settingsBaseUrl, 'http://127.0.0.1:15721');
  assert.equal(res.claudeCode.baseUrlKind, 'local_gateway');
  assert.equal(res.claudeCode.localGatewayReachable, true);
  assert.equal(res.claudeCode.baseUrlSource, '~/.claude/settings.json');
  assert.equal(res.claudeCode.settingsProxy, 'http://***@127.0.0.1:7890');
  assert.equal(res.claudeCode.authEnvConflict, false);

  const serialized = JSON.stringify(res);
  assert.ok(!serialized.includes('SUPER-SECRET-KEY'));
  assert.ok(!serialized.includes('secret123'));
  assert.ok(!serialized.includes('password'));
});

test('supports settings.local.json override, NODE_TLS_REJECT_UNAUTHORIZED=0, dual auth conflict (no secret leak), and cloud provider overrides', async () => {
  const settings = JSON.stringify({
    env: {
      ANTHROPIC_API_KEY: 'sk-ant-DO-NOT-LEAK-KEY',
      ANTHROPIC_BASE_URL: 'http://127.0.0.1:15721',
    },
  });
  const localSettings = JSON.stringify({
    env: {
      ANTHROPIC_AUTH_TOKEN: 'oauth-DO-NOT-LEAK-TOKEN',
      ANTHROPIC_BASE_URL: 'https://custom-relay.example.com/v1?key=leak999',
      NODE_TLS_REJECT_UNAUTHORIZED: '0',
      CLAUDE_CODE_USE_BEDROCK: '1',
    },
  });

  const res = await runEnvConsistencyCheck(
    { activeEgress: { countryCode: 'US' }, shellProxyPrimary: null },
    {
      homeDir: '/mock/home',
      env: {},
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      readFile: async (targetPath) => {
        const norm = targetPath.replace(/\\/g, '/');
        if (norm.endsWith('/.claude/settings.json')) return settings;
        if (norm.endsWith('/.claude/settings.local.json')) return localSettings;
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
    }
  );

  assert.equal(res.status, 'warn');
  assert.equal(res.tlsVerificationDisabled, true);
  assert.equal(res.claudeCode.localSettingsFound, true);
  assert.equal(res.claudeCode.baseUrlSource, '~/.claude/settings.local.json');
  assert.equal(res.claudeCode.baseUrlKind, 'remote_gateway');
  assert.equal(res.claudeCode.settingsBaseUrl, 'https://custom-relay.example.com');
  assert.equal(res.claudeCode.authEnvConflict, true);
  assert.deepEqual(res.claudeCode.cloudProviderOverride, ['CLAUDE_CODE_USE_BEDROCK']);

  const serialized = JSON.stringify(res);
  assert.ok(!serialized.includes('DO-NOT-LEAK-KEY'));
  assert.ok(!serialized.includes('DO-NOT-LEAK-TOKEN'));
  assert.ok(!serialized.includes('leak999'));
});

test('marks unreachable local_gateway as warn and probes real loopback TCP listeners read-only', async () => {
  const srv = net.createServer();
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
  const { port } = srv.address();
  try {
    assert.equal(await probeLocalTcpPort(`http://127.0.0.1:${port}`, 400), true);
  } finally {
    await new Promise((resolve) => srv.close(resolve));
  }
  assert.equal(await probeLocalTcpPort(`http://127.0.0.1:${port}`, 400), false);

  const downRes = await runEnvConsistencyCheck(
    { activeEgress: { countryCode: 'US' }, shellProxyPrimary: null },
    {
      homeDir: '/mock/home',
      env: { ANTHROPIC_BASE_URL: 'http://127.0.0.1:15721' },
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      probeLocalTcpPort: async () => false,
      readFile: async () => {
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
    }
  );
  assert.equal(downRes.status, 'warn');
  assert.equal(downRes.claudeCode.baseUrlKind, 'local_gateway');
  assert.equal(downRes.claudeCode.localGatewayReachable, false);
});

test('maps Latin American timezones accurately and normalizes proxyConflict host:port comparison', async () => {
  const res = await runEnvConsistencyCheck(
    {
      activeEgress: { countryCode: 'BR' },
      shellProxyPrimary: 'http://***@127.0.0.1:7890/',
    },
    {
      homeDir: '/mock/home',
      env: {},
      intlResolved: { timeZone: 'America/Sao_Paulo', locale: 'pt-BR' },
      readFile: async (targetPath) => {
        const norm = targetPath.replace(/\\/g, '/');
        if (norm.endsWith('/.claude/settings.json')) {
          return JSON.stringify({ env: { HTTPS_PROXY: 'http://127.0.0.1:7890' } });
        }
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
    }
  );
  assert.equal(res.tzCountry, 'BR');
  assert.equal(res.timezoneMismatch, false);
  assert.equal(res.claudeCode.proxyConflict, false);
  assert.equal(res.status, 'pass');
});

test('handles IPv6 [::1] local_gateway, ignores CLAUDE_CODE_USE_*=false, reads project .claude settings, and flags parse errors', async () => {
  assert.equal(classifyBaseUrl('http://[::1]:15721'), 'local_gateway');

  const res = await runEnvConsistencyCheck(
    { activeEgress: { countryCode: 'US' }, shellProxyPrimary: null },
    {
      homeDir: '/mock/home',
      cwd: '/mock/project',
      env: { CLAUDE_CODE_USE_BEDROCK: 'false' },
      intlResolved: { timeZone: 'America/New_York', locale: 'en-US' },
      probeLocalTcpPort: async () => true,
      readFile: async (targetPath) => {
        const norm = targetPath.replace(/\\/g, '/');
        if (norm === '/mock/home/.claude/settings.json') {
          return '{ invalid json, }';
        }
        if (norm === '/mock/project/.claude/settings.local.json') {
          return JSON.stringify({ env: { ANTHROPIC_BASE_URL: 'http://[::1]:15721' } });
        }
        const err = new Error('ENOENT');
        err.code = 'ENOENT';
        throw err;
      },
    }
  );

  assert.deepEqual(res.claudeCode.cloudProviderOverride, []);
  assert.equal(res.claudeCode.baseUrlKind, 'local_gateway');
  assert.equal(res.claudeCode.baseUrlSource, '.claude/settings.local.json');
  assert.equal(res.claudeCode.localGatewayReachable, true);
  assert.equal(res.claudeCode.parseError, true);
  assert.deepEqual(res.claudeCode.parseErrorFiles, ['~/.claude/settings.json']);
  assert.equal(res.status, 'warn');
});
