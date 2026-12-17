import test from 'node:test';
import assert from 'node:assert/strict';
import { runEnvConsistencyCheck } from '../src/checks/env-consistency.mjs';

test('marks timezone mismatch as harmless info and NEVER leaks secrets from ~/.claude/settings.json', async () => {
  const fakeSettings = JSON.stringify({
    env: {
      ANTHROPIC_API_KEY: 'sk-ant-SUPER-SECRET-KEY-DO-NOT-LEAK',
      ANTHROPIC_AUTH_TOKEN: 'secret-oauth-token',
      ANTHROPIC_BASE_URL: 'https://relay.example.com/v1?token=secret123',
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
        assert.ok(targetPath.endsWith('/.claude/settings.json'));
        return fakeSettings;
      },
    }
  );

  assert.equal(res.timezoneMismatch, true);
  assert.equal(res.status, 'info');
  assert.equal(res.claudeCode.settingsBaseUrl, 'https://relay.example.com');
  assert.equal(res.claudeCode.settingsProxy, 'http://***@127.0.0.1:7890');

  const serialized = JSON.stringify(res);
  assert.ok(!serialized.includes('SUPER-SECRET-KEY'));
  assert.ok(!serialized.includes('secret-oauth-token'));
  assert.ok(!serialized.includes('secret123'));
  assert.ok(!serialized.includes('password'));
});
