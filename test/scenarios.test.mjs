import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { execFile } from 'node:child_process';
import { runEnvCheck } from '../src/index.mjs';
import { failsStrict } from '../src/scoring.mjs';
import { renderTerminalReport } from '../src/render/terminal.mjs';

const cases = JSON.parse(await fs.readFile(new URL('./scenarios.json', import.meta.url)));
const env = { HTTPS_PROXY: 'socks5://127.0.0.1:7891', NO_PROXY: 'localhost,127.0.0.1' };
const metadata = '{"success":true,"ip":"192.0.2.1","country_code":"US","connection":{"asn":7922}}';

function checkIncompleteRisk(output, lang) {
  const expected = lang === 'zh'
    ? ['高风险', '检测不完整', '网页出口', '第三方参考']
    : ['High Risk', 'Incomplete checks', 'Web exit', 'Third-party estimate'];
  for (const label of expected) assert.ok(output.includes(label), 'Missing label ' + label);
  assert.doesNotMatch(output, /web_trace|192\.0\.2\.1/);
}

function compare(report, code, fixture) {
  assert.equal(report.mode, 'proxy');
  assert.equal(report.score, fixture.score);
  assert.equal(report.grade, fixture.grade);
  assert.equal(report.coverage.complete, fixture.complete);
  assert.deepEqual(report.coverage.missing, fixture.missing);
  assert.deepEqual(report.coverage.skipped, ['direct', 'ipv6', 'local_dns']);
  assert.equal(report.checks.egress.active.evidence, fixture.missing.includes('web_trace') ? 'reference' : 'verified');
  assert.equal(report.checks.egress.webApiSplit.code, fixture.split);
  assert.equal(report.checks.dns.leakStatus, 'unverified');
  assert.equal(code, fixture.strict);
  assert.doesNotMatch(JSON.stringify(report), /192\.0\.2\.1/);
}

for (const fixture of cases) {
  test('Node policy · ' + fixture.name, async () => {
    const report = await runEnvCheck({}, {
      env, platform: 'darwin', execFile: async () => ({ stdout: '' }),
      homeDir: '/nonexistent', readFile: async () => '{}', networkInterfaces: () => ({}),
      httpClient: async (url, opts) => {
        assert.equal(opts.proxyUrl, env.HTTPS_PROXY);
        if (opts.method === 'HEAD') return { statusCode: fixture.status, tlsAuthorized: true };
        if (url.startsWith('https://ipwho.is/')) return { statusCode: 200, body: metadata };
        const loc = url.includes('claude.ai') ? fixture.web : fixture.api;
        return { statusCode: 200, body: 'ip=192.0.2.1\nloc=' + loc + '\ncolo=SJC' };
      },
    });
    compare(report, Number(failsStrict(report)), fixture);
    if (!fixture.complete && fixture.grade === 'high_risk') {
      for (const lang of ['zh', 'en']) {
        checkIncompleteRisk(renderTerminalReport(report, { lang, noColor: true }), lang);
      }
    }
  });
}

test('Bash policy · same response matrix and strict exit codes', { skip: process.platform === 'win32' }, async (t) => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-matrix-'));
  t.after(() => fs.rm(dir, { recursive: true, force: true }));
  const stub = (name, body) => fs.writeFile(path.join(dir, name), '#!/bin/sh\n' + body, { mode: 0o755 });
  for (const name of ['uname', 'scutil', 'netstat', 'gsettings', 'ip', 'ifconfig', 'dig', 'nslookup', 'dscacheutil', 'getent', 'security']) {
    await stub(name, name === 'uname' ? 'echo Darwin' : name === 'security' ? 'exit 44' : 'exit 0');
  }
  await stub('curl', `case "$*" in
    *" -I "*) printf '%s 0.010' "$STATUS" ;;
    *claude.ai/cdn*) printf 'ip=192.0.2.1\\nloc=%s\\ncolo=SJC\\n' "$WEB" ;;
    *api.anthropic.com/cdn*) printf 'ip=192.0.2.1\\nloc=%s\\ncolo=SJC\\n' "$API" ;;
    *ipwho.is/*) printf '%s' '${metadata}' ;;
    *) exit 7 ;;
  esac`);
  for (const fixture of cases) {
    const result = await promisify(execFile)('/bin/bash', [
      path.resolve(import.meta.dirname, '../check.sh'), '--json', '--strict',
    ], {
      cwd: dir, env: { ...env, HOME: dir, PATH: dir + ':/usr/bin:/bin', TZ: 'UTC',
        STATUS: fixture.status, WEB: fixture.web, API: fixture.api },
    }).catch(error => error);
    assert.equal(result.stderr, '');
    compare(JSON.parse(result.stdout), result.code || 0, fixture);
  }

  for (const lang of ['zh', 'en']) {
    const result = await promisify(execFile)('/bin/bash', [
      path.resolve(import.meta.dirname, '../check.sh'), '--no-color', '--lang', lang,
    ], {
      cwd: dir, env: { ...env, HOME: dir, PATH: dir + ':/usr/bin:/bin', TZ: 'UTC',
        STATUS: 403, WEB: '', API: 'CN' },
    });
    checkIncompleteRisk(result.stdout, lang);
  }
  await stub('scutil', 'if [ "$1" = --dns ]; then echo "nameserver[0] : 223.5.5.5"; fi');
  await stub('dscacheutil', 'echo "ip_address: 198.18.0.2"; if [ "$MIXED" = 1 ]; then echo "ip_address: 192.0.2.2"; fi');
  for (const mixed of [0, 1]) {
    const result = await promisify(execFile)('/bin/bash', [
      path.resolve(import.meta.dirname, '../check.sh'), '--json', '--full',
    ], {
      cwd: dir, env: { ...env, HOME: dir, PATH: dir + ':/usr/bin:/bin', TZ: 'UTC',
        CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1',
        STATUS: 403, WEB: 'US', API: 'US', MIXED: mixed },
    });
    const report = JSON.parse(result.stdout);
    assert.equal(report.checks.dns.leakStatus, mixed ? 'domestic_resolver' : 'fakeip_domestic_underlying');
    assert.equal(report.checks.ipv6.code, 'ipv6_unverified');
    assert.deepEqual(report.coverage.missing, ['dns', 'ipv6']);
  }
});
