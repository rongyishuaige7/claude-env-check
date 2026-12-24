import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { runCleanupAudit } from '../src/checks/cleanup-audit.mjs';
import { renderCleanupReport } from '../src/render/cleanup.mjs';
import { displayWidth, stripAnsi } from '../src/render/display-width.mjs';

test('runCleanupAudit detects temp-home residue, personal backup targets, processes, and env names without reading values', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-node-cleanup-'));
  const secretKeyVal = 'sk-ant-MUST-NEVER-BE-READ-OR-PRINTED';
  const secretTokenVal = 'oauth-secret-value-never-leak';
  try {
    await fs.mkdir(path.join(tmpHome, '.claude'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'CLAUDE.md'), '# user memory', 'utf8');
    await fs.writeFile(path.join(tmpHome, '.claude', 'settings.json'), '{}', 'utf8');
    await fs.writeFile(path.join(tmpHome, '.claude.json'), '{"oauthAccount":"ignored"}', 'utf8');

    const audit = await runCleanupAudit({
      platform: 'darwin',
      homeDir: tmpHome,
      ownPid: 99999,
      env: {
        ANTHROPIC_API_KEY: secretKeyVal,
        CLAUDE_CODE_USE_BEDROCK: '1',
        CLAUDE_ENV_CHECK_ARGS: '--cleanup-check',
        PATH: '/usr/bin',
      },
      execFile: async () => ({
        stdout: '1234 /Users/u/.local/bin/claude\n5678 /bin/bash\n99999 /usr/local/bin/node\n',
      }),
    });

    assert.equal(audit.clean, false);
    assert.deepEqual(audit.processes, ['claude']);
    assert.deepEqual(audit.envVarNames, ['ANTHROPIC_API_KEY', 'CLAUDE_CODE_USE_BEDROCK']);
    assert.ok(audit.paths.some((p) => p.path === '~/.claude' && p.exists));
    assert.ok(audit.paths.some((p) => p.path === '~/.claude.json' && p.exists));
    assert.ok(audit.backupRecommended.includes('~/.claude/CLAUDE.md'));
    assert.ok(audit.backupRecommended.includes('~/.claude/settings.json'));

    const jsonSerialized = JSON.stringify(audit);
    assert.ok(!jsonSerialized.includes(secretKeyVal));
    assert.ok(!jsonSerialized.includes(secretTokenVal));

    for (const lang of ['zh', 'en']) {
      for (const noColor of [false, true]) {
        const rendered = renderCleanupReport(audit, { lang, noColor });
        const lines = rendered.split('\n');
        if (noColor) {
          assert.equal(rendered, stripAnsi(rendered));
          const bulletStartIdx = lines.findIndex((l) => l.startsWith('│ • '));
          assert.ok(bulletStartIdx > 0);
          assert.ok(lines[bulletStartIdx + 1].startsWith('│   '));
        }
        assert.ok(rendered.includes('ANTHROPIC_API_KEY'));
        assert.ok(!rendered.includes(secretKeyVal));
        assert.ok(lines.length > 10);
        for (const [idx, line] of lines.entries()) {
          assert.equal(
            displayWidth(line),
            74,
            `renderCleanupReport (${lang}, noColor=${noColor}) line ${idx + 1} width mismatch: ${stripAnsi(line)}`
          );
        }
      }
    }
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('runCleanupAudit reports clean state when no processes, paths, or env vars exist', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-node-cleanup-empty-'));
  try {
    const audit = await runCleanupAudit({
      platform: 'linux',
      homeDir: tmpHome,
      env: {},
      execFile: async () => ({ stdout: '' }),
    });
    assert.equal(audit.clean, true);
    assert.equal(audit.residueCount, 0);
    const out = renderCleanupReport(audit, { lang: 'en', noColor: true });
    assert.ok(out.includes('Local Claude Code / Desktop paths and processes are clean'));
    for (const line of out.split('\n')) {
      assert.equal(displayWidth(line), 74);
    }
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('renderCleanupReport wraps long process lists within exact 74 columns and detects versioned claude binary', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-node-cleanup-proc-'));
  try {
    const audit = await runCleanupAudit({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async () => ({
        stdout: [
          '100 /Users/u/.local/share/claude/versions/2.1.14',
          '101 /Applications/Claude.app/Contents/MacOS/Claude',
          '102 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)',
          '103 /Applications/Claude.app/Contents/Frameworks/Claude Helper (GPU).app/Contents/MacOS/Claude Helper (GPU)',
        ].join('\n'),
      }),
    });
    assert.ok(audit.processes.includes('claude'));
    for (const lang of ['zh', 'en']) {
      const rendered = renderCleanupReport(audit, { lang, noColor: true });
      for (const [idx, line] of rendered.split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Long process wrap (${lang}) line ${idx + 1} overflow: ${line}`);
      }
    }
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('inaccessible paths and process listing are not a clean audit', async () => {
  const denied = async () => { throw Object.assign(new Error('sensitive text'), { code: 'EACCES' }); };
  const report = await runCleanupAudit({
    platform: 'darwin', env: {}, homeDir: '/mock', access: denied, readdir: denied, execFile: denied,
  });
  assert.equal(report.clean, false);
  assert.equal(report.residueCount, 0);
  assert.deepEqual(report.coverage.missing, ['caches', 'paths', 'backups', 'processes']);
  assert.ok(report.paths.every(p => p.exists === null));
  assert.doesNotMatch(JSON.stringify(report), /sensitive text/);
  assert.match(renderCleanupReport(report, { noColor: true }), /检查不完整/);
});
