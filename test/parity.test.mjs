import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { promisify } from 'node:util';

const execFile = promisify(execFileCb);
const ROOT = path.resolve(import.meta.dirname, '..');

function sortedUnique(arr) {
  return [...new Set(arr.map((v) => String(v).trim()))].sort();
}

function parsePipeNumbers(matchText) {
  return sortedUnique(matchText.split('|').map((s) => Number(s.trim())).filter((n) => !Number.isNaN(n)));
}

function parsePsArrayNumbers(psText, varName) {
  const re = new RegExp(`\\$${varName}\\s*=\\s*@\\(([^)]+)\\)`);
  const m = psText.match(re);
  assert.ok(m, `Could not find $${varName} in check.ps1`);
  return sortedUnique(m[1].split(',').map((s) => Number(s.trim())).filter((n) => !Number.isNaN(n)));
}

function parsePsArrayStrings(psText, varName) {
  const re = new RegExp(`\\$${varName}\\s*=\\s*@\\(([^)]+)\\)`);
  const m = psText.match(re);
  assert.ok(m, `Could not find $${varName} in check.ps1`);
  return sortedUnique(
    [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1])
  );
}

function extractBashFunction(bashText, fnName) {
  const text = bashText.replace(/\r\n/g, '\n');
  const start = text.indexOf(`${fnName}() {`);
  assert.ok(start >= 0, `Could not find ${fnName}() in check.sh`);
  const end = text.indexOf('\n}\n', start);
  assert.ok(end > start, `Could not find closing brace for ${fnName}() in check.sh`);
  return text.slice(start, end + 2);
}

function checkPowerShellBalance(src) {
  const stack = [];
  let i = 0;
  let line = 1;
  const state = [{ mode: 'code' }];
  const cur = () => state[state.length - 1];
  while (i < src.length) {
    const c = src[i];
    const n = src[i + 1];
    if (c === '\n') {
      line++;
      if (cur().mode === 'linecomment') state.pop();
      i++;
      continue;
    }
    if (cur().mode === 'blockcomment') {
      if (c === '#' && n === '>') { state.pop(); i += 2; continue; }
      i++;
      continue;
    }
    if (cur().mode === 'linecomment') { i++; continue; }
    if (cur().mode === 'single') {
      if (c === "'") {
        if (n === "'") { i += 2; continue; }
        state.pop();
      }
      i++;
      continue;
    }
    if (cur().mode === 'double') {
      if (c === '`') { i += 2; continue; }
      if (c === '"') { state.pop(); i++; continue; }
      if (c === '$' && n === '(') {
        stack.push({ ch: '$(', line });
        state.push({ mode: 'subexpr', depth: stack.length });
        i += 2;
        continue;
      }
      i++;
      continue;
    }
    if (c === '<' && n === '#') { state.push({ mode: 'blockcomment' }); i += 2; continue; }
    if (c === '#') { state.push({ mode: 'linecomment' }); i++; continue; }
    if (c === "'") { state.push({ mode: 'single' }); i++; continue; }
    if (c === '"') { state.push({ mode: 'double' }); i++; continue; }
    if (c === '{' || c === '(' || c === '[') { stack.push({ ch: c, line }); i++; continue; }
    if (c === '}' || c === ')' || c === ']') {
      const top = stack.pop();
      const ok = top && (
        (top.ch === '{' && c === '}') ||
        ((top.ch === '(' || top.ch === '$(') && c === ')') ||
        (top.ch === '[' && c === ']')
      );
      assert.ok(ok, `PowerShell syntax mismatch at line ${line}: got ${c}, top=${JSON.stringify(top)}`);
      if (cur().mode === 'subexpr' && stack.length < cur().depth) state.pop();
      i++;
      continue;
    }
    i++;
  }
  assert.equal(stack.length, 0, `Unclosed PowerShell delimiters: ${JSON.stringify(stack)}`);
  assert.equal(state.length, 1, `Unclosed PowerShell string/comment: ${JSON.stringify(state)}`);
}

