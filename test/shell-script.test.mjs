import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { promisify } from 'node:util';
import { displayWidth, stripAnsi } from '../src/render/display-width.mjs';

const execFile = promisify(execFileCb);
const SCRIPT_PATH = path.resolve(import.meta.dirname, '..', 'check.sh');

test('check.sh passes /bin/bash -n syntax validation', async () => {
  await execFile('/bin/bash', ['-n', SCRIPT_PATH]);
});

test('check.sh offline renders 74-column aligned box in zh and en without leaking secrets', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-test-'));
  try {
    const claudeDir = path.join(tmpHome, '.claude');
    await fs.mkdir(claudeDir, { recursive: true });
    await fs.writeFile(
      path.join(claudeDir, 'settings.json'),
      JSON.stringify({
        env: {
          ANTHROPIC_API_KEY: 'sk-ant-DO-NOT-LEAK-IN-BASH',
          ANTHROPIC_AUTH_TOKEN: 'oauth-token-secret',
          ANTHROPIC_BASE_URL: 'https://gateway.example.com/v1?secret=999',
          HTTPS_PROXY: 'http://bob:pass123@127.0.0.1:7890',
          NO_PROXY: 'localhost,anthropic.com',
        },
      }),
      'utf8'
    );

    const testEnv = {
      ...process.env,
      HOME: tmpHome,
      HTTPS_PROXY: 'http://alice:pw987@127.0.0.1:7890',
      HTTP_PROXY: '',
      ALL_PROXY: '',
      NO_PROXY: 'localhost',
      ANTHROPIC_BASE_URL: '',
      TZ: 'Asia/Shanghai',
    };

    for (const langFlag of ['--zh', '--en']) {
      for (const colorArgs of [[], ['--no-color']]) {
        const { stdout } = await execFile(
          '/bin/bash',
          [SCRIPT_PATH, '--offline', langFlag, ...colorArgs],
          { env: testEnv }
        );
        if (colorArgs.includes('--no-color')) {
          assert.equal(stdout, stripAnsi(stdout), 'no-color must emit zero ANSI sequences');
        }
        assert.ok(!stdout.includes('DO-NOT-LEAK-IN-BASH'));
        assert.ok(!stdout.includes('oauth-token-secret'));
        assert.ok(!stdout.includes('pw987'));
        assert.ok(!stdout.includes('pass123'));

        const lines = stdout.trimEnd().split('\n');
        assert.ok(lines.length > 10);
        for (const [idx, line] of lines.entries()) {
          assert.equal(
            displayWidth(line),
            74,
            `check.sh line ${idx + 1} (${langFlag}) width mismatch: ${stripAnsi(line)}`
          );
          assert.ok(
            !/^│\s+[。，、；：！？]/.test(stripAnsi(line)),
            `check.sh line ${idx + 1} has orphaned leading CJK punct: ${stripAnsi(line)}`
          );
        }
      }
    }

    const { stdout: jsonOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--offline', '--json'],
      { env: testEnv }
    );
    const parsed = JSON.parse(jsonOut);
    assert.equal(parsed.runtime, 'bash');
    assert.equal(parsed.offline, true);
    assert.equal(parsed.masked, true);
    assert.ok(parsed.findings.some((f) => f.id === 'claude_settings_no_proxy_bypass'));
    assert.ok(!jsonOut.includes('DO-NOT-LEAK-IN-BASH'));
    assert.ok(!jsonOut.includes('pw987'));

    const { stdout: showIpOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--offline', '--show-ip', '--json'],
      { env: testEnv }
    );
    assert.equal(JSON.parse(showIpOut).masked, false);
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});
