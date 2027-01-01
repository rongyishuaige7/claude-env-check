import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { promisify } from 'node:util';
import { displayWidth, stripAnsi } from '../src/render/display-width.mjs';

const execFile = promisify(execFileCb);
const SCRIPT_PATH = path.resolve(import.meta.dirname, '..', 'check.sh');

test('check.sh passes /bin/bash -n syntax validation', { skip: process.platform === 'win32' }, async () => {
  await execFile('/bin/bash', ['-n', SCRIPT_PATH]);
});

test('check.sh offline renders 74-column aligned box in zh and en without leaking secrets', { skip: process.platform === 'win32' }, async () => {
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

    const pkgVersion = JSON.parse(await fs.readFile(path.resolve(import.meta.dirname, '..', 'package.json'), 'utf8')).version;
    const { stdout: verOut } = await execFile('/bin/bash', [SCRIPT_PATH, '--version'], { env: testEnv });
    assert.equal(verOut.trim(), pkgVersion);
    const { stdout: helpOut } = await execFile('/bin/bash', [SCRIPT_PATH, '--help'], { env: testEnv });
    assert.ok(helpOut.includes('--cleanup-check'));
    assert.ok(helpOut.includes('--watch'));
  } finally {
    await fs.rm(tmpHome, { recursive: true, force: true });
  }
});

test('check.sh --cleanup-check renders 74-column box in zh/en, outputs valid JSON, and NEVER leaks secret values', { skip: process.platform === 'win32' }, async () => {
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

test('check.sh regression: NO_PROXY=* glob safety, macOS scutil BSD awk parsing, @ in proxy password, and whitespace secrets', { skip: process.platform === 'win32' }, async () => {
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
      assert.equal(macParsed.checks.proxy.code, 'unverified');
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

test('check.sh online (mocked curl/DNS): socks5h rewrite, proxy hijack suppression, env_proxy_unreachable, ipv6_unknown_region, and api.ipapi.is HTTPS fallback', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-online-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const projDir = path.join(tmpDir, 'project');
  const curlLog = path.join(tmpDir, 'curl.log');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.mkdir(path.join(projDir, '.claude'), { recursive: true });
    await fs.writeFile(
      path.join(projDir, '.claude', 'settings.json'),
      JSON.stringify({ env: { ANTHROPIC_BASE_URL: 'https://proj-gw.example.com/v1', CLAUDE_CODE_USE_BEDROCK: 'FALSE' } }),
      'utf8'
    );

    // Mock DNS resolver returning poisoned 127.0.0.1 locally
    for (const cmd of ['dscacheutil', 'getent', 'nslookup']) {
      await fs.writeFile(
        path.join(fakeBin, cmd),
        cmd === 'dscacheutil'
          ? '#!/bin/sh\necho "ip_address: 127.0.0.1"\n'
          : cmd === 'getent'
            ? '#!/bin/sh\necho "127.0.0.1 STREAM claude.ai"\n'
            : '#!/bin/sh\necho "Server: 1.1.1.1"\necho "Address: 1.1.1.1#53"\necho "Address: 127.0.0.1"\n',
        { mode: 0o755 }
      );
    }
    await fs.writeFile(path.join(fakeBin, 'dig'), '#!/bin/sh\necho "\\"ns\\" \\"1.1.1.1\\""\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ip'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });

    // Scenario A: socks5:// env proxy -> must be rewritten to socks5h://, local DNS poison suppressed when proxy HTTPS succeeds
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
echo "$*" >> "${curlLog}"
proxy=""
is_head=0
is_v6=0
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -x) proxy="$2"; shift 2 ;;
    -I) is_head=1; shift ;;
    -6) is_v6=1; shift ;;
    -w|-o|--max-time|--noproxy) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
if [ "$is_v6" -eq 1 ]; then
  exit 7
fi
if [ "$is_head" -eq 1 ]; then
  printf '200 0.120'
  exit 0
fi
case "$url" in
  https://claude.ai/cdn-cgi/trace|https://api.anthropic.com/cdn-cgi/trace)
    if [ -n "$proxy" ]; then
      printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\nwarp=off\\n'
    else
      printf 'ip=114.80.10.5\\nloc=CN\\ncolo=SHA\\nwarp=off\\n'
    fi
    exit 0
    ;;
  https://ipwho.is/73.15.20.10)
    printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast Cable","isp":"Comcast"}}'
    exit 0
    ;;
  https://ipwho.is/1.1.1.1)
    printf '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"asn":13335,"org":"Cloudflare"}}'
    exit 0
    ;;
esac
exit 22
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n'
elif [ "$1" = "--dns" ]; then
  printf 'DNS configuration\\n  nameserver[0] : 1.1.1.1\\nDNS configuration (for scoped queries)\\n  nameserver[0] : 223.5.5.5\\n'
fi
`,
      { mode: 0o755 }
    );
    await fs.writeFile(path.join(fakeBin, 'gsettings'), '#!/bin/sh\necho "\'none\'"\n', { mode: 0o755 });

    const envA = {
      ...process.env,
      PATH: `${fakeBin}:${process.env.PATH || ''}`,
      HOME: tmpDir,
      HTTPS_PROXY: 'http://127.0.0.1:7890',
      https_proxy: '',
      HTTP_PROXY: '',
      http_proxy: '',
      ALL_PROXY: 'socks5://127.0.0.1:7891',
      all_proxy: '',
      NO_PROXY: 'localhost,127.0.0.1',
      no_proxy: '',
      ANTHROPIC_BASE_URL: '',
      ANTHROPIC_API_KEY: '',
      ANTHROPIC_AUTH_TOKEN: '',
      NODE_TLS_REJECT_UNAUTHORIZED: '',
      CLAUDE_CODE_USE_BEDROCK: 'FALSE',
      CLAUDE_CODE_USE_VERTEX: '',
      CLAUDE_CODE_USE_FOUNDRY: '',
    };

    for (const args of [['--offline', '--watch'], ['--offline', '--full']]) {
      await assert.rejects(execFile('/bin/bash', [SCRIPT_PATH, ...args, '--count', '1'], { env: envA }));
    }
    const noProxy = { ...envA, HTTPS_PROXY: '', ALL_PROXY: '' };
    const local = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: projDir, env: noProxy });
    assert.equal(JSON.parse(local.stdout).coverage.complete, false);
    await assert.rejects(execFile('/bin/bash', [SCRIPT_PATH, '--watch', '--strict', '--json', '--count', '1'],
      { env: noProxy }), e => e.code === 1 && JSON.parse(e.stdout).state === 'proxy_down');
    await assert.rejects(fs.access(curlLog));
    const safe = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: projDir, env: { ...envA, NO_PROXY: '*' } });
    const safeReport = JSON.parse(safe.stdout);
    assert.equal(safeReport.mode, 'proxy');
    assert.equal(safeReport.checks.egress.active.evidence, 'verified');
    assert.equal(safeReport.checks.proxy.code, 'no_proxy_bypass');
    const calls = (await fs.readFile(curlLog, 'utf8')).trim().split('\n');
    assert.ok(calls.length >= 4 && calls.every(line => line.startsWith('-q --noproxy  ') && line.includes(' -x ')));

    // First verify socks5:// alone gets rewritten to socks5h://
    const { stdout: jsonSocks } = await execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json'], {
      cwd: projDir,
      env: { ...envA, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1', HTTPS_PROXY: 'socks5://127.0.0.1:7891', ALL_PROXY: '' },
    });
    const parsedSocks = JSON.parse(jsonSocks);
    const curlArgsText = await fs.readFile(curlLog, 'utf8');
    assert.ok(curlArgsText.includes('-x socks5h://127.0.0.1:7891'), `Expected socks5h:// rewrite, got:\n${curlArgsText}`);
    assert.ok(!curlArgsText.includes('-x socks5://'), 'Must never pass raw socks5:// to curl');
    assert.equal(parsedSocks.checks.dns.hasHijack, false, 'Local DNS poison must be suppressed when explicit proxy HTTPS succeeds');
    assert.equal(parsedSocks.checks.dns.systemDnsHasDomestic, false, 'Scoped 223.5.5.5 must be ignored when unscoped 1.1.1.1 exists');
    assert.equal(parsedSocks.checks.egress.active.asnProfile.type, 'residential');
    assert.equal(parsedSocks.checks.egress.webApiSplit.code, 'aligned');
    assert.ok(Array.isArray(parsedSocks.deductions));
    assert.ok(Array.isArray(parsedSocks.checks.proxy.envConflicts));
    assert.ok(Array.isArray(parsedSocks.checks.env.cloudProviderOverrides));
    assert.equal(parsedSocks.checks.env.cloudProviderOverrides.length, 0);
    assert.ok(parsedSocks.findings.some((f) => f.id === 'claude_custom_base_url'));

    // Adjacent loopback dual-port (7890 http + 7891 socks5) must NOT trigger env var conflict
    const { stdout: jsonDual } = await execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json'], {
      cwd: projDir,
      env: { ...envA, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' },
    });
    const parsedDual = JSON.parse(jsonDual);
    assert.deepEqual(parsedDual.checks.proxy.envConflicts, []);

    // Scenario B: envProxy unreachable while systemProxy works + api.ipapi.is HTTPS fallback + ipv6_unknown_region
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  cat <<'EOF'
<dictionary> {
  ExcludeSimpleHostnames : 1
  ExceptionsList : <array> {
    0 : 127.0.0.1
  }
  HTTPEnable : 1
  HTTPPort : 7890
  HTTPProxy : 127.0.0.1
  HTTPSEnable : 1
  HTTPSPort : 7890
  HTTPSProxy : 127.0.0.1
}
EOF
elif [ "$1" = "--dns" ]; then
  printf 'DNS configuration\\n  nameserver[0] : 1.1.1.1\\n'
