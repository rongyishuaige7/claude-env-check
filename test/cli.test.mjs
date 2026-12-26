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
