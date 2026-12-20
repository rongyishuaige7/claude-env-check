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
      https_proxy: '',
      HTTP_PROXY: '',
      http_proxy: '',
      ALL_PROXY: '',
      all_proxy: '',
      NO_PROXY: 'localhost',
      no_proxy: '',
      ANTHROPIC_BASE_URL: '',
      ANTHROPIC_API_KEY: '',
      ANTHROPIC_AUTH_TOKEN: '',
      NODE_TLS_REJECT_UNAUTHORIZED: '',
      CLAUDE_CODE_USE_BEDROCK: '',
      CLAUDE_CODE_USE_VERTEX: '',
      CLAUDE_CODE_USE_FOUNDRY: '',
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
            !/^│\s+[。，、；：！？）】》”’]/.test(stripAnsi(line)),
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

    // v0.3.0 flags & safety checks: TLS disabled + env var port conflict + --version + --help
    const conflictEnv = {
      ...testEnv,
      https_proxy: 'http://bob:pwConflict@127.0.0.1:7897',
      NODE_TLS_REJECT_UNAUTHORIZED: '0',
    };
    const { stdout: v03JsonOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--offline', '--json'],
      { env: conflictEnv }
    );
    const v03Parsed = JSON.parse(v03JsonOut);
    assert.ok(v03Parsed.findings.some((f) => f.id === 'tls_reject_unauthorized_disabled'));
    assert.ok(v03Parsed.findings.some((f) => f.id === 'proxy_env_var_conflict'));
    assert.ok(v03Parsed.findings.some((f) => f.id === 'proxy_missing_localhost_bypass'));
    assert.ok(!v03JsonOut.includes('pwConflict'));

    const { stdout: verOut } = await execFile('/bin/bash', [SCRIPT_PATH, '--version'], { env: testEnv });
    assert.equal(verOut.trim(), '0.3.2');
    const { stdout: helpOut } = await execFile('/bin/bash', [SCRIPT_PATH, '--help'], { env: testEnv });
    assert.ok(helpOut.includes('--cleanup-check'));
    assert.ok(helpOut.includes('--watch'));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('check.sh --cleanup-check renders 74-column box in zh/en, outputs valid JSON, and NEVER leaks secret values', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-cleanup-'));
  try {
    await fs.mkdir(path.join(tmpHome, '.claude'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'CLAUDE.md'), '# personal', 'utf8');
    const fakeSecret = 'sk-ant-DO-NOT-LEAK-IN-BASH-CLEANUP';
    const cleanEnv = {
      ...process.env,
      HOME: tmpHome,
      ANTHROPIC_API_KEY: fakeSecret,
      CLAUDE_ENV_CHECK_ARGS: '',
    };

    for (const langFlag of ['--zh', '--en']) {
      const { stdout } = await execFile(
        '/bin/bash',
        [SCRIPT_PATH, '--cleanup-check', langFlag, '--no-color'],
        { env: cleanEnv }
      );
      assert.ok(stdout.includes('ANTHROPIC_API_KEY'), `Expected key name in cleanup output (${langFlag})`);
      assert.ok(!stdout.includes(fakeSecret), `Secret value leaked in cleanup output (${langFlag})`);
      const cleanupLines = stdout.trimEnd().split('\n');
      const bulletStartIdx = cleanupLines.findIndex((l) => l.startsWith('│ • '));
      assert.ok(bulletStartIdx > 0, `Expected bullet line in cleanup output (${langFlag})`);
      assert.ok(
        cleanupLines[bulletStartIdx + 1].startsWith('│   '),
        `Expected hanging indent continuation line in cleanup output (${langFlag}): ${cleanupLines[bulletStartIdx + 1]}`
      );
      for (const [idx, line] of cleanupLines.entries()) {
        assert.equal(
          displayWidth(line),
          74,
          `check.sh --cleanup-check (${langFlag}) line ${idx + 1} width mismatch: ${stripAnsi(line)}`
        );
      }
    }

    const { stdout: jsonOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--cleanup-check', '--json'],
      { env: cleanEnv }
    );
    const parsed = JSON.parse(jsonOut);
    assert.equal(parsed.runtime, 'bash');
    assert.equal(parsed.clean, false);
    assert.ok(parsed.residueCount >= 2);
    assert.ok(parsed.envVarNames.includes('ANTHROPIC_API_KEY'));
    assert.ok(parsed.paths.some((p) => p.path === '~/.claude' && p.exists));
    assert.ok(!jsonOut.includes(fakeSecret));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('check.sh regression: NO_PROXY=* glob safety, macOS scutil BSD awk parsing, @ in proxy password, and whitespace secrets', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-reg-'));
  const fakeBin = path.join(tmpHome, 'bin');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.mkdir(path.join(tmpHome, '.claude'), { recursive: true });

    // Whitespace-only auth keys must NOT trigger authEnvConflict
    await fs.writeFile(
      path.join(tmpHome, '.claude', 'settings.json'),
      JSON.stringify({
        notes: { ANTHROPIC_API_KEY: 'ignored-outside-env', ANTHROPIC_AUTH_TOKEN: 'ignored-outside-env' },
        env: { ANTHROPIC_API_KEY: '   ', ANTHROPIC_AUTH_TOKEN: '   ' },
      }),
      'utf8'
    );

    // 1) NO_PROXY='*' must trigger no_proxy_bypass even in a populated cwd (no pathname globbing)
    const { stdout: globJson } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--offline', '--json'],
      {
        cwd: path.resolve(import.meta.dirname, '..'),
        env: {
          ...process.env,
          HOME: tmpHome,
          HTTPS_PROXY: 'http://alice:p@ssword@127.0.0.1:7890',
          https_proxy: '',
          HTTP_PROXY: '',
          http_proxy: '',
          ALL_PROXY: '',
          all_proxy: '',
          NO_PROXY: '*',
          no_proxy: '',
          ANTHROPIC_API_KEY: '',
          ANTHROPIC_AUTH_TOKEN: '',
        },
      }
    );
    const globParsed = JSON.parse(globJson);
    assert.equal(globParsed.checks.proxy.status, 'fail');
    assert.equal(globParsed.checks.proxy.code, 'no_proxy_bypass');
    assert.equal(globParsed.checks.proxy.loopbackMissing, false);
    assert.ok(globParsed.findings.some((f) => f.id === 'no_proxy_bypass'));
    assert.equal(globParsed.checks.env.authEnvConflict, false);
    // Proxy password containing '@' must be fully redacted
    assert.equal(globParsed.checks.proxy.env.primary, 'http://***@127.0.0.1:7890');
    assert.ok(!globJson.includes('alice'));
    assert.ok(!globJson.includes('p@ssword'));

    // 2) Simulated macOS scutil --proxy output validates BSD/POSIX awk parsing (no \s escape)
    if (process.platform === 'darwin') {
      const fakeScutil = path.join(fakeBin, 'scutil');
      await fs.writeFile(
        fakeScutil,
        `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  cat <<'SCUTIL_EOF'
<dictionary> {
  ExceptionsList : <array> {
    0 : *.local
    1 : 169.254/16
  }
  HTTPEnable : 1
  HTTPPort : 7890
  HTTPProxy : 127.0.0.1
  HTTPSEnable : 1
  HTTPSPort : 7890
  HTTPSProxy : 127.0.0.1
  ProxyAutoConfigEnable : 0
}
SCUTIL_EOF
  exit 0
fi
exit 0
`,
        { mode: 0o755 }
      );
      const { stdout: macJson } = await execFile(
        '/bin/bash',
        [SCRIPT_PATH, '--offline', '--json'],
        {
          env: {
            ...process.env,
            PATH: `${fakeBin}:${process.env.PATH || ''}`,
            HOME: tmpHome,
            HTTPS_PROXY: '',
            https_proxy: '',
            HTTP_PROXY: '',
            http_proxy: '',
            ALL_PROXY: '',
            all_proxy: '',
            NO_PROXY: '',
            no_proxy: '',
          },
        }
      );
      const macParsed = JSON.parse(macJson);
      assert.equal(macParsed.checks.proxy.system.enabled, true);
      assert.equal(macParsed.checks.proxy.system.url, 'http://127.0.0.1:7890');
      assert.equal(macParsed.checks.proxy.code, 'system_on_env_empty_unverified');
      assert.equal(macParsed.checks.proxy.loopbackMissing, true);
    }

    // 3) Multiple env vars in --cleanup-check must join cleanly with ", " (not paste -sd alternating)
    const { stdout: multiCleanup } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--cleanup-check', '--en', '--no-color'],
      {
        env: {
          ...process.env,
          HOME: tmpHome,
          ANTHROPIC_API_KEY: 'secret-1',
          ANTHROPIC_BASE_URL: 'http://127.0.0.1:15721',
          CLAUDE_CODE_USE_BEDROCK: '1',
          CLAUDE_ENV_CHECK_ARGS: '',
        },
      }
    );
    assert.ok(
      multiCleanup.includes('ANTHROPIC_API_KEY, ANTHROPIC_BASE_URL, CLAUDE_CODE_USE_BEDROCK'),
      `Expected clean ", " separator in cleanup output:\n${multiCleanup}`
    );
    assert.ok(!multiCleanup.includes('secret-1'));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('check.ps1 is BOM-free pure 7-bit ASCII and avoids PS 5.1 iex traps', async () => {
  const ps1Path = path.resolve(import.meta.dirname, '..', 'check.ps1');
  const buf = await fs.readFile(ps1Path);
  assert.ok(
    !(buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf),
    'check.ps1 must NOT contain a UTF-8 BOM (breaks irm | iex block comment in PS 5.1)'
  );
  for (let i = 0; i < buf.length; i++) {
    assert.ok(
      buf[i] < 128,
      `check.ps1 byte at offset ${i} is non-ASCII (0x${buf[i].toString(16)}), which breaks PS 5.1 codepages`
    );
  }
  const text = buf.toString('ascii');
  assert.ok(!text.includes("$ErrorActionPreference = 'Stop'"));
  assert.ok(text.includes("CLAUDE_ENV_CHECK_ARGS"));
  assert.ok(text.includes("function _U([string]$s)"));
});