fi
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'gsettings'),
      `#!/bin/sh
case "$*" in
  *"proxy mode"*) echo "'manual'" ;;
  *"proxy.https host"*|*"proxy.http host"*) echo "'127.0.0.1'" ;;
  *"proxy.https port"*|*"proxy.http port"*) echo "7890" ;;
  *"ignore-hosts"*) echo "['localhost', '127.0.0.1']" ;;
  *) echo "''" ;;
esac
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
proxy=""
is_head=0
is_v6=0
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -x) proxy="$2"; shift 2 ;;
    -I) is_head=1; shift ;;
    -6) is_v6=1; shift ;;
    -w|-o|--max-time|--noproxy) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
if [ "$proxy" = "http://127.0.0.1:9999" ]; then
  exit 7
fi
if [ "$is_v6" -eq 1 ]; then
  case "$url" in
    https://api6.ipify.org*) printf '{"ip":"2606:4700::1"}'; exit 0 ;;
    *) exit 7 ;;
  esac
fi
if [ "$is_head" -eq 1 ]; then
  printf '200 0.100'
  exit 0
fi
case "$url" in
  https://claude.ai/cdn-cgi/trace|https://api.anthropic.com/cdn-cgi/trace)
    printf 'ip=198.51.100.77\\nloc=US\\ncolo=LAX\\nwarp=off\\n'
    exit 0
    ;;
  https://ipwho.is/198.51.100.77)
    printf '{"success":true,"ip":"198.51.100.77","country_code":"US","connection":{"asn":64512,"org":"Example Cloudless","isp":"Example Net"}}'
    exit 0
    ;;
  https://api.ipquery.io/*)
    exit 22
    ;;
  https://api.ipapi.is/*)
    echo "fallback-used" >> "${curlLog}"
    printf '{"asn":{"asn":64512,"org":"Example Telecom"},"company":{"name":"Example Telecom"},"is_datacenter":true}'
    exit 0
    ;;
  https://ipwho.is/1.1.1.1)
    printf '{"success":true,"ip":"1.1.1.1","country_code":"US"}'
    exit 0
    ;;
esac
exit 22
`,
      { mode: 0o755 }
    );

    const { stdout: jsonB } = await execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json'], {
      cwd: projDir,
      env: { ...envA, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1', HTTPS_PROXY: 'http://127.0.0.1:9999', ALL_PROXY: '' },
    });
    const parsedB = JSON.parse(jsonB);
    assert.match(await fs.readFile(curlLog, 'utf8'), /fallback-used/);
    assert.equal(parsedB.checks.proxy.code, 'env_proxy_unreachable');
    assert.equal(parsedB.checks.proxy.loopbackMissing, false);
    assert.ok(parsedB.findings.some((f) => f.id === 'proxy_env_unreachable'));
    assert.equal(parsedB.checks.egress.active.asnType, 'datacenter', 'HTTPS api.ipapi.is is_datacenter must not be overridden by weak Telecom keyword');
    assert.equal(parsedB.checks.ipv6.code, 'ipv6_unknown_region');
    assert.ok(parsedB.findings.some((f) => f.id === 'ipv6_unknown_region'));

    // Scenario C: --watch refreshes OS system proxy on subsequent ticks (catches direct leak when proxy turns off)
    const tickFile = path.join(tmpDir, 'watch-tick');
    await fs.writeFile(tickFile, '0', 'utf8');
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  n="$(cat "${tickFile}" 2>/dev/null || echo 0)"
  n=$((n + 1))
  echo "$n" > "${tickFile}"
  if [ "$n" -le 1 ]; then
    printf '<dictionary> {\\n  HTTPEnable : 1\\n  HTTPPort : 7890\\n  HTTPProxy : 127.0.0.1\\n  HTTPSEnable : 1\\n  HTTPSPort : 7890\\n  HTTPSProxy : 127.0.0.1\\n}\\n'
  else
    printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n'
  fi
