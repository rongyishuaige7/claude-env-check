import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { createRequire } from 'node:module';
import { promisify } from 'node:util';

const execFile = promisify(execFileCb);
const require = createRequire(import.meta.url);
const pkg = require('../package.json');
const BIN_PATH = path.resolve(import.meta.dirname, '..', 'bin', 'claude-env-check.mjs');

test('CLI prints version and help in zh and en', async () => {
  const { stdout: vOut } = await execFile(process.execPath, [BIN_PATH, '--version']);
  assert.equal(vOut.trim(), pkg.version);

  const { stdout: zhHelp } = await execFile(process.execPath, [BIN_PATH, '--help']);
  assert.ok(zhHelp.includes('--cleanup-check'));
  assert.ok(zhHelp.includes('--watch'));
  assert.ok(zhHelp.includes('--tun'));

  const { stdout: enHelp } = await execFile(process.execPath, [BIN_PATH, '--en', '--help']);
  assert.ok(enHelp.includes('Read-only environment & network health check'));
  assert.ok(enHelp.includes('--tun'));
  assert.ok(enHelp.includes('--agent'));

  // --agent --help (and reversed --help --agent / CLAUDE_ENV_CHECK_AGENT=1) hides --full and --show-ip
  for (const [args, envExtra] of [
    [['--agent', '--help'], {}],
    [['--help', '--agent', '--en'], {}],
    [['--help'], { CLAUDE_ENV_CHECK_AGENT: '1' }],
  ]) {
    const { stdout: agentHelp } = await execFile(process.execPath, [BIN_PATH, ...args], {
      env: { ...process.env, ...envExtra },
    });
    assert.ok(agentHelp.includes('--agent'));
    assert.ok(!agentHelp.includes('--full'), `Agent help must omit --full:\n${agentHelp}`);
    assert.ok(!agentHelp.includes('--show-ip'), `Agent help must omit --show-ip:\n${agentHelp}`);
  }
});

test('CLI enforces --agent hard locks and non-TTY --full gate with exit code 2', async () => {
  // 1. Non-TTY --full without CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY=1 exits 2 and never leaks bypass env name
  await assert.rejects(
    execFile(process.execPath, [BIN_PATH, '--full', '--json'], {
      env: { ...process.env, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '', CLAUDE_ENV_CHECK_AGENT: '' },
    }),
    (err) =>
      err.code === 2 &&
      /Policy error/i.test(err.stderr) &&
      !err.stderr.includes('CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY')
  );

  // 2. --agent and CLAUDE_ENV_CHECK_AGENT=1 block --full and --show-ip with exit 2 even if non-TTY override is set
  for (const [args, envExtra] of [
    [['--agent', '--full', '--json'], { CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' }],
    [['--agent', '--show-ip', '--offline'], {}],
    [['--agent', '--full-ip', '--offline'], {}],
    [['--full', '--json'], { CLAUDE_ENV_CHECK_AGENT: '1', CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' }],
    [['--show-ip', '--offline'], { CLAUDE_ENV_CHECK_AGENT: 'true' }],
  ]) {
    await assert.rejects(
      execFile(process.execPath, [BIN_PATH, ...args], {
        env: { ...process.env, ...envExtra },
      }),
      (err) => err.code === 2 && /Policy error/i.test(err.stderr)
    );
  }

  // 3. --agent --offline --json emits agentMode + agentGuidance and excludes CLAUDE_ENV_CHECK_* from residue
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-cli-agent-'));
  try {
    const { stdout: offJson } = await execFile(process.execPath, [BIN_PATH, '--agent', '--offline', '--json'], {
      env: { ...process.env, HOME: tmpHome, CLAUDE_ENV_CHECK_AGENT: '1', CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' },
    });
    const parsedOff = JSON.parse(offJson);
    assert.equal(parsedOff.agentMode, true);
    assert.equal(parsedOff.masked, true);
    assert.ok(typeof parsedOff.agentGuidance === 'string' && parsedOff.agentGuidance.length > 20);
    assert.ok(!offJson.includes('--full'));

    const { stdout: cleanJson } = await execFile(process.execPath, [BIN_PATH, '--agent', '--cleanup-check', '--json'], {
      env: {
        ...process.env,
        HOME: tmpHome,
        CLAUDE_ENV_CHECK_AGENT: '1',
        CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1',
        CLAUDE_ENV_CHECK_ARGS: '--agent',
        ANTHROPIC_API_KEY: '',
      },
    });
    const parsedClean = JSON.parse(cleanJson);
    assert.equal(parsedClean.agentMode, true);
    assert.ok(!parsedClean.envVarNames.some((n) => n.startsWith('CLAUDE_ENV_CHECK_')));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('CLI rejects invalid arguments including fractional --interval and incompatible flags', async () => {
  for (const args of [
    ['--interval', '1.5'],
    ['--interval', '0'],
    ['--interval', '61'],
    ['--count', '-1'],
    ['--timeout', '100'],
    ['--lang', 'jp'],
    ['--watch', '--cleanup-check'],
    ['--watch', '--offline'],
    ['--full', '--offline'],
    ['--tun', '--offline'],
    ['--tun', '--full'],
    ['--bogus-flag'],
  ]) {
    await assert.rejects(
      execFile(process.execPath, [BIN_PATH, ...args]),
      (err) => err.code === 1 && /Argument error/i.test(err.stderr)
    );
  }
});

test('CLI --offline --strict exits 1 when NO_PROXY=* fail finding is present', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-cli-strict-'));
  try {
    await assert.rejects(
      execFile(process.execPath, [BIN_PATH, '--offline', '--strict', '--json'], {
        env: {
          ...process.env,
          HOME: tmpHome,
          HTTPS_PROXY: 'http://127.0.0.1:7890',
          NO_PROXY: '*',
        },
      }),
      (err) => {
        if (err.code !== 1) return false;
        const parsed = JSON.parse(err.stdout);
        return parsed.findings.some((f) => f.id === 'no_proxy_bypass' && f.severity === 'fail');
      }
    );
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('CLI --cleanup-check --json returns clean schema without leaking secret values', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-cli-cleanup-'));
  const secret = 'sk-ant-CLI-CLEANUP-SECRET-VALUE';
  try {
    await fs.mkdir(path.join(tmpHome, '.claude'), { recursive: true });
    await assert.rejects(
      execFile(process.execPath, [BIN_PATH, '--cleanup-check', '--strict', '--json'], {
        env: {
          ...process.env,
          HOME: tmpHome,
          ANTHROPIC_API_KEY: secret,
        },
      }),
      (err) => {
        if (err.code !== 1) return false;
        assert.ok(!err.stdout.includes(secret));
        const parsed = JSON.parse(err.stdout);
        return parsed.clean === false && parsed.envVarNames.includes('ANTHROPIC_API_KEY');
      }
    );
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});
