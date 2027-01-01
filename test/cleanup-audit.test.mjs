import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { runCleanupAudit, runResidueQuickCheck } from '../src/checks/cleanup-audit.mjs';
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
        CLAUDE_ENV_CHECK_AGENT: '1',
        CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1',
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
    platform: 'darwin', env: {}, homeDir: '/mock', access: denied, readdir: denied, readFile: denied, execFile: denied,
  });
  assert.equal(report.clean, false);
  assert.equal(report.residueCount, 0);
  for (const key of ['caches', 'paths', 'backups', 'processes', 'tracking_keys', 'telemetry', 'sessions', 'credentials', 'desktop_storage', 'shell_profile']) {
    assert.ok(report.coverage.missing.includes(key), `Missing ${key} in ${JSON.stringify(report.coverage.missing)}`);
  }
  assert.ok(report.paths.every(p => p.exists === null));
  assert.ok(report.telemetryAndSessions.every(t => t.exists === null));
  assert.ok(report.osCredentials.every(c => c.exists === null));
  assert.ok(report.desktopStorage.every(d => d.exists === null));
  assert.doesNotMatch(JSON.stringify(report), /sensitive text/);
  assert.match(renderCleanupReport(report, { noColor: true }), /检查不完整/);
});

test('v0.5.0 deep residue check detects tracking key names (never values), telemetry/projects, OS creds without -w, and Desktop storage', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-node-deep-residue-'));
  const secretUserId = 'uuid-NEVER-LEAK-9999';
  const secretEmail = 'banned-user@secret.invalid';
  const seenSecurityArgs = [];
  try {
    await fs.mkdir(path.join(tmpHome, '.claude', 'telemetry'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'telemetry', 'event.json'), '{}', 'utf8');
    await fs.mkdir(path.join(tmpHome, '.claude', 'statsig'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'statsig', 'cache.json'), '{}', 'utf8');
    await fs.mkdir(path.join(tmpHome, '.claude', 'projects', 'proj-a'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, '.claude', 'projects', 'proj-b'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, '.claude', 'projects', '.hidden'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', '.credentials.json'), '{"token":"NEVER-LEAK-CRED"}', 'utf8');
    await fs.writeFile(
      path.join(tmpHome, '.claude.json'),
      JSON.stringify({
        userID: secretUserId,
        anonymousId: '',
        machineID: null,
        oauthAccount: { accountUuid: 'acct-NEVER-LEAK', emailAddress: secretEmail },
        cachedStatsigGates: {},
        cachedGrowthBookFeatures: { flagA: true },
      }),
      'utf8'
    );
    const deskDir = path.join(tmpHome, 'Library', 'Application Support', 'Claude');
    await fs.mkdir(path.join(deskDir, 'Local Storage'), { recursive: true });
    await fs.writeFile(path.join(deskDir, 'Cookies'), 'cookie-NEVER-LEAK', 'utf8');

    const mockExecFile = async (cmd, args) => {
      if (cmd === 'security') {
        seenSecurityArgs.push(args);
        assert.ok(!args.includes('-w'), 'macOS security lookup must NEVER pass -w');
        if (args.includes('Claude Code-credentials')) {
          return { stdout: 'keychain: "/Users/u/Library/Keychains/login.keychain-db"\n    "svce"<blob>="Claude Code-credentials"\n' };
        }
        const err = new Error('could not be found');
        err.code = 44;
        throw err;
      }
      return { stdout: '' };
    };

    const quick = await runResidueQuickCheck({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: mockExecFile,
    });
    assert.equal(quick.hasResidue, true);
    assert.equal(quick.status, 'warn');
    assert.deepEqual(quick.claudeJsonTrackingKeys, ['userID', 'oauthAccount', 'cachedGrowthBookFeatures']);
    const projItem = quick.telemetryAndSessions.find((i) => i.kind === 'projects');
    assert.equal(projItem.exists, true);
    assert.equal(projItem.projectCount, 2);
    assert.ok(quick.osCredentials.some((c) => c.item === 'Claude Code-credentials' && c.exists === true));
    assert.ok(quick.osCredentials.some((c) => c.item === 'Claude Safe Storage' && c.exists === false));
    assert.ok(quick.desktopStorage.some((d) => d.name === 'Cookies' && d.exists === true));
    assert.ok(quick.desktopStorage.some((d) => d.name === 'Local Storage' && d.exists === true));
    assert.deepEqual(quick.summaryTags, ['device_id', 'oauth_account', 'telemetry', 'sessions', 'credentials', 'desktop_storage']);
    assert.ok(seenSecurityArgs.length >= 2);

    const quickJson = JSON.stringify(quick);
    assert.ok(!quickJson.includes(secretUserId));
    assert.ok(!quickJson.includes(secretEmail));
    assert.ok(!quickJson.includes('NEVER-LEAK'));

    const audit = await runCleanupAudit({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: mockExecFile,
    });
    assert.equal(audit.clean, false);
    assert.deepEqual(audit.claudeJsonTrackingKeys, ['userID', 'oauthAccount', 'cachedGrowthBookFeatures']);
    for (const lang of ['zh', 'en']) {
      const card = renderCleanupReport(audit, { lang, noColor: true });
      assert.ok(card.includes('userID') && card.includes('oauthAccount'));
      assert.ok(card.includes('Claude Code-credentials'));
      assert.ok(card.includes('Cookies'));
      assert.ok(card.includes('security delete-generic-password'));
      assert.ok(!card.includes('[已清]') && !card.includes('[CLEAN]'), 'Clean items must collapse into 1 summary line instead of noisy [CLEAN] rows');
      assert.ok(!card.includes('NEVER-LEAK'));
      for (const [idx, line] of card.split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Deep cleanup card (${lang}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // Windows cmdkey /list path
    const winQuick = await runResidueQuickCheck({
      platform: 'win32',
      homeDir: tmpHome,
      env: { APPDATA: path.join(tmpHome, 'AppData', 'Roaming') },
      execFile: async (cmd, args) => {
        if (cmd === 'cmdkey' && args[0] === '/list') {
          return { stdout: 'Target: LegacyGeneric:target=Claude Code-credentials\nType: Generic\n' };
        }
        return { stdout: '' };
      },
    });
    assert.ok(winQuick.osCredentials.some((c) => c.store === 'windows_credman' && c.exists === true));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('v0.6.0 detects Chromium 96+ Electron Network/*, backup/history files, persistent shell RC/Registry vars (zero leak), and advisory-only browser profile/anti-detect', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-v06-cleanup-'));
  const rcSecret = 'sk-ant-SHELL-RC-SECRET-MUST-NEVER-LEAK';
  try {
    await fs.mkdir(path.join(tmpHome, '.claude', 'session-env'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'session-env', 's1'), '1', 'utf8');
    await fs.mkdir(path.join(tmpHome, '.claude', 'backups'), { recursive: true });
    await fs.writeFile(path.join(tmpHome, '.claude', 'backups', 'b1.json'), '{}', 'utf8');
    await fs.writeFile(path.join(tmpHome, '.claude', 'history.jsonl'), '{}\n', 'utf8');
    await fs.writeFile(path.join(tmpHome, '.claude.json.backup'), '{"userID":"backup-secret"}', 'utf8');
    const netDir = path.join(tmpHome, 'Library', 'Application Support', 'Claude', 'Network');
    await fs.mkdir(netDir, { recursive: true });
    await fs.writeFile(path.join(netDir, 'Cookies'), 'cookie-data', 'utf8');
    await fs.writeFile(path.join(netDir, 'Trust Tokens'), 'trust-data', 'utf8');
    await fs.mkdir(path.join(tmpHome, 'Library', 'Logs', 'Claude'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, 'Library', 'HTTPStorages', 'com.anthropic.claudefordesktop'), { recursive: true });

    // Persistent shell RC files (POSIX + Fish) with secrets + comment/unset exclusions
    await fs.writeFile(
      path.join(tmpHome, '.zshrc'),
      [
        '# export ANTHROPIC_COMMENTED=ignore',
        'unset ANTHROPIC_UNSET',
        `export ANTHROPIC_API_KEY="${rcSecret}"`,
        'export NODE_TLS_REJECT_UNAUTHORIZED=0',
        'export CLAUDE_ENV_CHECK_ARGS="--en"',
        'export CLAUDE_ENV_CHECK_AGENT="1"',
        'export CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY="1"',
      ].join('\n'),
      'utf8'
    );
    await fs.mkdir(path.join(tmpHome, '.config', 'fish'), { recursive: true });
    await fs.writeFile(
      path.join(tmpHome, '.config', 'fish', 'config.fish'),
      `set -gx CLAUDE_CODE_USE_BEDROCK 1\n`,
      'utf8'
    );

    // Browser advisory: Chrome single Default profile + Edge multi-profile + AdsPower app
    await fs.mkdir(path.join(tmpHome, 'Library', 'Application Support', 'Google', 'Chrome', 'Default'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, 'Library', 'Application Support', 'Microsoft Edge', 'Default'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, 'Library', 'Application Support', 'Microsoft Edge', 'Profile 1'), { recursive: true });
    await fs.mkdir(path.join(tmpHome, 'Applications', 'AdsPower Global.app'), { recursive: true });

    const audit = await runCleanupAudit({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async () => ({ stdout: '' }),
    });

    assert.equal(audit.clean, false);
    assert.ok(audit.telemetryAndSessions.some((i) => i.kind === 'history_file' && i.exists === true));
    assert.ok(audit.telemetryAndSessions.some((i) => i.kind === 'session_env' && i.exists === true));
    assert.ok(audit.telemetryAndSessions.some((i) => i.kind === 'config_backup' && i.exists === true));
    assert.ok(audit.telemetryAndSessions.some((i) => i.kind === 'config_backups_dir' && i.exists === true));
    assert.ok(audit.desktopStorage.some((d) => d.name === 'Network/Cookies' && d.exists === true));
    assert.ok(audit.desktopStorage.some((d) => d.name === 'Network/Trust Tokens' && d.exists === true));
    assert.ok(audit.paths.some((p) => p.path === '~/Library/Logs/Claude' && p.exists === true));
    assert.ok(audit.paths.some((p) => p.path.includes('HTTPStorages/com.anthropic.claudefordesktop') && p.exists === true));

    const rcNames = audit.shellProfileVars.map((v) => `${v.file}:${v.name}`);
    assert.ok(rcNames.includes('~/.zshrc:ANTHROPIC_API_KEY'));
    assert.ok(rcNames.includes('~/.zshrc:NODE_TLS_REJECT_UNAUTHORIZED'));
    assert.ok(rcNames.includes('~/.config/fish/config.fish:CLAUDE_CODE_USE_BEDROCK'));
    assert.ok(!rcNames.some((x) => x.includes('ANTHROPIC_COMMENTED') || x.includes('ANTHROPIC_UNSET') || x.includes('CLAUDE_ENV_CHECK_')));

    assert.deepEqual(audit.browserAdvisory.singleProfileBrowsers, ['Chrome']);
    assert.deepEqual(audit.browserAdvisory.antiDetectApps, ['AdsPower']);

    const jsonStr = JSON.stringify(audit);
    assert.ok(!jsonStr.includes(rcSecret), 'Shell RC secret value must NEVER leak into JSON');
    assert.ok(!jsonStr.includes('backup-secret'));

    for (const lang of ['zh', 'en']) {
      const card = renderCleanupReport(audit, { lang, noColor: true });
      assert.ok(card.includes('ANTHROPIC_API_KEY') && card.includes('~/.zshrc'));
      assert.ok(card.includes('Chrome') && card.includes('AdsPower'));
      assert.ok(!card.includes(rcSecret), 'Shell RC secret value must NEVER leak into terminal card');
      for (const [idx, line] of card.split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `v0.6.0 cleanup (${lang}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // Advisory-only check: browser advisory alone must NOT mark clean=false or inflate residueCount
    const cleanHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-v06-browser-only-'));
    try {
      await fs.mkdir(path.join(cleanHome, '.config', 'google-chrome', 'Default'), { recursive: true });
      await fs.mkdir(path.join(cleanHome, '.config', 'adspower_global'), { recursive: true });
      const cleanAudit = await runCleanupAudit({
        platform: 'linux',
        homeDir: cleanHome,
        env: {},
        execFile: async () => ({ stdout: '' }),
      });
      assert.equal(cleanAudit.clean, true);
      assert.equal(cleanAudit.residueCount, 0);
      assert.deepEqual(cleanAudit.browserAdvisory.singleProfileBrowsers, ['Chrome']);
      assert.deepEqual(cleanAudit.browserAdvisory.antiDetectApps, ['AdsPower']);
    } finally {
      await fs.rm(cleanHome, { recursive: true, force: true });
    }
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('P1-3 / P1-4 / P2-1: nested JSON keys ignored, empty dirs do not inflate highRiskCount, and credential/read errors surface as null + incomplete', async () => {
  const tmpHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-residue-hardening-'));
  try {
    // 1) P1-4: nested tracking keys inside sub-objects must NOT match; truncated JSON fallback must also ignore nested keys
    await fs.writeFile(
      path.join(tmpHome, '.claude.json'),
      JSON.stringify({
        projects: {
          '/tmp/demo': {
            userID: 'nested-ignore-1',
            oauthAccount: { emailAddress: 'nested@example.invalid' },
            machineID: 'nested-ignore-2',
            firstStartTime: '2026-01-01T00:00:00Z',
          },
        },
        note: 'fake "userID": "inside-string-value" } brace',
        anonymousId: '',
        cachedStatsigGates: {},
        cachedGrowthBookFeatures: null,
      }, null, 2),
      'utf8'
    );
    // Truncated JSON in .claude.ai.json with nested userID and real top-level machineID
    await fs.writeFile(
      path.join(tmpHome, '.claude.ai.json'),
      '{"nested":{"userID":"ignore-nested","oauthAccount":{"x":"y"}},"machineID":"top-real-id","truncated":{"firstStartTime":"ignore"',
      'utf8'
    );

    // 2) P2-1: 5 empty directories (+ .DS_Store only) must stay advisory (empty: true) and NOT inflate highRiskCount or summaryTags
    for (const rel of [
      ['.claude', 'telemetry'],
      ['.claude', 'statsig'],
      ['.claude', 'projects'],
      ['.claude', 'session-env'],
      ['.claude', 'backups'],
      ['Library', 'Application Support', 'Claude', 'Local Storage'],
      ['Library', 'Application Support', 'Claude', 'IndexedDB'],
      ['Library', 'Application Support', 'Claude', 'Session Storage'],
    ]) {
      await fs.mkdir(path.join(tmpHome, ...rel), { recursive: true });
    }
    await fs.writeFile(path.join(tmpHome, '.claude', 'telemetry', '.DS_Store'), 'x', 'utf8');

    const quick = await runResidueQuickCheck({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async () => { throw Object.assign(new Error('not found'), { code: 44 }); },
    });
    assert.deepEqual(quick.claudeJsonTrackingKeys, ['machineID']);
    // 1 top-level tracking key (machineID) + 1 alt_config file (~/.claude.ai.json); all 8 empty dirs excluded
    assert.equal(quick.highRiskCount, 2);
    assert.deepEqual(quick.summaryTags, ['device_id']);
    assert.equal(quick.coverage.complete, true);
    const telemItem = quick.telemetryAndSessions.find((i) => i.kind === 'telemetry');
    assert.equal(telemItem.exists, true);
    assert.equal(telemItem.empty, true);
    const lsItem = quick.desktopStorage.find((d) => d.name === 'Local Storage');
    assert.equal(lsItem.exists, true);
    assert.equal(lsItem.empty, true);

    // Pure empty dirs (no tracking keys) => highRiskCount = 0, hasResidue = false
    await fs.rm(path.join(tmpHome, '.claude.ai.json'), { force: true });
    const emptyOnly = await runResidueQuickCheck({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async () => { throw Object.assign(new Error('not found'), { code: 44 }); },
    });
    assert.deepEqual(emptyOnly.claudeJsonTrackingKeys, []);
    assert.equal(emptyOnly.highRiskCount, 0);
    assert.equal(emptyOnly.hasResidue, false);
    assert.deepEqual(emptyOnly.summaryTags, []);

    // 3) P1-3: macOS security exit 36 (locked/denied) & Windows cmdkey failure => exists: null, coverage.complete: false
    const secLocked = await runResidueQuickCheck({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async () => { throw Object.assign(new Error('keychain locked'), { code: 36 }); },
    });
    assert.equal(secLocked.coverage.complete, false);
    assert.ok(secLocked.coverage.missing.includes('credentials'));
    assert.ok(secLocked.osCredentials.every((c) => c.exists === null));

    const winCmdErr = await runResidueQuickCheck({
      platform: 'win32',
      homeDir: tmpHome,
      env: {},
      execFile: async () => { throw Object.assign(new Error('cmdkey blocked'), { code: 5 }); },
    });
    assert.equal(winCmdErr.coverage.complete, false);
    assert.ok(winCmdErr.coverage.missing.includes('credentials'));
    assert.equal(winCmdErr.osCredentials[0].exists, null);

    // Cleanup card with empty dirs renders 74-column [空目录] / [EMPTY] cleanly
    const audit = await runCleanupAudit({
      platform: 'darwin',
      homeDir: tmpHome,
      env: {},
      execFile: async (cmd) => {
        if (cmd === 'security') throw Object.assign(new Error('not found'), { code: 44 });
        return { stdout: '' };
      },
    });
    for (const lang of ['zh', 'en']) {
      const card = renderCleanupReport(audit, { lang, noColor: true });
      assert.ok(card.includes(lang === 'en' ? '[EMPTY]' : '[空目录]'));
      for (const [idx, line] of card.split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Empty dir cleanup card (${lang}) line ${idx + 1} width mismatch: ${line}`);
      }
    }
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});