fi
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'gsettings'),
      `#!/bin/sh
if [ "$2" = "org.gnome.system.proxy" ] && [ "$3" = "mode" ]; then
  n="$(cat "${tickFile}" 2>/dev/null || echo 0)"
  n=$((n + 1))
  echo "$n" > "${tickFile}"
  if [ "$n" -le 1 ]; then echo "'manual'"; else echo "'none'"; fi
  exit 0
fi
case "$*" in
  *"host"*) echo "'127.0.0.1'" ;;
  *"port"*) echo "7890" ;;
  *) echo "''" ;;
esac
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
proxy=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -x) proxy="$2"; shift 2 ;;
    -w|-o|--max-time|--noproxy) shift 2 ;;
    *) shift ;;
  esac
done
if [ -n "$proxy" ]; then
  printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n__TIME__=0.100\\n'
else
  printf 'ip=114.80.10.5\\nloc=CN\\ncolo=SHA\\n__TIME__=0.080\\n'
fi
exit 0
`,
      { mode: 0o755 }
    );
    const { stdout: watchOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--full', '--watch', '--interval', '1', '--count', '2', '--json'],
      { cwd: projDir, env: { ...envA, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1', HTTPS_PROXY: '', ALL_PROXY: '' } }
    );
    const watchEvents = watchOut.trim().split('\n').map((l) => JSON.parse(l));
    assert.equal(watchEvents.length, 2);
    assert.equal(watchEvents[0].state, 'ok');
    assert.equal(watchEvents[1].state, 'leak', 'Disabling OS system proxy on tick 2 must report direct leak, not false blocked');

    // Mutual exclusion: --watch + --cleanup-check must fail
    await assert.rejects(
      () => execFile('/bin/bash', [SCRIPT_PATH, '--watch', '--cleanup-check'], { env: envA }),
      /cannot be combined/
    );
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('Bash settings parsing, loopback, proxy redaction and incomplete process audit', { skip: process.platform === 'win32' }, async () => {
  const home = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-safe-'));
  try {
    await fs.mkdir(path.join(home, '.claude'));
    const env = { PATH: home + ':' + process.env.PATH, HOME: home, NO_PROXY: 'localhost,127.0.0.8',
      HTTPS_PROXY: 'http://user:sentinel@127.0.0.1:7890/sentinel?key=sentinel',
      NODE_TLS_REJECT_UNAUTHORIZED: '0', CLAUDE_CODE_USE_BEDROCK: 'true' };
    const settings = path.join(home, '.claude', 'settings.json');
    const run = () => execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--json'], { env, cwd: home });
    await fs.writeFile(settings, JSON.stringify({ env: { ANTHROPIC_BASE_URL: 'http://[::1]:8787/sentinel',
      NODE_TLS_REJECT_UNAUTHORIZED: '1', CLAUDE_CODE_USE_BEDROCK: false } }));
    const { stdout } = await run();
    assert.doesNotMatch(stdout, /sentinel/);
    const result = JSON.parse(stdout);
    assert.ok(result.findings.some(f => f.id === 'claude_local_gateway'));
    assert.equal(result.checks.proxy.loopbackMissing, true);
    assert.deepEqual(result.checks.env.cloudProviderOverrides, []);
    assert.equal(result.checks.env.tlsVerificationDisabled, false);
    await fs.writeFile(settings, '{"env":{"missing":}}');
    assert.ok(JSON.parse((await run()).stdout).findings.some(f => f.id === 'claude_settings_parse_error'));
    await fs.writeFile(path.join(home, 'ps'), '#!/bin/sh\nexit 1\n', { mode: 0o755 });
    const audit = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--json'], { env, cwd: home });
    assert.equal(JSON.parse(audit.stdout).coverage.complete, false);
  } finally {
    await fs.rm(home, { recursive: true, force: true });
  }
});

test('check.sh UX polish: TUN probes by default without domestic DNS false penalty, and no-proxy mode renders -- / 100 without fake full bar', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-ux-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const curlLog = path.join(tmpDir, 'curl.log');
  const gwServer = net.createServer();
  await new Promise((resolve) => gwServer.listen(0, '127.0.0.1', resolve));
  const gwPort = gwServer.address().port;
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.mkdir(path.join(tmpDir, '.claude'), { recursive: true });
    await fs.writeFile(
      path.join(tmpDir, '.claude', 'settings.json'),
      JSON.stringify({ env: { ANTHROPIC_BASE_URL: `http://127.0.0.1:${gwPort}` } }),
      'utf8'
    );
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--dns" ]; then
  printf 'resolver #1\\n  nameserver[0] : 223.5.5.5\\n'
else
  printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n'
fi
`,
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'netstat'),
      '#!/bin/sh\nprintf "default 198.18.0.1 UGSc utun1024\\n"\n',
      { mode: 0o755 }
    );
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
echo "$*" >> "${curlLog}"
case "$*" in
  *" -I "*) printf '403 0.120'; exit 0 ;;
  *claude.ai/cdn-cgi/trace*|*api.anthropic.com/cdn-cgi/trace*) printf 'ip=107.148.216.65\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/107.148.216.65*) printf '{"success":true,"ip":"107.148.216.65","country_code":"US","connection":{"asn":54600,"org":"PEG TECH INC"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );

    const cleanEnv = {
      PATH: `${fakeBin}:/usr/bin:/bin`,
      HOME: tmpDir,
      TZ: 'UTC',
      HTTPS_PROXY: '',
      https_proxy: '',
      HTTP_PROXY: '',
      http_proxy: '',
      ALL_PROXY: '',
      all_proxy: '',
      NO_PROXY: '',
      no_proxy: '',
    };

    // 1) Default proxy mode with partial Fake-IP-only TUN route OR full TUN route: 0 curl calls (strict zero-direct!)
    await fs.writeFile(
      path.join(fakeBin, 'netstat'),
      '#!/bin/sh\nprintf "default 192.168.1.1 UGSc en0\\n198.18/15 198.18.0.1 UGSc utun1024\\n"\n',
      { mode: 0o755 }
    );
    await fs.writeFile(curlLog, '', 'utf8');
    const { stdout: partialJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--json'], {
      cwd: tmpDir,
      env: cleanEnv,
    });
    const partialParsed = JSON.parse(partialJson);
    assert.equal(partialParsed.checks.proxy.tunActive, false);
    assert.equal(partialParsed.checks.egress.activeSource, 'unverified');
    assert.equal((await fs.readFile(curlLog, 'utf8')).trim(), '', 'Partial Fake-IP-only TUN must send 0 curl requests even with --tun');

    await fs.writeFile(
      path.join(fakeBin, 'netstat'),
      '#!/bin/sh\nprintf "default 198.18.0.1 UGSc utun1024\\n"\n',
      { mode: 0o755 }
    );
    await fs.writeFile(curlLog, '', 'utf8');
    const { stdout: defTunJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], {
      cwd: tmpDir,
      env: cleanEnv,
    });
    const defTunParsed = JSON.parse(defTunJson);
    assert.equal(defTunParsed.mode, 'proxy');
    assert.equal(defTunParsed.checks.proxy.tunActive, true);
    assert.equal(defTunParsed.checks.egress.activeSource, 'unverified');
    assert.equal((await fs.readFile(curlLog, 'utf8')).trim(), '', 'Default proxy mode must send 0 curl requests even with active TUN');

    // 2) Explicit --tun mode with full default TUN + domestic OS DNS: probes IPv4-pinned via TUN without domestic DNS false penalty
    await fs.writeFile(curlLog, '', 'utf8');
    const { stdout: jsonOut, stderr: jsonErr } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--json'], {
      cwd: tmpDir,
      env: cleanEnv,
    });
    assert.equal(jsonErr, '');
    const parsed = JSON.parse(jsonOut);
    assert.equal(parsed.mode, 'tun');
    assert.equal(parsed.checks.egress.activeSource, 'tun_proxy');
    assert.equal(parsed.checks.egress.active.evidence, 'verified');
    assert.equal(parsed.checks.proxy.status, 'pass');
    assert.equal(parsed.checks.dns.leakStatus, 'unverified');
    assert.equal(parsed.checks.dns.status, 'pass');
    assert.equal(parsed.score, 60);
    assert.deepEqual(parsed.scoreCap, { value: 60, reason: 'relay_vps' });
    assert.ok(parsed.findings.some((f) => f.id === 'egress_relay_vps_asn' && f.deduction === 35));
    assert.ok(!parsed.findings.some((f) => f.id === 'dns_domestic_resolver'));
    const tunCurlLines = (await fs.readFile(curlLog, 'utf8')).trim().split('\n').filter(Boolean);
    assert.ok(tunCurlLines.length > 0 && tunCurlLines.every((l) => /(?:^| )-4(?: |$)/.test(l)), `Every unproxied --tun curl call must pass -4:\n${tunCurlLines.join('\n')}`);

    const { stdout: tunCard } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--no-color'], {
      cwd: tmpDir,
      env: cleanEnv,
    });
    assert.ok(tunCard.includes(' 60 / 100') && tunCard.includes('中风险（高危出口封顶 60）'), `Expected capped 60/100 relay VPS card:\n${tunCard}`);
    assert.ok(tunCard.includes(`OS=关 | ENV=关 | TUN=开 · 本地网关 127.0.0.1:${gwPort} (监听中)`), `Expected compact TUN + local gw proxy line:\n${tunCard}`);
    assert.ok(!tunCard.includes('检测不完整'), `Healthy local gw alone must not show noisy incomplete banner:\n${tunCard}`);
    assert.ok(tunCard.includes('未核验项: 上游链路'), `Uncapped medium_risk with local gw must show quiet upstream unverified note:\n${tunCard}`);
    assert.ok(tunCard.includes('○ 跳过  IPv6 裸连泄露'), `Expected SKIP badge on proxy-mode IPv6:\n${tunCard}`);
    assert.ok(tunCard.includes('● 正常  代理分流一致性'), `Expected PASS badge on active TUN:\n${tunCard}`);
    assert.ok(tunCard.includes('扣分项与修复建议') && tunCard.includes('补充提示（不扣分）'), `Expected split findings groups:\n${tunCard}`);
    for (const [idx, line] of tunCard.trimEnd().split('\n').entries()) {
      assert.equal(displayWidth(line), 74, `TUN line ${idx + 1} width mismatch: ${line}`);
    }

    // 3) No proxy & no TUN: zero curl calls, renders -- / 100 empty bar without fake 100/100 or lone upstream missing
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\nprintf "default 192.168.1.1 UGSc en0\\n"\n', { mode: 0o755 });
    await fs.writeFile(curlLog, '', 'utf8');
    const { stdout: noNetCard, stderr: noNetErr } = await execFile('/bin/bash', [SCRIPT_PATH, '--no-color'], {
      cwd: tmpDir,
      env: cleanEnv,
    });
    assert.equal(noNetErr, '');
    const callsNoNet = (await fs.readFile(curlLog, 'utf8')).trim();
    assert.equal(callsNoNet, '', `No-proxy/no-TUN mode must not invoke curl, got: ${callsNoNet}`);
    assert.ok(noNetCard.includes(' -- / 100'), `Expected -- / 100 when network skipped:\n${noNetCard}`);
    assert.ok(noNetCard.includes('░░░░░░░░░░░░░░░░'), `Expected empty progress bar:\n${noNetCard}`);
    assert.ok(!noNetCard.includes('100 / 100') && !noNetCard.includes('████████████████'), `Must not show misleading 100/100 bar:\n${noNetCard}`);
    assert.ok(noNetCard.includes('未做网络检测'), `Expected network skipped badge:\n${noNetCard}`);
    assert.ok(noNetCard.includes('○ 提示  代理分流一致性'), `Expected INFO badge on unverified proxy:\n${noNetCard}`);
    assert.ok(!noNetCard.includes('上游链路'), `Must not show dangling upstream missing label when network skipped:\n${noNetCard}`);
    for (const [idx, line] of noNetCard.trimEnd().split('\n').entries()) {
      assert.equal(displayWidth(line), 74, `No-net line ${idx + 1} width mismatch: ${line}`);
    }
  } finally {
    await new Promise((resolve) => gwServer.close(resolve));
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh audit fixes: refused proxy short-circuits Phase 2, API CN probed on web 503 with details, Fake-IP+US resolver stays clean, localized watch errors', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-audit-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const curlLog = path.join(tmpDir, 'curl.log');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--dns" ]; then
  printf 'resolver #1\\n  nameserver[0] : 223.5.5.5\\n'
else
  printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n'
fi
`,
      { mode: 0o755 }
    );
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'dscacheutil'), '#!/bin/sh\necho "ip_address: 198.18.0.10"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'dig'), '#!/bin/sh\necho "\\"ns\\" \\"1.1.1.1\\""\n', { mode: 0o755 });

    const baseEnv = {
      PATH: `${fakeBin}:/usr/bin:/bin`,
      HOME: tmpDir,
      TZ: 'UTC',
      HTTPS_PROXY: 'http://127.0.0.1:7890',
      NO_PROXY: 'localhost,127.0.0.1',
    };

    // 1) Refused proxy (curl exit 7): Phase 2 must short-circuit with only 1 curl call & non-empty finding detail
    await fs.writeFile(path.join(fakeBin, 'curl'), `#!/bin/sh\necho "$*" >> "${curlLog}"\nexit 7\n`, { mode: 0o755 });
    const { stdout: refJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: tmpDir, env: baseEnv });
    const refReport = JSON.parse(refJson);
    const curlCalls = (await fs.readFile(curlLog, 'utf8')).trim().split('\n').filter(Boolean);
    assert.equal(curlCalls.length, 1, `Expected refused proxy to stop after 1 curl call, got ${curlCalls.length}: ${curlCalls.join(' | ')}`);
    const envUnreach = refReport.findings.find((f) => f.id === 'proxy_env_unreachable');
    assert.ok(envUnreach && envUnreach.detail.length > 0, 'proxy_env_unreachable must have non-empty detail');

    // 2) Web + fallbacks return HTTP 503 (exit 22, non-refused) while api.anthropic.com returns CN -> catch high_risk with detail
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
case "$*" in
  *api.anthropic.com/cdn-cgi/trace*) printf 'ip=114.80.10.5\\nloc=CN\\ncolo=SHA\\n'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );
    const { stdout: apiCnJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: tmpDir, env: baseEnv });
    const apiCn = JSON.parse(apiCnJson);
    assert.equal(apiCn.grade, 'high_risk');
    assert.equal(apiCn.checks.egress.status, 'fail');
    const unsup = apiCn.findings.find((f) => f.id === 'egress_unsupported_region');
    assert.ok(unsup && unsup.detail.includes('CN') && unsup.fix.length > 0, `Expected detailed secondary egress_unsupported_region: ${JSON.stringify(unsup)}`);

    // 3) Full mode: Fake-IP + domestic OS DNS + verified US resolver -> leakStatus must be clean
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
case "$*" in
  *" -6 "*) exit 7 ;;
  *" -I "*) printf '403 0.120'; exit 0 ;;
  *claude.ai/cdn-cgi/trace*|*api.anthropic.com/cdn-cgi/trace*) printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
  *ipwho.is/1.1.1.1*) printf '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"asn":13335,"org":"Cloudflare"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );
    const { stdout: cleanDnsJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json'], {
      cwd: tmpDir,
      env: { ...baseEnv, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' },
    });
    const cleanDns = JSON.parse(cleanDnsJson);
    assert.equal(cleanDns.checks.dns.leakStatus, 'clean');
    assert.equal(cleanDns.checks.dns.status, 'pass');

    // 4) Watch mode localized proxy_down output in zh (no hardcoded English "Proxy unavailable")
    const { stdout: watchZh } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--watch', '--count', '1', '--no-color'],
      { cwd: tmpDir, env: { ...baseEnv, HTTPS_PROXY: '', HTTP_PROXY: '', ALL_PROXY: '' } }
    );
    assert.ok(watchZh.includes('无可用代理'), `Expected localized 无可用代理 in watch output:\n${watchZh}`);
    assert.ok(watchZh.includes('PROXY_DOWN'), `Expected uppercase PROXY_DOWN in watch output:\n${watchZh}`);
    assert.ok(!watchZh.includes('Proxy unavailable'), `Watch zh output should not leak English label:\n${watchZh}`);
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh v0.5.0: 6th residue row & deep --cleanup-check detect tracking keys (zero value leak), telemetry/projects, Keychain without -w, and Desktop storage', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-residue-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const secLog = path.join(tmpDir, 'security.log');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.mkdir(path.join(tmpDir, '.claude', 'telemetry'), { recursive: true });
    await fs.writeFile(path.join(tmpDir, '.claude', 'telemetry', 'event.json'), '{}', 'utf8');
    await fs.mkdir(path.join(tmpDir, '.claude', 'projects', 'p1'), { recursive: true });
    await fs.mkdir(path.join(tmpDir, '.claude', 'projects', 'p2'), { recursive: true });
    await fs.mkdir(path.join(tmpDir, '.claude', 'projects', '.dot'), { recursive: true });
    await fs.writeFile(
      path.join(tmpDir, '.claude.json'),
      JSON.stringify({
        userID: 'secret-uuid-DO-NOT-LEAK',
        anonymousId: '',
        oauthAccount: { emailAddress: 'banned@secret.invalid' },
        cachedStatsigGates: {},
        firstStartTime: '2026-01-01T00:00:00Z',
      }, null, 2),
      'utf8'
    );
    const deskDir = path.join(tmpDir, 'Library', 'Application Support', 'Claude');
    await fs.mkdir(deskDir, { recursive: true });
    await fs.writeFile(path.join(deskDir, 'Cookies'), 'secret-cookie', 'utf8');

    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'scutil'), '#!/bin/sh\nprintf "<dictionary> {\\n  HTTPEnable : 0\\n}\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'security'),
      `#!/bin/sh
echo "$*" >> "${secLog}"
case "$*" in
  *"Claude Code-credentials"*) printf 'keychain: "login"\\n    "svce"<blob>="Claude Code-credentials"\\n'; exit 0 ;;
  *) exit 44 ;;
esac
`,
      { mode: 0o755 }
    );

    const env = { PATH: `${fakeBin}:/usr/bin:/bin`, HOME: tmpDir, TZ: 'UTC' };

    // 1) Main check offline JSON + 6th row card
    const { stdout: mainJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--json'], { cwd: tmpDir, env });
    assert.ok(!mainJson.includes('DO-NOT-LEAK') && !mainJson.includes('banned@secret.invalid'));
    const m = JSON.parse(mainJson);
    assert.equal(m.checks.residue.hasResidue, true);
    assert.equal(m.checks.residue.status, 'warn');
    assert.deepEqual(m.checks.residue.claudeJsonTrackingKeys, ['userID', 'oauthAccount', 'firstStartTime']);
    assert.ok(m.checks.residue.telemetryAndSessions.some((i) => i.kind === 'projects' && i.projectCount === 2));
    assert.ok(m.checks.residue.osCredentials.some((c) => c.item === 'Claude Code-credentials' && c.exists === true));
    assert.ok(m.checks.residue.desktopStorage.some((d) => d.name === 'Cookies' && d.exists === true));
    assert.ok(m.findings.some((f) => f.id === 'local_account_residue_heavy' && f.severity === 'warn' && f.deduction === 10));

    const secCalls = await fs.readFile(secLog, 'utf8');
    assert.ok(!secCalls.includes(' -w'), `security must NEVER be invoked with -w: ${secCalls}`);

    for (const langFlag of ['--zh', '--en']) {
      const { stdout: card } = await execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--no-color', langFlag], { cwd: tmpDir, env });
      assert.ok(!card.includes('DO-NOT-LEAK'));
      if (langFlag === '--zh') assert.ok(card.includes('▲ 注意  账号与设备残留'));
      else assert.ok(card.includes('▲ WARN  Account / Device ID'));
      for (const [idx, line] of card.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Main card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // 2) Upgraded --cleanup-check JSON + 74-col box
    const { stdout: cleanJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--json'], { cwd: tmpDir, env });
    assert.ok(!cleanJson.includes('DO-NOT-LEAK') && !cleanJson.includes('banned@secret.invalid'));
    const c = JSON.parse(cleanJson);
    assert.equal(c.clean, false);
    assert.deepEqual(c.claudeJsonTrackingKeys, ['userID', 'oauthAccount', 'firstStartTime']);
    assert.ok(c.osCredentials.some((x) => x.item === 'Claude Code-credentials' && x.exists === true));

    for (const langFlag of ['--zh', '--en']) {
      const { stdout: cleanCard } = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--no-color', langFlag], { cwd: tmpDir, env });
      assert.ok(cleanCard.includes('userID') && cleanCard.includes('oauthAccount'));
      assert.ok(cleanCard.includes('Claude Code-credentials'));
      assert.ok(cleanCard.includes('security delete-generic-password'));
      assert.ok(!cleanCard.includes('DO-NOT-LEAK'));
      for (const [idx, line] of cleanCard.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Deep cleanup card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh v0.6.0: PAC CLI warning, UTC clock skew, aux domain split, shell RC var name-only scan, browser advisory, and watch driftKind', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-v06-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const rcSecret = 'sk-ant-BASH-RC-SECRET-ZERO-LEAK';
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 192.168.1.1 UGSc en0"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });

    // 1) PAC enabled + env OFF + TUN OFF -> pac_ignored_by_cli (-10)
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n  ProxyAutoConfigEnable : 1\\n  ProxyAutoConfigURLString : http://127.0.0.1:7890/pac\\n}\\n'
elif [ "$1" = "--dns" ]; then
  printf 'DNS configuration\\n  nameserver[0] : 1.1.1.1\\n'
fi
`,
      { mode: 0o755 }
    );
    const pacEnv = { PATH: `${fakeBin}:/usr/bin:/bin`, HOME: tmpDir, TZ: 'UTC', HTTPS_PROXY: '', HTTP_PROXY: '', ALL_PROXY: '' };
    const { stdout: pacJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--json'], { cwd: tmpDir, env: pacEnv });
    const pac = JSON.parse(pacJson);
    assert.equal(pac.checks.proxy.code, 'pac_ignored_by_cli');
    assert.equal(pac.checks.proxy.status, 'warn');
    assert.ok(pac.findings.some((f) => f.id === 'proxy_pac_ignored_by_cli' && f.deduction === 10));

    // 2) Online: clock skew (>120s) + aux domain unreachable (assets-proxy.anthropic.com)
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      `#!/bin/sh
if [ "$1" = "--proxy" ]; then
  printf '<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n'
elif [ "$1" = "--dns" ]; then
  printf 'DNS configuration\\n  nameserver[0] : 1.1.1.1\\n'
fi
`,
      { mode: 0o755 }
    );
    const skewedTs = Math.floor(Date.now() / 1000) - 360;
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
case "$*" in
  *assets-proxy.anthropic.com*) printf '503 0.100'; exit 0 ;;
  *" -I "*) printf '403 0.100'; exit 0 ;;
  *cdn-cgi/trace*) printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\nwarp=off\\nts=${skewedTs}.000\\n'; exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );
    const onlineEnv = {
      ...pacEnv,
      HTTPS_PROXY: 'http://127.0.0.1:7890',
      NO_PROXY: 'localhost,127.0.0.1',
    };
    const { stdout: onlineJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: tmpDir, env: onlineEnv });
    const onl = JSON.parse(onlineJson);
    assert.equal(onl.checks.env.clockSkewWarning, true);
    assert.ok(onl.findings.some((f) => f.id === 'system_clock_skew' && f.deduction === 10));
    assert.ok(onl.findings.some((f) => f.id === 'anthropic_aux_domain_issue' && f.deduction === 10));
    assert.ok(onl.checks.dns.auxIssues.some((x) => x.includes('assets-proxy.anthropic.com')));

    // 3) Shell RC var name-only scan (zero value leak) + browser advisory + Chromium 96+ Network/Cookies
    await fs.writeFile(path.join(tmpDir, '.zshrc'), `export ANTHROPIC_API_KEY="${rcSecret}"\n`, 'utf8');
    await fs.mkdir(path.join(tmpDir, 'Library', 'Application Support', 'Google', 'Chrome', 'Default'), { recursive: true });
    await fs.mkdir(path.join(tmpDir, 'Applications', 'AdsPower.app'), { recursive: true });
    await fs.mkdir(path.join(tmpDir, 'Library', 'Application Support', 'Claude', 'Network'), { recursive: true });
    await fs.writeFile(path.join(tmpDir, 'Library', 'Application Support', 'Claude', 'Network', 'Cookies'), 'x', 'utf8');

    const { stdout: cleanJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--json'], { cwd: tmpDir, env: pacEnv });
    assert.ok(!cleanJson.includes(rcSecret), 'Shell RC secret value leaked in check.sh --cleanup-check --json');
    const cl = JSON.parse(cleanJson);
    assert.ok(cl.shellProfileVars.some((v) => v.file === '~/.zshrc' && v.name === 'ANTHROPIC_API_KEY'));
    assert.deepEqual(cl.browserAdvisory.singleProfileBrowsers, ['Chrome']);
    assert.deepEqual(cl.browserAdvisory.antiDetectApps, ['AdsPower']);
    assert.ok(cl.desktopStorage.some((d) => d.name === 'Network/Cookies' && d.exists === true));

    const { stdout: cleanCard } = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--no-color'], { cwd: tmpDir, env: pacEnv });
    assert.ok(!cleanCard.includes(rcSecret), 'Shell RC secret value leaked in check.sh --cleanup-check text');
    assert.ok(cleanCard.includes('ANTHROPIC_API_KEY') && cleanCard.includes('AdsPower'));
    for (const [idx, line] of cleanCard.trimEnd().split('\n').entries()) {
      assert.equal(displayWidth(line), 74, `v0.6.0 cleanup line ${idx + 1} width mismatch: ${line}`);
    }

    // 4) --watch driftKind: ip vs country
    const tickFile = path.join(tmpDir, 'v06-tick');
    await fs.writeFile(tickFile, '0', 'utf8');
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
n="$(cat "${tickFile}" 2>/dev/null || echo 0)"
n=$((n + 1))
echo "$n" > "${tickFile}"
if [ "$n" -eq 1 ]; then
  printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n__TIME__=0.080\\n'
elif [ "$n" -eq 2 ]; then
  printf 'ip=73.15.20.99\\nloc=US\\ncolo=SJC\\n__TIME__=0.090\\n'
else
  printf 'ip=45.76.10.20\\nloc=JP\\ncolo=NRT\\n__TIME__=0.110\\n'
fi
exit 0
`,
      { mode: 0o755 }
    );
    const { stdout: wOut } = await execFile(
      '/bin/bash',
      [SCRIPT_PATH, '--watch', '--interval', '1', '--count', '3', '--json'],
      { cwd: tmpDir, env: onlineEnv }
    );
    const wEvts = wOut.trim().split('\n').map((l) => JSON.parse(l));
    assert.equal(wEvts[0].state, 'ok');
    assert.equal(wEvts[1].state, 'drift');
    assert.equal(wEvts[1].driftKind, 'ip');
    assert.equal(wEvts[2].state, 'drift');
    assert.equal(wEvts[2].driftKind, 'country');
    assert.equal(wEvts[2].fromCountry, 'US');
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh v0.7.0: relay VPS + heavy host residue drops to 55 high_risk, and --tun residential caps cleanly at 85', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-v07-'));
  const fakeBin = path.join(tmpDir, 'bin');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.mkdir(path.join(tmpDir, '.claude', 'statsig'), { recursive: true });
    await fs.writeFile(path.join(tmpDir, '.claude', 'statsig', 'cache.json'), '{}', 'utf8');
    await fs.mkdir(path.join(tmpDir, '.claude', 'projects', 'p1'), { recursive: true });
    await fs.mkdir(path.join(tmpDir, 'Library', 'Application Support', 'Claude', 'Network'), { recursive: true });
    await fs.writeFile(path.join(tmpDir, 'Library', 'Application Support', 'Claude', 'Network', 'Cookies'), 'x', 'utf8');
    await fs.writeFile(
      path.join(tmpDir, '.claude.json'),
      JSON.stringify({ userID: 'v07-u', oauthAccount: { emailAddress: 'v07@example.invalid' }, machineID: 'v07-m' }),
      'utf8'
    );
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'scutil'), '#!/bin/sh\nprintf "<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\nprintf "default 198.18.0.1 UGSc utun4\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\nprintf "en0: flags=8863\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
case "$*" in
  *" -I "*) printf '403 0.120'; exit 0 ;;
  *cdn-cgi/trace*)
    if [ "\${MOCK_ASN:-54600}" = "7922" ]; then
      printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n'
    else
      printf 'ip=107.148.216.65\\nloc=US\\ncolo=SJC\\n'
    fi
    exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast Cable"}}'; exit 0 ;;
  *ipwho.is/107.148.216.65*) printf '{"success":true,"ip":"107.148.216.65","country_code":"US","connection":{"asn":54600,"org":"PEG TECH INC"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );

    const baseEnv = { PATH: `${fakeBin}:/usr/bin:/bin`, HOME: tmpDir, TZ: 'UTC' };

    // 1. AS54600 relay VPS (-35) + heavy unisolated host residue (-10) = 55 high_risk
    const { stdout: j1 } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--json'], { cwd: tmpDir, env: { ...baseEnv, MOCK_ASN: '54600' } });
    const p1 = JSON.parse(j1);
    assert.equal(p1.score, 55);
    assert.equal(p1.grade, 'high_risk');
    assert.equal(p1.scoreCap, null);
    assert.ok(p1.findings.some((f) => f.id === 'egress_relay_vps_asn' && f.deduction === 35));
    assert.ok(p1.findings.some((f) => f.id === 'local_account_residue_heavy' && f.deduction === 10));

    for (const langFlag of ['--zh', '--en']) {
      const { stdout: card1 } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--no-color', langFlag], { cwd: tmpDir, env: { ...baseEnv, MOCK_ASN: '54600' } });
      assert.ok(card1.includes(' 55 / 100'));
      if (langFlag === '--zh') {
        assert.ok(card1.includes('高风险（2 项扣分）'));
        assert.ok(card1.includes('(-35)') && card1.includes('多维宿主机残留 (-10)'));
      } else {
        assert.ok(card1.includes('High Risk (2 issues)'));
        assert.ok(card1.includes('(-35)') && card1.includes('multi-surface traces (-10)'));
      }
      for (const [idx, line] of card1.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `v0.7.0 high_risk (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // 2. Clean residential TUN in --tun mode -> 85 capped (unverified IPv6/DNS)
    const cleanHome = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-v07-clean-'));
    try {
      const { stdout: j2 } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--json'], { cwd: cleanHome, env: { ...baseEnv, HOME: cleanHome, MOCK_ASN: '7922' } });
      const p2 = JSON.parse(j2);
      assert.equal(p2.score, 85);
      assert.equal(p2.grade, 'low_risk');
      assert.deepEqual(p2.scoreCap, { value: 85, reason: 'unverified' });

      for (const langFlag of ['--zh', '--en']) {
        const { stdout: card2 } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--no-color', langFlag], { cwd: cleanHome, env: { ...baseEnv, HOME: cleanHome, MOCK_ASN: '7922' } });
        assert.ok(card2.includes(' 85 / 100'));
        if (langFlag === '--zh') {
          assert.ok(card2.includes('低风险（未全检封顶 85）'));
          assert.ok(card2.includes('默认模式跳过 IPv6/DNS 泄露核验'));
        } else {
          assert.ok(card2.includes('Low Risk (capped 85)'));
          assert.ok(card2.includes('Default mode skips IPv6/DNS leak checks'));
        }
        for (const [idx, line] of card2.trimEnd().split('\n').entries()) {
          assert.equal(displayWidth(line), 74, `v0.7.0 capped 85 (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
        }
      }
    } finally {
      await fs.rm(cleanHome, { recursive: true, force: true });
    }
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh P1-1 & P1-2: full direct IPv4 timeout caps at 85 & fails strict; secondary ref proxy marks system_proxy missing; unscored runs emit scored=false score=null', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-p1-'));
  const fakeBin = path.join(tmpDir, 'bin');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\nprintf "default 198.18.0.1 UGSc utun4\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\nprintf "en0: flags=8863\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'dscacheutil'), '#!/bin/sh\necho "ip_address: 160.79.104.10"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'dig'), '#!/bin/sh\necho "\\"ns\\" \\"1.1.1.1\\""\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      '#!/bin/sh\nif [ "$1" = "--dns" ]; then printf "nameserver[0] : 1.1.1.1\\n"; else printf "<dictionary> {\\n  HTTPEnable : 0\\n}\\n"; fi\n',
      { mode: 0o755 }
    );
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
proxy=""
is_head=0
is_v6=0
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -x) proxy="$2"; shift 2 ;;
    -I) is_head=1; shift ;;
    -6) is_v6=1; shift ;;
    -w|-o|--max-time|--noproxy) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
