import test from 'node:test';
import assert from 'node:assert/strict';
import { classifyBaseUrl, runEnvConsistencyCheck } from '../src/checks/env-consistency.mjs';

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
      readFile: async (targetPath) => {
        if (targetPath.endsWith('/.claude/settings.json')) {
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
        if (targetPath.endsWith('/.claude/settings.json')) return settings;
        if (targetPath.endsWith('/.claude/settings.local.json')) return localSettings;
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