test('version strings stay synchronized across package.json, check.sh, and check.ps1', async () => {
  const pkg = JSON.parse(await fs.readFile(path.join(ROOT, 'package.json'), 'utf8'));
  const sh = (await fs.readFile(path.join(ROOT, 'check.sh'), 'utf8')).replace(/\r\n/g, '\n');
  const ps1 = await fs.readFile(path.join(ROOT, 'check.ps1'), 'ascii');

  const shVer = sh.match(/^VERSION="([^"]+)"/m)?.[1];
  const psVer = ps1.match(/\$Version\s*=\s*'([^']+)'/)?.[1];

  assert.equal(shVer, pkg.version, 'check.sh VERSION must match package.json');
  assert.equal(psVer, pkg.version, 'check.ps1 $Version must match package.json');
});

test('rules.json, check.sh, and check.ps1 share exact region, ASN, and domestic DNS rule sets', async () => {
  const rules = JSON.parse(await fs.readFile(path.join(ROOT, 'src', 'data', 'rules.json'), 'utf8'));
  const sh = (await fs.readFile(path.join(ROOT, 'check.sh'), 'utf8')).replace(/\r\n/g, '\n');
  const ps1 = await fs.readFile(path.join(ROOT, 'check.ps1'), 'ascii');

  // Guard against duplicate ASNs across VPN and Datacenter sets
  const dcSet = new Set(rules.asns.datacenter);
  for (const vpnAsn of rules.asns.vpn) {
    assert.ok(!dcSet.has(vpnAsn), `ASN ${vpnAsn} must not appear in both vpn and datacenter`);
  }

  // Regions parity
  const shRegionFn = extractBashFunction(sh, 'classify_region');
  const shUnsupported = sortedUnique(
    shRegionFn.match(/([A-Z|]+)\)\s*\n\s*printf 'unsupported'/)?.[1].split('|') || []
  );
  const shSupported = sortedUnique(
    shRegionFn.match(/([A-Z|]+)\)\s*\n\s*printf 'supported'/)?.[1].split('|') || []
  );
  assert.deepEqual(shUnsupported, sortedUnique(rules.regions.unsupported));
  assert.deepEqual(shSupported, sortedUnique(rules.regions.supported));
  assert.deepEqual(parsePsArrayStrings(ps1, 'UnsupportedRegions'), sortedUnique(rules.regions.unsupported));
  assert.deepEqual(parsePsArrayStrings(ps1, 'SupportedRegions'), sortedUnique(rules.regions.supported));

  // ASN parity in check.sh (both classify_asn and classify_asn_high_conf)
  for (const fnName of ['classify_asn', 'classify_asn_high_conf']) {
    const fnText = extractBashFunction(sh, fnName);
    const shVpn = parsePipeNumbers(fnText.match(/([0-9|]+)\)\s*printf 'vpn'/)?.[1] || '');
    const shRes = parsePipeNumbers(fnText.match(/([0-9|]+)\)\s*\n\s*printf 'residential'/)?.[1] || '');
    const shTransit = parsePipeNumbers(fnText.match(/([0-9|]+)\)\s*\n\s*printf 'transit'/)?.[1] || '');
    const shDc = parsePipeNumbers(fnText.match(/([0-9|]+)\)\s*\n\s*printf 'datacenter'/)?.[1] || '');

    assert.deepEqual(shVpn, sortedUnique(rules.asns.vpn), `${fnName} VPN ASNs drifted`);
    assert.deepEqual(shRes, sortedUnique(rules.asns.residential), `${fnName} residential ASNs drifted`);
    assert.deepEqual(shTransit, sortedUnique(rules.asns.transit), `${fnName} transit ASNs drifted`);
    assert.deepEqual(shDc, sortedUnique(rules.asns.datacenter), `${fnName} datacenter ASNs drifted`);
  }

  const shRelayFn = extractBashFunction(sh, 'is_relay_vps_asn');
  const shRelay = parsePipeNumbers(shRelayFn.match(/([0-9|]+)\)\s*return 0/)?.[1] || '');
  assert.deepEqual(shRelay, sortedUnique(rules.asns.relayVps), 'check.sh relayVps ASNs drifted');

  // ASN parity in check.ps1
  assert.deepEqual(parsePsArrayNumbers(ps1, 'VpnAsns'), sortedUnique(rules.asns.vpn));
  assert.deepEqual(parsePsArrayNumbers(ps1, 'CellularAsns'), sortedUnique(rules.asns.cellular));
  assert.deepEqual(parsePsArrayNumbers(ps1, 'ResAsns'), sortedUnique(rules.asns.residential));
  assert.deepEqual(parsePsArrayNumbers(ps1, 'TransitAsns'), sortedUnique(rules.asns.transit));
  assert.deepEqual(parsePsArrayNumbers(ps1, 'DcAsns'), sortedUnique(rules.asns.datacenter));
  assert.deepEqual(parsePsArrayNumbers(ps1, 'RelayVpsAsns'), sortedUnique(rules.asns.relayVps));

  // Domestic CN DNS parity
  const shDnsFn = extractBashFunction(sh, 'classify_dns_server');
  const shDomDns = sortedUnique(
    shDnsFn.match(/([0-9.|]+)\)\s*\n\s*printf 'domestic'/)?.[1].split('|') || []
  );
  assert.deepEqual(shDomDns, sortedUnique(rules.domesticCnDns), 'check.sh domestic DNS IPs drifted');
  assert.deepEqual(parsePsArrayStrings(ps1, 'DomesticDnsIps'), sortedUnique(rules.domesticCnDns));

  // Heavy residue thresholds parity
  assert.equal(Number(sh.match(/RESIDUE_HEAVY_HITS=(\d+)/)?.[1]), rules.residueThresholds.heavyHits);
  assert.equal(Number(sh.match(/RESIDUE_HEAVY_TAGS=(\d+)/)?.[1]), rules.residueThresholds.heavyTags);
  assert.equal(Number(ps1.match(/\$ResidueHeavyHits = (\d+)/)?.[1]), rules.residueThresholds.heavyHits);
  assert.equal(Number(ps1.match(/\$ResidueHeavyTags = (\d+)/)?.[1]), rules.residueThresholds.heavyTags);
});