[ "$is_v6" -eq 1 ] && exit 7
if [ -z "$proxy" ]; then exit 28; fi
if [ "$proxy" = "http://127.0.0.1:7890" ]; then
  case "$url" in
    https://ipwho.is/*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
    *) exit 22 ;;
  esac
fi
if [ "$is_head" -eq 1 ]; then printf '403 0.080'; exit 0; fi
case "$url" in
  *cdn-cgi/trace*) printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
  *ipwho.is/1.1.1.1*) printf '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"asn":13335,"org":"Cloudflare"}}'; exit 0 ;;
esac
exit 22
`,
      { mode: 0o755 }
    );

    const baseEnv = { PATH: `${fakeBin}:/usr/bin:/bin`, HOME: tmpDir, TZ: 'UTC', HTTPS_PROXY: '', HTTP_PROXY: '', ALL_PROXY: '', NO_PROXY: '' };

    // 1) Unscored offline & no-proxy runs emit scored=false, score=null, grade=unscored
    const { stdout: offJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--json'], { cwd: tmpDir, env: baseEnv });
    const off = JSON.parse(offJson);
    assert.equal(off.scored, false);
    assert.equal(off.score, null);
    assert.equal(off.grade, 'unscored');

    const { stdout: noProxyJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--json'], { cwd: tmpDir, env: baseEnv });
    const noP = JSON.parse(noProxyJson);
    assert.equal(noP.scored, false);
    assert.equal(noP.score, null);
    assert.equal(noP.grade, 'unscored');

    // 2) --full with direct IPv4 timeout -> direct missing, score capped 85, --strict exits 1
    const fullErr = await execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json', '--strict'], {
      cwd: tmpDir,
      env: { ...baseEnv, CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1', HTTPS_PROXY: 'http://127.0.0.1:8000', NO_PROXY: 'localhost,127.0.0.1' },
    }).catch((e) => e);
    assert.equal(fullErr.code, 1);
    const fullRep = JSON.parse(fullErr.stdout);
    assert.equal(fullRep.scored, true);
    assert.equal(fullRep.coverage.complete, false);
    assert.ok(fullRep.coverage.missing.includes('direct'), `Missing direct in ${JSON.stringify(fullRep.coverage.missing)}`);
    assert.equal(fullRep.score, 85);
    assert.deepEqual(fullRep.scoreCap, { value: 85, reason: 'unverified' });

    // 3) Dual proxy: system proxy falls back to reference-only -> proxy.code=unverified, system_proxy in missing, --strict exits 1
    await fs.writeFile(
      path.join(fakeBin, 'scutil'),
      '#!/bin/sh\nif [ "$1" = "--proxy" ]; then printf "<dictionary> {\\n  HTTPEnable : 1\\n  HTTPProxy : 127.0.0.1\\n  HTTPPort : 7890\\n  ExcludeSimpleHostnames : 1\\n  ExceptionsList : <array> {\\n    0 : 127.0.0.1\\n  }\\n}\\n"; fi\n',
      { mode: 0o755 }
    );
    const dualErr = await execFile('/bin/bash', [SCRIPT_PATH, '--json', '--strict'], {
      cwd: tmpDir,
      env: { ...baseEnv, HTTPS_PROXY: 'http://127.0.0.1:8000', NO_PROXY: 'localhost,127.0.0.1' },
    }).catch((e) => e);
    assert.equal(dualErr.code, 1);
    const dualRep = JSON.parse(dualErr.stdout);
    assert.equal(dualRep.checks.proxy.code, 'unverified');
    assert.equal(dualRep.coverage.complete, false);
    assert.ok(dualRep.coverage.missing.includes('system_proxy'), `Missing system_proxy in ${JSON.stringify(dualRep.coverage.missing)}`);
    assert.equal(dualRep.score, 85);
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh P1-3 / P1-4 / P2-1: ignores nested JSON keys, ignores empty dirs for heavy-residue penalty, and reports keychain/permission errors', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-residue-harden-'));
  const fakeBin = path.join(tmpDir, 'bin');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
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
          '/work': {
            userID: 'nested-ignore-id',
            oauthAccount: { emailAddress: 'nested@ignore.invalid' },
            machineID: 'nested-ignore-machine',
            firstStartTime: '2026-01-01',
          },
        },
        note: 'escaped \\"quote\\" and } brace "userID": "fake"',
        anonymousId: '',
        cachedStatsigGates: {},
      }, null, 2),
      'utf8'
    );
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'scutil'), '#!/bin/sh\nprintf "<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\nprintf "default 198.18.0.1 UGSc utun4\\n"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
case "$*" in
  *" -I "*) printf '403 0.120'; exit 0 ;;
  *cdn-cgi/trace*) printf 'ip=107.148.216.65\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/107.148.216.65*) printf '{"success":true,"ip":"107.148.216.65","country_code":"US","connection":{"asn":54600,"org":"PEG TECH INC"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );

    const baseEnv = { PATH: `${fakeBin}:/usr/bin:/bin`, HOME: tmpDir, TZ: 'UTC' };

    // 1) Nested JSON + 5 empty dirs + AS54600 relay VPS => 0 residue hits, stays 60 medium_risk (NOT 55 high_risk)
    const { stdout: j1 } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--json'], { cwd: tmpDir, env: baseEnv });
    const p1 = JSON.parse(j1);
    assert.deepEqual(p1.checks.residue.claudeJsonTrackingKeys, []);
    assert.equal(p1.checks.residue.highRiskCount, 0);
    assert.equal(p1.checks.residue.hasResidue, false);
    assert.equal(p1.checks.residue.coverage.complete, true);
    assert.equal(p1.score, 60);
    assert.equal(p1.grade, 'medium_risk');
    assert.ok(!p1.findings.some((f) => f.id === 'local_account_residue_heavy'));
    const telem = p1.checks.residue.telemetryAndSessions.find((t) => t.kind === 'telemetry');
    assert.equal(telem.exists, true);
    assert.equal(telem.empty, true);

    // 2) macOS security exits 36 (keychain locked/denied) => osCredentials exists=null, cleanup clean=false + coverage.missing includes credentials, main missing includes residue & --strict exits 1
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 36\n', { mode: 0o755 });
    const cleanErr = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--json', '--strict'], { cwd: tmpDir, env: baseEnv }).catch((e) => e);
    assert.equal(cleanErr.code, 1);
    const cleanRep = JSON.parse(cleanErr.stdout);
    assert.equal(cleanRep.clean, false);
    assert.equal(cleanRep.coverage.complete, false);
    assert.ok(cleanRep.coverage.missing.includes('credentials'), `Expected credentials in ${JSON.stringify(cleanRep.coverage.missing)}`);
    assert.ok(cleanRep.osCredentials.every((c) => c.exists === null));

    const mainErr = await execFile('/bin/bash', [SCRIPT_PATH, '--offline', '--json', '--strict'], { cwd: tmpDir, env: baseEnv }).catch((e) => e);
    assert.equal(mainErr.code, 1);
    const mainRep = JSON.parse(mainErr.stdout);
    assert.equal(mainRep.checks.residue.coverage.complete, false);
    assert.ok(mainRep.coverage.missing.includes('residue'), `Expected residue in ${JSON.stringify(mainRep.coverage.missing)}`);

    // Cleanup text card renders 74 columns with [?] and [空目录]/[EMPTY]
    for (const langFlag of ['--zh', '--en']) {
      const { stdout: card } = await execFile('/bin/bash', [SCRIPT_PATH, '--cleanup-check', '--no-color', langFlag], { cwd: tmpDir, env: baseEnv });
      assert.ok(card.includes('[?]'));
      assert.ok(card.includes(langFlag === '--en' ? '[EMPTY]' : '[空目录]'));
      for (const [idx, line] of card.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `Hardened cleanup card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // 3) P2-2: residential exit + healthy local gateway in --tun mode must NOT claim "--full unlocks full score"
    const gwServer = net.createServer();
    await new Promise((resolve) => gwServer.listen(0, '127.0.0.1', resolve));
    const gwPort = gwServer.address().port;
    try {
      await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
      await fs.writeFile(
        path.join(tmpDir, '.claude', 'settings.json'),
        JSON.stringify({ env: { ANTHROPIC_BASE_URL: `http://127.0.0.1:${gwPort}` } }),
        'utf8'
      );
      await fs.writeFile(
        path.join(fakeBin, 'curl'),
        `#!/bin/sh
case "$*" in
  *" -I "*) printf '403 0.120'; exit 0 ;;
  *cdn-cgi/trace*) printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
        { mode: 0o755 }
      );
      for (const langFlag of ['--zh', '--en']) {
        const { stdout: gwCard } = await execFile('/bin/bash', [SCRIPT_PATH, '--tun', '--no-color', langFlag], { cwd: tmpDir, env: baseEnv });
        assert.ok(gwCard.includes(' 85 / 100'));
        if (langFlag === '--zh') {
          assert.ok(!gwCard.includes('解锁完整评分'), `Must not mislead with full score claim:\n${gwCard}`);
          assert.ok(gwCard.includes('无法核验网关上游'), `Expected proxy+upstream cap hint:\n${gwCard}`);
        } else {
          assert.ok(!gwCard.includes('for full score'), `Must not mislead with full score claim:\n${gwCard}`);
          assert.ok(gwCard.includes('cannot verify gateway upstream'), `Expected EN proxy+upstream cap hint:\n${gwCard}`);
        }
        for (const [idx, line] of gwCard.trimEnd().split('\n').entries()) {
          assert.equal(displayWidth(line), 74, `P2-2 gw cap card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
        }
      }
    } finally {
      await new Promise((resolve) => gwServer.close(resolve));
    }
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});