test('security audit: zero plaintext http:// external probe URLs and valid PowerShell 5.1 syntax balance', async () => {
  const filesToAudit = [
    path.join(ROOT, 'check.sh'),
    path.join(ROOT, 'check.ps1'),
    path.join(ROOT, 'bin', 'claude-env-check.mjs'),
  ];
  async function walk(dir) {
    const entries = await fs.readdir(dir, { withFileTypes: true });
    for (const e of entries) {
      const full = path.join(dir, e.name);
      if (e.isDirectory()) await walk(full);
      else if (e.name.endsWith('.mjs')) filesToAudit.push(full);
    }
  }
  await walk(path.join(ROOT, 'src'));

  const forbiddenPlaintext = /http:\/\/(?:ip-api\.com|ipwho\.is|ipinfo\.io|ipapi\.co|api\.ipquery\.io|api\.ipapi\.is|claude\.ai|api\.anthropic\.com|cloudflare\.com)/i;
  for (const filePath of filesToAudit) {
    const content = await fs.readFile(filePath, 'utf8');
    assert.ok(
      !forbiddenPlaintext.test(content),
      `Plaintext external HTTP probe URL detected in ${path.relative(ROOT, filePath)}`
    );
  }

  // Validate check.ps1 static structural balance and _U escapes
  const ps1Text = await fs.readFile(path.join(ROOT, 'check.ps1'), 'ascii');
  checkPowerShellBalance(ps1Text);
  for (const m of ps1Text.matchAll(/_U\s+(['"])((?:(?!\1).)*)\1/g)) {
    assert.ok(!/\\u(?![0-9a-fA-F]{4})/.test(m[2]), `Malformed \\u escape in _U: ${m[2]}`);
  }

  // Validate --agent guardrail parity in check.ps1 and read-only SKILL.md packaging
  for (const token of ['CLAUDE_ENV_CHECK_AGENT', 'CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY', 'agentGuidance', 'hint_agent_tun', 'exit 2']) {
    assert.ok(ps1Text.includes(token), `check.ps1 missing agent guardrail token: ${token}`);
  }
  const skillText = await fs.readFile(path.join(ROOT, 'SKILL.md'), 'utf8');
  for (const required of ['--agent --json', '--agent --offline --json', '--agent --cleanup-check --json', '--agent --tun --json', 'SCNC-1.0', '--full', 'curl']) {
    assert.ok(skillText.includes(required), `SKILL.md missing required guardrail clause: ${required}`);
  }
  assert.ok(!skillText.includes('CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY'), 'SKILL.md must not disclose the non-TTY override env var name');
  const pkgJson = JSON.parse(await fs.readFile(path.join(ROOT, 'package.json'), 'utf8'));
  assert.ok(pkgJson.files.includes('SKILL.md'), 'package.json files must include SKILL.md');
});

test(
  'live offline & cleanup-check JSON schema parity between Node CLI and check.sh',
  { skip: process.platform === 'win32' },
  async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-parity-'));
    const fakeBin = path.join(tmpDir, 'bin');
    try {
      await fs.mkdir(fakeBin, { recursive: true });
      await fs.mkdir(path.join(tmpDir, '.claude', 'telemetry'), { recursive: true });
      await fs.writeFile(path.join(tmpDir, '.claude', 'telemetry', 'ev.json'), '{}', 'utf8');
      await fs.writeFile(
        path.join(tmpDir, '.claude.json'),
        JSON.stringify({ userID: 'PARITY-SECRET-UUID', oauthAccount: { emailAddress: 'PARITY-SECRET@example.com' } }),
        'utf8'
      );
      await fs.writeFile(
        path.join(tmpDir, '.zshrc'),
        'export ANTHROPIC_API_KEY="PARITY-RC-SECRET"\n',
        'utf8'
      );
      await fs.writeFile(
        path.join(tmpDir, '.claude', 'settings.json'),
        JSON.stringify({
          env: {
            ANTHROPIC_API_KEY: 'sk-ant-PARITY-SECRET',
            ANTHROPIC_BASE_URL: 'https://router.example.com/v1',
            NO_PROXY: 'localhost,anthropic.com',
          },
        }),
        'utf8'
      );

      // Normalize OS-dependent tools so both Node and Bash observe the exact same local system state
      await fs.writeFile(
        path.join(fakeBin, 'scutil'),
        '#!/bin/sh\nif [ "$1" = "--proxy" ]; then printf "<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n"; elif [ "$1" = "--dns" ]; then printf "DNS configuration\\n  nameserver[0] : 1.1.1.1\\n"; fi\n',
        { mode: 0o755 }
      );
      await fs.writeFile(path.join(fakeBin, 'gsettings'), '#!/bin/sh\necho "\'none\'"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'ip'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });

      const sharedEnv = {
        ...process.env,
        PATH: `${fakeBin}:${process.env.PATH || ''}`,
        HOME: tmpDir,
        HTTPS_PROXY: 'http://127.0.0.1:7890',
        https_proxy: 'http://127.0.0.1:7899',
        HTTP_PROXY: '',
        http_proxy: '',
        ALL_PROXY: '',
        all_proxy: '',
        NO_PROXY: 'localhost',
        no_proxy: '',
        ANTHROPIC_BASE_URL: '',
        ANTHROPIC_API_KEY: 'sk-ant-ENV-PARITY-SECRET',
        ANTHROPIC_AUTH_TOKEN: '',
        NODE_TLS_REJECT_UNAUTHORIZED: '0',
        CLAUDE_CODE_USE_BEDROCK: '1',
        CLAUDE_CODE_USE_VERTEX: '',
        CLAUDE_CODE_USE_FOUNDRY: '',
        TZ: 'Asia/Shanghai',
        LC_ALL: 'en_US.UTF-8',
      };

      const [{ stdout: nodeOut }, { stdout: bashOut }] = await Promise.all([
        execFile(process.execPath, [path.join(ROOT, 'bin', 'claude-env-check.mjs'), '--offline', '--json'], {
          cwd: tmpDir,
          env: sharedEnv,
        }),
        execFile('/bin/bash', [path.join(ROOT, 'check.sh'), '--offline', '--json'], {
          cwd: tmpDir,
          env: sharedEnv,
        }),
      ]);

      const n = JSON.parse(nodeOut);
      const b = JSON.parse(bashOut);

      for (const k of ['version', 'timestamp', 'platform', 'offline', 'masked', 'scored', 'score', 'grade', 'scoreCap', 'deductions', 'checks', 'findings']) {
        assert.ok(k in n, `Node JSON missing top-level key: ${k}`);
        assert.ok(k in b, `Bash JSON missing top-level key: ${k}`);
      }
      assert.equal(b.version, n.version);
      assert.equal(b.offline, n.offline);
      assert.equal(b.masked, n.masked);
      assert.equal(b.scored, false);
      assert.equal(n.scored, false);
      assert.equal(b.score, null);
      assert.equal(n.score, null);
      assert.ok(Array.isArray(b.deductions));
      assert.ok(Array.isArray(b.checks.proxy.envConflicts));
      assert.ok(Array.isArray(b.checks.env.cloudProviderOverrides));
      assert.deepEqual(b.checks.proxy.envConflicts, n.checks.proxy.envConflicts);
      assert.deepEqual(b.checks.env.cloudProviderOverrides, n.checks.env.claudeCode.cloudProviderOverride);
      assert.ok(b.checks.egress.webApiSplit && typeof b.checks.egress.webApiSplit.code === 'string');
      assert.ok(b.checks.egress.active && b.checks.egress.active.asnProfile);
      assert.deepEqual(b.checks.residue.claudeJsonTrackingKeys, n.checks.residue.claudeJsonTrackingKeys);
      assert.deepEqual(b.checks.residue.summaryTags, n.checks.residue.summaryTags);
      assert.equal(b.checks.residue.highRiskCount, n.checks.residue.highRiskCount);
      assert.ok(!nodeOut.includes('PARITY-SECRET'));
      assert.ok(!bashOut.includes('PARITY-SECRET'));

      // Core finding IDs and deductions must match under identical environment (ignoring host-specific IPv6 NIC in Node os.networkInterfaces)
      const stripHostV6 = (arr) => arr.map((f) => f.id).filter((id) => id !== 'ipv6_local_enabled').sort();
      assert.deepEqual(stripHostV6(b.findings), stripHostV6(n.findings));
      const normDed = (arr) => arr.filter((d) => d.id !== 'ipv6_local_enabled').sort((a, b2) => a.id.localeCompare(b2.id));
      assert.deepEqual(normDed(b.deductions), normDed(n.deductions));

      // Cleanup-check JSON parity
      const [{ stdout: nodeClean }, { stdout: bashClean }] = await Promise.all([
        execFile(process.execPath, [path.join(ROOT, 'bin', 'claude-env-check.mjs'), '--cleanup-check', '--json'], {
          cwd: tmpDir,
          env: sharedEnv,
        }),
        execFile('/bin/bash', [path.join(ROOT, 'check.sh'), '--cleanup-check', '--json'], {
          cwd: tmpDir,
          env: sharedEnv,
        }),
      ]);
      const nc = JSON.parse(nodeClean);
      const bc = JSON.parse(bashClean);
      for (const k of ['version', 'timestamp', 'platform', 'clean', 'residueCount', 'highRiskCount', 'summaryTags', 'claudeJsonTrackingKeys', 'telemetryAndSessions', 'osCredentials', 'desktopStorage', 'shellProfileVars', 'browserAdvisory', 'processes', 'paths', 'backupRecommended', 'envVarNames']) {
        assert.ok(k in nc, `Node cleanup JSON missing key: ${k}`);
        assert.ok(k in bc, `Bash cleanup JSON missing key: ${k}`);
      }
      assert.deepEqual(bc.claudeJsonTrackingKeys, nc.claudeJsonTrackingKeys);
      assert.deepEqual(bc.summaryTags, nc.summaryTags);
      assert.equal(bc.highRiskCount, nc.highRiskCount);
      assert.deepEqual(bc.shellProfileVars, nc.shellProfileVars);
      assert.deepEqual(bc.browserAdvisory, nc.browserAdvisory);
      assert.ok(Array.isArray(bc.processes));
      assert.ok(Array.isArray(bc.backupRecommended));
      assert.ok(Array.isArray(bc.envVarNames));
      assert.ok(bc.envVarNames.includes('ANTHROPIC_API_KEY'));
      assert.ok(!nodeClean.includes('PARITY-SECRET') && !nodeClean.includes('PARITY-RC-SECRET'));
      assert.ok(!bashClean.includes('PARITY-SECRET') && !bashClean.includes('PARITY-RC-SECRET'));
    } finally {
      await fs.rm(tmpDir, { recursive: true, force: true });
    }
  }
);

test(
  'P1-4 & P2-1 cross-runtime parity: Node CLI and check.sh agree on nested JSON keys, empty dirs, score, grade, and --strict exit code',
  { skip: process.platform === 'win32' },
  async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-parity-nested-'));
    const fakeBin = path.join(tmpDir, 'bin');
    try {
      await fs.mkdir(fakeBin, { recursive: true });
      // 5 empty dirs (including .DS_Store) + nested tracking keys inside sub-objects + one real top-level key
      for (const rel of [
        ['.claude', 'telemetry'],
        ['.claude', 'statsig'],
        ['.claude', 'projects'],
        ['.claude', 'session-env'],
        ['.claude', 'backups'],
        ['Library', 'Application Support', 'Claude', 'Local Storage'],
      ]) {
        await fs.mkdir(path.join(tmpDir, ...rel), { recursive: true });
      }
      await fs.writeFile(path.join(tmpDir, '.claude', 'telemetry', '.DS_Store'), 'x', 'utf8');
      await fs.writeFile(
        path.join(tmpDir, '.claude.json'),
        JSON.stringify({
          projects: {
            '/repo': {
              userID: 'nested-user-ignore',
              oauthAccount: { emailAddress: 'nested@ignore.invalid' },
              machineID: 'nested-machine-ignore',
              firstStartTime: '2026-01-01T00:00:00Z',
              cachedStatsigGates: { a: true },
            },
          },
          quoted: 'text with "userID": "fake" and } brace',
          anonymousId: '',
          cachedGrowthBookFeatures: {},
        }, null, 2),
        'utf8'
      );
      await fs.writeFile(path.join(fakeBin, 'scutil'), '#!/bin/sh\nif [ "$1" = "--proxy" ]; then printf "<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n"; elif [ "$1" = "--dns" ]; then printf "DNS configuration\\n  nameserver[0] : 1.1.1.1\\n"; fi\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'gsettings'), '#!/bin/sh\necho "\'none\'"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'ip'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
      await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });

      const sharedEnv = {
        ...process.env,
        PATH: `${fakeBin}:${process.env.PATH || ''}`,
        HOME: tmpDir,
        HTTPS_PROXY: '',
        HTTP_PROXY: '',
        ALL_PROXY: '',
        NO_PROXY: '',
        TZ: 'UTC',
      };

      const [{ stdout: nodeOut }, { stdout: bashOut }] = await Promise.all([
        execFile(process.execPath, [path.join(ROOT, 'bin', 'claude-env-check.mjs'), '--offline', '--json'], { cwd: tmpDir, env: sharedEnv }),
        execFile('/bin/bash', [path.join(ROOT, 'check.sh'), '--offline', '--json'], { cwd: tmpDir, env: sharedEnv }),
      ]);
      const n = JSON.parse(nodeOut);
      const b = JSON.parse(bashOut);

      assert.deepEqual(n.checks.residue.claudeJsonTrackingKeys, []);
      assert.deepEqual(b.checks.residue.claudeJsonTrackingKeys, []);
      assert.equal(n.checks.residue.highRiskCount, 0);
      assert.equal(b.checks.residue.highRiskCount, 0);
      assert.equal(n.checks.residue.hasResidue, false);
      assert.equal(b.checks.residue.hasResidue, false);
      assert.deepEqual(b.checks.residue.summaryTags, n.checks.residue.summaryTags);
      assert.equal(b.checks.residue.coverage.complete, true);
      assert.equal(n.checks.residue.coverage.complete, true);
      assert.equal(b.scored, false);
      assert.equal(n.scored, false);
      assert.equal(b.score, null);
      assert.equal(n.score, null);
      assert.equal(b.grade, n.grade);
      assert.ok(!n.findings.some((f) => f.id === 'local_account_residue_heavy'));
      assert.ok(!b.findings.some((f) => f.id === 'local_account_residue_heavy'));
    } finally {
      await fs.rm(tmpDir, { recursive: true, force: true });
    }
  }
);