test('check.sh enforces three-layer --agent guardrails, non-TTY --full exit 2, zero --full lures, and CLAUDE_ENV_CHECK_* exclusion', { skip: process.platform === 'win32' }, async () => {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'cec-shell-agent-'));
  const fakeBin = path.join(tmpDir, 'bin');
  const curlLog = path.join(tmpDir, 'curl.log');
  try {
    await fs.mkdir(fakeBin, { recursive: true });
    await fs.writeFile(
      path.join(tmpDir, '.zshrc'),
      'export CLAUDE_ENV_CHECK_AGENT="1"\nexport CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY="1"\nexport CLAUDE_ENV_CHECK_ARGS="--agent"\n',
      'utf8'
    );
    await fs.writeFile(path.join(fakeBin, 'uname'), '#!/bin/sh\necho Darwin\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'scutil'), '#!/bin/sh\nif [ "$1" = "--proxy" ]; then printf "<dictionary> {\\n  HTTPEnable : 0\\n  HTTPSEnable : 0\\n}\\n"; fi\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'gsettings'), '#!/bin/sh\necho "\'none\'"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'netstat'), '#!/bin/sh\necho "default 198.18.0.1 UGSc utun9"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'ifconfig'), '#!/bin/sh\necho "en0: flags=8863"\n', { mode: 0o755 });
    await fs.writeFile(path.join(fakeBin, 'security'), '#!/bin/sh\nexit 44\n', { mode: 0o755 });
    await fs.writeFile(
      path.join(fakeBin, 'curl'),
      `#!/bin/sh
echo "$*" >> "${curlLog}"
case "$*" in
  *" -I "*) printf '403 0.080'; exit 0 ;;
  *cdn-cgi/trace*) printf 'ip=73.15.20.10\\nloc=US\\ncolo=SJC\\n'; exit 0 ;;
  *ipwho.is/73.15.20.10*) printf '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; exit 0 ;;
  *) exit 22 ;;
esac
`,
      { mode: 0o755 }
    );

    const baseEnv = {
      ...process.env,
      PATH: `${fakeBin}:/usr/bin:/bin`,
      HOME: tmpDir,
      HTTPS_PROXY: '',
      https_proxy: '',
      HTTP_PROXY: '',
      http_proxy: '',
      ALL_PROXY: '',
      all_proxy: '',
      NO_PROXY: '',
      no_proxy: '',
      CLAUDE_ENV_CHECK_AGENT: '',
      CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '',
      TZ: 'UTC',
    };

    // 1. Non-TTY --full without override exits 2, makes zero curl calls, and does not advertise bypass env var
    await assert.rejects(
      execFile('/bin/bash', [SCRIPT_PATH, '--full', '--json'], { cwd: tmpDir, env: baseEnv }),
      (err) => err.code === 2 && /Policy error/i.test(err.stderr) && !err.stderr.includes('CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY')
    );

    // 2. --agent and CLAUDE_ENV_CHECK_AGENT=1 block --full and --show-ip with exit 2 even when non-TTY override is set
    for (const [args, envExtra] of [
      [['--agent', '--full', '--json'], { CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' }],
      [['--agent', '--show-ip', '--offline'], {}],
      [['--full', '--json'], { CLAUDE_ENV_CHECK_AGENT: '1', CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1' }],
      [['--full-ip', '--offline'], { CLAUDE_ENV_CHECK_AGENT: 'yes' }],
    ]) {
      await assert.rejects(
        execFile('/bin/bash', [SCRIPT_PATH, ...args], { cwd: tmpDir, env: { ...baseEnv, ...envExtra } }),
        (err) => err.code === 2 && /Policy error/i.test(err.stderr)
      );
    }

    // 3. --agent --help (and --help --agent) hides --full and --show-ip
    for (const args of [['--agent', '--help'], ['--help', '--agent', '--en']]) {
      const { stdout: helpOut } = await execFile('/bin/bash', [SCRIPT_PATH, ...args], { cwd: tmpDir, env: baseEnv });
      assert.ok(helpOut.includes('--agent'));
      assert.ok(!helpOut.includes('--full'), `check.sh agent help must omit --full:\n${helpOut}`);
      assert.ok(!helpOut.includes('--show-ip'), `check.sh agent help must omit --show-ip:\n${helpOut}`);
    }

    // 4. --agent with active TUN skipped state: zero curl calls, agentMode + agentGuidance in JSON, zero --full in card
    const { stdout: agentTunJson } = await execFile('/bin/bash', [SCRIPT_PATH, '--agent', '--json'], { cwd: tmpDir, env: baseEnv });
    const parsedTun = JSON.parse(agentTunJson);
    assert.equal(parsedTun.agentMode, true);
    assert.equal(parsedTun.scored, false);
    assert.ok(parsedTun.agentGuidance.includes('--agent --tun --json'));
    assert.ok(!agentTunJson.includes('--full'));
    await assert.rejects(fs.access(curlLog), 'Agent mode with TUN must make zero curl calls without --tun');

    for (const langFlag of ['--zh', '--en']) {
      const { stdout: card } = await execFile('/bin/bash', [SCRIPT_PATH, '--agent', '--no-color', langFlag], { cwd: tmpDir, env: baseEnv });
      assert.ok(!card.includes('--full'), `check.sh agent card (${langFlag}) must omit --full:\n${card}`);
      assert.ok(card.includes('--agent'));
      for (const [idx, line] of card.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `check.sh agent skipped card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // 5. --agent with explicit proxy (85 cap): zero --full in card, exact 74-col box
    for (const langFlag of ['--zh', '--en']) {
      const { stdout: capCard } = await execFile('/bin/bash', [SCRIPT_PATH, '--agent', '--no-color', langFlag], {
        cwd: tmpDir,
        env: { ...baseEnv, HTTPS_PROXY: 'http://127.0.0.1:7890', NO_PROXY: 'localhost,127.0.0.1' },
      });
      assert.ok(capCard.includes(' 85 / 100'));
      assert.ok(!capCard.includes('--full'), `check.sh agent cap85 card (${langFlag}) must omit --full:\n${capCard}`);
      for (const [idx, line] of capCard.trimEnd().split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `check.sh agent cap85 card (${langFlag}) line ${idx + 1} width mismatch: ${line}`);
      }
    }

    // 6. --agent --cleanup-check --json excludes CLAUDE_ENV_CHECK_* from both envVarNames and shellProfileVars
    const { stdout: cleanOut } = await execFile('/bin/bash', [SCRIPT_PATH, '--agent', '--cleanup-check', '--json'], {
      cwd: tmpDir,
      env: { ...baseEnv, CLAUDE_ENV_CHECK_AGENT: '1', CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY: '1', CLAUDE_ENV_CHECK_ARGS: '--agent' },
    });
    const cleanParsed = JSON.parse(cleanOut);
    assert.equal(cleanParsed.agentMode, true);
    assert.ok(!cleanParsed.envVarNames.some((n) => n.startsWith('CLAUDE_ENV_CHECK_')));
    assert.ok(!cleanParsed.shellProfileVars.some((v) => v.name.startsWith('CLAUDE_ENV_CHECK_')));
  } finally {
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
});
