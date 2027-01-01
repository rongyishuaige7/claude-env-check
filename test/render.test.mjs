import test from 'node:test';
import assert from 'node:assert/strict';
import { renderTerminalReport } from '../src/render/terminal.mjs';
import { displayWidth, stripAnsi, truncateToWidth, wrapText } from '../src/render/display-width.mjs';

const sampleRiskReport = {
  version: '0.1.0',
  timestamp: '2026-12-17T00:00:00.000Z',
  platform: 'darwin',
  nodeVersion: 'v20.11.0',
  offline: false,
  masked: true,
  score: 45,
  grade: 'high_risk',
  deductions: [
    { id: 'proxy_split_system_vs_terminal', points: 25 },
    { id: 'ipv6_unsupported_leak', points: 30 },
  ],
  checks: {
    egress: {
      offline: false,
      activeSource: 'system_proxy',
      status: 'warn',
      active: {
        ok: true,
        ip: '45.76.*.*',
        countryCode: 'JP',
        asn: 'AS20473',
        org: 'Vultr',
        regionStatus: 'supported',
        asnProfile: { type: 'datacenter' },
      },
    },
    ipv6: {
      offline: false,
      reachable: true,
      ip: '240e:1234:*:*',
      countryCode: 'CN',
      status: 'fail',
      code: 'ipv6_unsupported_leak',
    },
    proxy: {
      status: 'fail',
      code: 'system_on_env_empty_split',
      config: {
        system: { enabled: true, url: 'http://127.0.0.1:7890' },
        env: { enabled: false, primary: null },
      },
    },
    dns: {
      offline: false,
      status: 'pass',
      hasFakeIp: true,
      hasHijack: false,
      endpoints: [
        { host: 'claude.ai', reachable: true, timingMs: 110, hasHijack: false },
        { host: 'api.anthropic.com', reachable: true, timingMs: 135, hasHijack: false },
      ],
    },
    env: {
      localTimezone: 'Asia/Shanghai',
      localLocale: 'zh-CN',
      timezoneMismatch: true,
      status: 'info',
    },
  },
  findings: [
    {
      id: 'proxy_split_system_vs_terminal',
      severity: 'fail',
      category: 'proxy',
      deduction: 25,
      meta: { directCountry: 'CN', sysCountry: 'JP' },
    },
    {
      id: 'ipv6_unsupported_leak',
      severity: 'fail',
      category: 'ipv6',
      deduction: 30,
      meta: { countryCode: 'CN' },
    },
  ],
};

test('truncateToWidth preserves ANSI color codes and resets cleanly when truncating', () => {
  const colored = `\x1b[33m[EXISTS]\x1b[0m ~/Library/Application Support/Claude/very-long-cache-subdirectory/item`;
  const truncated = truncateToWidth(colored, 30);
  assert.equal(displayWidth(truncated), 30);
  assert.ok(truncated.includes('\x1b[33m'), 'ANSI open sequence must be preserved');
  assert.ok(truncated.endsWith('…\x1b[0m'), 'Truncated ANSI string must close with reset');
});

test('wrapText avoids orphaned leading CJK punctuation (避头尾)', () => {
  // 68 columns total: 33 CJK chars = 66 cols, plus '。' = 68 cols, let's force exact wrap at width 66
  const sample = '当前指向 http://127.0.0.1:15721，请求将走自定义网关而非直连官方接口。';
  const wrapped = wrapText(sample, 68);
  for (const line of wrapped) {
    assert.ok(!/^[。，、；：！？）》】”’]/.test(line), `Line starts with forbidden CJK punct: ${line}`);
  }
});

test('wrapText keeps consecutive closing CJK punctuation attached across wrap boundaries', () => {
  const sample = '本地系统时区/语言与出口不一致属正常现象，无需改系统时间或“养号 2-3 天”；反指纹浏览器反而更易触发风控。';
  const wrapped = wrapText(sample, 70);
  for (const line of wrapped) {
    assert.ok(!/^[。，、；：！？）》】”’]/.test(line), `Line starts with forbidden CJK punct: ${line}`);
  }
  assert.ok(!wrapped.some((l) => l.endsWith('”')));
});

test('rendered box hides Reality Check when timezone matches and no warn/fail exists', () => {
  const cleanReport = {
    ...sampleRiskReport,
    score: 100,
    grade: 'low_risk',
    checks: {
      ...sampleRiskReport.checks,
      egress: { ...sampleRiskReport.checks.egress, status: 'pass', activeSource: 'tun_proxy' },
      ipv6: { ...sampleRiskReport.checks.ipv6, status: 'pass', reachable: false },
      proxy: {
        status: 'pass',
        code: 'direct_or_tun',
        config: { system: { enabled: false }, env: { enabled: false } },
      },
      env: { localTimezone: 'America/New_York', localLocale: 'en-US', timezoneMismatch: false, status: 'info' },
    },
    findings: [
      {
        id: 'claude_local_gateway',
        severity: 'info',
        category: 'env',
        deduction: 0,
        meta: { baseUrl: 'http://127.0.0.1:15721', source: '~/.claude/settings.json' },
      },
    ],
  };

  const zhOut = renderTerminalReport(cleanReport, { lang: 'zh', noColor: true });
  assert.ok(!zhOut.includes('客观说明'));
  assert.ok(zhOut.includes('TUN 透明代理接管'));
  for (const line of zhOut.split('\n')) {
    assert.equal(displayWidth(line), 74);
  }
});

test('rendered box lines all have identical 74-column visual width in zh and en', () => {
  for (const lang of ['zh', 'en']) {
    for (const noColor of [false, true]) {
      const rendered = renderTerminalReport(sampleRiskReport, { lang, noColor });
      if (noColor) {
        assert.equal(rendered, stripAnsi(rendered), '--no-color must emit zero ANSI sequences');
      }
      const lines = rendered.split('\n');
      assert.ok(lines.length > 10);
      for (const [idx, line] of lines.entries()) {
        assert.equal(
          displayWidth(line),
          74,
          `Line ${idx + 1} (${lang}, noColor=${noColor}) width mismatch: ${stripAnsi(line)}`
        );
      }
    }
  }
});

test('renders v0.3.0 TUN route proxy, local IPv6 warning, and DNS leak tags at exact 74-column width', () => {
  const v03Report = {
    ...sampleRiskReport,
    version: '0.3.0',
    score: 55,
    grade: 'high_risk',
    checks: {
      ...sampleRiskReport.checks,
      egress: { ...sampleRiskReport.checks.egress, status: 'pass', activeSource: 'tun_proxy' },
      ipv6: { ...sampleRiskReport.checks.ipv6, reachable: false, status: 'warn', code: 'ipv6_local_enabled', hasLocalGlobalV6: true, hasCnGlobalV6: true },
      proxy: {
        ...sampleRiskReport.checks.proxy,
        status: 'pass',
        code: 'direct_or_tun',
        tunActive: true,
        tunIface: 'utun1024',
        loopbackMissing: true,
        envConflicts: ['HTTPS_PROXY vs https_proxy'],
      },
      dns: {
        ...sampleRiskReport.checks.dns,
        hasFakeIp: false,
        leakStatus: 'leak_unsupported',
        status: 'fail',
        dnsEgress: { resolverIp: '112.25.*.*', resolverCountry: 'CN' },
      },
    },
    findings: [
      { id: 'dns_leak_unsupported', severity: 'fail', category: 'dns', deduction: 20, meta: { resolverIp: '112.25.*.*', resolverCountry: 'CN' } },
      { id: 'ipv6_local_enabled', severity: 'warn', category: 'ipv6', deduction: 5, meta: { hasCnGlobalV6: true } },
      { id: 'proxy_missing_localhost_bypass', severity: 'warn', category: 'proxy', deduction: 5, meta: { sources: ['env'], missingItems: ['localhost', '127.0.0.1'] } },
      { id: 'tls_reject_unauthorized_disabled', severity: 'warn', category: 'env', deduction: 10, meta: {} },
    ],
  };

  for (const lang of ['zh', 'en']) {
    const out = renderTerminalReport(v03Report, { lang, noColor: true });
    for (const [idx, line] of out.split('\n').entries()) {
      assert.equal(displayWidth(line), 74, `v0.3.0 (${lang}) line ${idx + 1} width mismatch: ${line}`);
    }
  }
});

test('renders platform-aware Windows fix commands and keeps 74-col box alignment', () => {
  const winReport = {
    ...sampleRiskReport,
    platform: 'win32',
  };
  const zhWin = renderTerminalReport(winReport, { lang: 'zh', noColor: true });
  assert.ok(!zhWin.includes('networksetup'), 'Windows output must not suggest macOS networksetup');
  assert.ok(zhWin.includes('$env:HTTPS_PROXY'), 'Windows output should suggest PowerShell proxy syntax');
  for (const line of zhWin.split('\n')) {
    assert.equal(displayWidth(line), 74);
  }
});

test('wrapText preserves IPv4 literals and short ASCII words intact across wraps', () => {
  const ipLines = wrapText('检测到本机系统 DNS 含国内解析器（114.114.114.114、8.8.8.8）并建议切 DoH。', 36);
  assert.ok(ipLines.some((l) => l.includes('8.8.8.8')), `8.8.8.8 was split across lines: ${JSON.stringify(ipLines)}`);
  for (const l of ipLines) assert.ok(displayWidth(l) <= 36);

  const wordLines = wrapText('配置代理即可稳定访问 Claude Code 和网页版服务', 24);
  assert.ok(wordLines.some((l) => l.includes('Claude')), `Claude was split: ${JSON.stringify(wordLines)}`);
});

test('UX polish: unscored --/100 on skipped network, TUN probed hint, info proxy badge, real sysUrl fix, compact proxy line & severity sort', () => {
  // 1a. No proxy & no TUN (network checks skipped): never show misleading 100/100 full solid bar or lone upstream missing
  const noNetReport = {
    ...sampleRiskReport,
    mode: 'proxy',
    score: 100,
    grade: 'low_risk',
    coverage: { complete: false, missing: ['web_trace', 'api_trace', 'connectivity', 'upstream'], skipped: ['direct', 'ipv6', 'local_dns', 'web', 'api'] },
    checks: {
      ...sampleRiskReport.checks,
      egress: { offline: false, status: 'info', activeSource: 'unverified', active: null, direct: null },
      ipv6: { reachable: false, status: 'info', code: 'unverified', skipped: true },
      proxy: {
        status: 'info',
        code: 'unverified',
        tunActive: false,
        config: { system: { enabled: false, url: null }, env: { enabled: false, primary: null } },
      },
      dns: { status: 'info', endpoints: [], hasFakeIp: false, hasHijack: false, maxRttMs: 0, systemDns: { hasDomesticCn: true } },
    },
    findings: [],
  };
  const zhNoNet = renderTerminalReport(noNetReport, { lang: 'zh', noColor: true });
  assert.ok(zhNoNet.includes(' -- / 100'), `Unverified network report must show -- / 100:\n${zhNoNet}`);
  assert.ok(zhNoNet.includes('░░░░░░░░░░░░░░░░'), 'Unverified network report must render empty bar');
  assert.ok(!zhNoNet.includes('100 / 100') && !zhNoNet.includes('████████████████'), 'Must not render misleading 100/100 solid bar');
  assert.ok(zhNoNet.includes('未做网络检测'), 'Must label network skipped');
  assert.ok(zhNoNet.includes('▸ 未检测到显式代理'), 'No-proxy mode must show actionable guidance');
  const zhTunMissing = renderTerminalReport({ ...noNetReport, mode: 'tun' }, { lang: 'zh', noColor: true });
  assert.ok(zhTunMissing.includes('未检测到接管默认路由的 TUN'), 'Missing full-default TUN under --tun must show explicit guidance');
  for (const line of zhTunMissing.split('\n')) assert.equal(displayWidth(line), 74);
  assert.ok(zhNoNet.includes('○ 提示  代理分流一致性'), 'Unverified proxy must render ○ 提示 instead of green ● 正常');
  assert.ok(!zhNoNet.includes('上游链路'), 'Skipped network report must not show dangling upstream missing label');
  assert.ok(!zhNoNet.includes('web_trace') && !zhNoNet.includes('api_trace'), 'Raw coverage keys must not leak to terminal UI');
  for (const line of zhNoNet.split('\n')) assert.equal(displayWidth(line), 74);

  // 1b. Offline with zero local risks also renders -- / 100 instead of fake 100/100 full bar
  const zhOffline = renderTerminalReport({ ...noNetReport, offline: true, mode: 'offline' }, { lang: 'zh', noColor: true });
  assert.ok(zhOffline.includes(' -- / 100') && zhOffline.includes('仅本地检查（未测网络）'));
  assert.ok(!zhOffline.includes('100 / 100'));
  for (const line of zhOffline.split('\n')) assert.equal(displayWidth(line), 74);

  // 1c. TUN default probed report shows real score with deduction count, Row 2 SKIP, inline deduction, and PASS proxy row
  const tunProbed = {
    ...sampleRiskReport,
    mode: 'proxy',
    score: 80,
    grade: 'medium_risk',
    coverage: { complete: true, missing: [], skipped: ['direct', 'ipv6', 'local_dns'] },
    checks: {
      ...sampleRiskReport.checks,
      egress: {
        ...sampleRiskReport.checks.egress,
        status: 'warn',
        activeSource: 'tun_proxy',
        active: { ...sampleRiskReport.checks.egress.active, ok: true, evidence: 'verified' },
      },
      ipv6: { reachable: false, status: 'info', code: 'unverified', skipped: true },
      proxy: {
        status: 'pass',
        code: 'direct_or_tun',
        tunActive: true,
        config: { system: { enabled: false, url: null }, env: { enabled: false, primary: null } },
      },
      dns: {
        ...sampleRiskReport.checks.dns,
        hasFakeIp: false,
        endpoints: [
          { host: 'claude.ai', reachable: true, timingMs: 110, hasHijack: false, isAux: false },
          { host: 'api.anthropic.com', reachable: true, timingMs: 135, hasHijack: false, isAux: false },
          { host: 'claude.com', reachable: true, timingMs: 90, hasHijack: false, isAux: true },
        ],
      },
      env: {
        localTimezone: 'America/New_York',
        localLocale: 'en-US',
        timezoneMismatch: false,
        clockSkewSec: 1,
        clockSkewWarning: false,
        status: 'info',
        claudeCode: { baseUrlKind: 'local_gateway', activeBaseUrl: 'http://127.0.0.1:15721', localGatewayReachable: true },
      },
    },
    findings: [{ id: 'egress_datacenter_asn', severity: 'warn', category: 'egress', deduction: 20, meta: { asn: 'AS54600', org: 'PEG TECH' } }],
  };
  const zhTun = renderTerminalReport(tunProbed, { lang: 'zh', noColor: true });
  assert.ok(zhTun.includes(' 80 / 100') && zhTun.includes('中风险（1 项扣分）'), `Expected compact deduction count verdict:\n${zhTun}`);
  assert.ok(zhTun.includes('OS=关 | ENV=关 | TUN=开 · 本地网关 127.0.0.1:15721 (监听中)'), `Expected merged proxy + local gw line:\n${zhTun}`);
  assert.ok(zhTun.includes('○ 跳过  IPv6 裸连泄露'), `Expected SKIP badge on proxy-mode IPv6:\n${zhTun}`);
  assert.ok(zhTun.includes('● 正常  代理分流一致性'));
  assert.ok(zhTun.includes('附属域OK'), `Expected aux OK indicator:\n${zhTun}`);
  assert.ok(zhTun.includes('● 正常  本地环境与时钟') && zhTun.includes('UTC 时钟正常'), `Expected PASS + UTC OK on healthy local gw:\n${zhTun}`);
  assert.ok(!zhTun.includes('客观说明'), 'Clean timezone + medium_risk must not emit redundant Reality Check');
  for (const line of zhTun.split('\n')) assert.equal(displayWidth(line), 74);

  // 1d. Healthy local gateway as the SOLE missing coverage item suppresses loud yellow "Incomplete checks" banner,
  //     but still surfaces a quiet dim "Unverified: upstream route" note on medium_risk so --strict exit 1 is never mysterious,
  //     and never misleads users with "add --full for full score" when capped at 85 with a local gateway.
  const zhGwOnly = renderTerminalReport(
    { ...tunProbed, coverage: { complete: false, missing: ['upstream'], skipped: ['direct', 'ipv6', 'local_dns'] } },
    { lang: 'zh', noColor: true }
  );
  assert.ok(!zhGwOnly.includes('检测不完整'), `Healthy local gw alone must not show noisy incomplete banner:\n${zhGwOnly}`);
  assert.ok(zhGwOnly.includes('未核验项: 上游链路'), `Uncapped medium_risk with local gw must still show quiet upstream unverified note:\n${zhGwOnly}`);
  for (const line of zhGwOnly.split('\n')) assert.equal(displayWidth(line), 74);

  // P2-2: residential + healthy local gw in proxy/tun mode must NOT claim "--full unlocks full score"
  const gwCappedBase = {
    ...tunProbed,
    score: 85,
    grade: 'low_risk',
    scoreCap: { value: 85, reason: 'unverified' },
    findings: [],
  };
  const zhGwProxyCap = renderTerminalReport(
    { ...gwCappedBase, mode: 'proxy', coverage: { complete: false, missing: ['upstream'], skipped: ['direct', 'ipv6', 'local_dns'] } },
    { lang: 'zh', noColor: true }
  );
  assert.ok(!zhGwProxyCap.includes('解锁完整评分'), `Proxy+local gw cap hint must NOT claim --full unlocks full score:\n${zhGwProxyCap}`);
  assert.ok(zhGwProxyCap.includes('无法核验网关上游'), `Expected accurate proxy+upstream cap hint:\n${zhGwProxyCap}`);
  for (const line of zhGwProxyCap.split('\n')) assert.equal(displayWidth(line), 74);

  const enGwProxyCap = renderTerminalReport(
    { ...gwCappedBase, mode: 'tun', coverage: { complete: false, missing: ['upstream'], skipped: ['direct', 'ipv6', 'local_dns'] } },
    { lang: 'en', noColor: true }
  );
  assert.ok(!enGwProxyCap.includes('for full score'), `EN TUN+local gw cap hint must NOT claim --full unlocks full score:\n${enGwProxyCap}`);
  assert.ok(enGwProxyCap.includes('cannot verify gateway upstream'), `Expected EN proxy+upstream cap hint:\n${enGwProxyCap}`);
  for (const line of enGwProxyCap.split('\n')) assert.equal(displayWidth(line), 74);

  const zhGwFullCap = renderTerminalReport(
    { ...gwCappedBase, mode: 'full', coverage: { complete: false, missing: ['upstream'], skipped: [] } },
    { lang: 'zh', noColor: true }
  );
  assert.ok(zhGwFullCap.includes('本地网关上游链路不可见，总分封顶 85'), `Expected full+upstream cap hint:\n${zhGwFullCap}`);
  for (const line of zhGwFullCap.split('\n')) assert.equal(displayWidth(line), 74);

  // 2. Severity sort + real sysUrl interpolation + compact http:// stripping
  const splitReport = {
    ...sampleRiskReport,
    mode: 'full',
    platform: 'darwin',
    score: 50,
    grade: 'high_risk',
    coverage: { complete: true, missing: [], skipped: [] },
    checks: {
      ...sampleRiskReport.checks,
      proxy: {
        status: 'fail',
        code: 'system_on_env_empty_split',
        tunActive: true,
        config: {
          system: { enabled: true, url: 'http://127.0.0.1:7890' },
          env: { enabled: true, primary: 'http://127.0.0.1:7909' },
        },
      },
    },
    findings: [
      { id: 'timezone_mismatch_harmless', severity: 'info', category: 'env', deduction: 0, meta: {} },
      { id: 'egress_datacenter_asn', severity: 'warn', category: 'egress', deduction: 20, meta: { asn: 'AS54600', org: 'PEG TECH' } },
      { id: 'proxy_split_system_vs_terminal', severity: 'fail', category: 'proxy', deduction: 30, meta: { sysCountry: 'US', directCountry: 'CN', sysUrl: 'http://127.0.0.1:7890' } },
    ],
  };
  const zhSplit = renderTerminalReport(splitReport, { lang: 'zh', noColor: true });
  assert.ok(zhSplit.includes('OS=127.0.0.1:7890 | ENV=127.0.0.1:7909 | TUN=开'), 'Compact proxy line must strip http:// and preserve TUN=开');
  assert.ok(zhSplit.includes('export HTTPS_PROXY=http://127.0.0.1:7890'), 'Fix command must interpolate real sysUrl');
  assert.ok(!zhSplit.includes('<端口>'), 'Fix command must not show placeholder when sysUrl is known');
  const failIdx = zhSplit.indexOf('✖ 浏览器走了代理，但终端直连');
  const warnIdx = zhSplit.indexOf('▲ 当前出口为常见机房');
  const infoIdx = zhSplit.indexOf('○ 本地时区与出口地区不同');
  assert.ok(failIdx > 0 && warnIdx > failIdx && infoIdx > warnIdx, 'Findings must render in fail -> warn -> info severity order');
  for (const line of zhSplit.split('\n')) assert.equal(displayWidth(line), 74);

  // 3. Incomplete medium_risk keeps Medium Risk badge on score bar AND shows incomplete warning with missing items
  const medIncomplete = {
    ...splitReport,
    score: 75,
    grade: 'medium_risk',
    coverage: { complete: false, missing: ['connectivity'], skipped: ['direct', 'ipv6', 'local_dns'] },
    findings: [
      { id: 'egress_datacenter_asn', severity: 'warn', category: 'egress', deduction: 20, meta: { asn: 'AS54600', org: 'PEG TECH' } },
    ],
  };
  const zhMed = renderTerminalReport(medIncomplete, { lang: 'zh', noColor: true });
  assert.ok(zhMed.includes('中风险（1 项扣分）'), 'Incomplete medium_risk must keep Medium Risk with deduction count on score bar');
  assert.ok(zhMed.includes('▲ 检测不完整 · 未核验项: 站点连通性'), 'Incomplete medium_risk must show incomplete warning line');
  for (const line of zhMed.split('\n')) assert.equal(displayWidth(line), 74);

  // 4. 6th main check row (Account / Device residue) renders as calm INFO + split into advisory Notes section at 74 cols
  const withResidue = {
    ...tunProbed,
    score: 75,
    checks: {
      ...tunProbed.checks,
      residue: {
        status: 'warn',
        hasResidue: true,
        highRiskCount: 6,
        summaryTags: ['device_id', 'oauth_account', 'telemetry', 'credentials'],
      },
    },
    findings: [
      { id: 'egress_datacenter_asn', severity: 'warn', category: 'egress', deduction: 25, meta: { asn: 'AS54600', org: 'PEG TECH' } },
      { id: 'local_account_residue', severity: 'warn', category: 'residue', deduction: 0, meta: { highRiskCount: 6, summaryTags: ['device_id', 'oauth_account', 'telemetry', 'credentials'] } },
    ],
  };
  const zhRes = renderTerminalReport(withResidue, { lang: 'zh', noColor: true });
  assert.ok(zhRes.includes('○ 提示  账号与设备残留'), `Expected neutral INFO zh 6th residue row:\n${zhRes}`);
  assert.ok(zhRes.includes('6 项（在用无需处理，换号需清场）'), `Missing zh residue summary:\n${zhRes}`);
  assert.ok(zhRes.includes('扣分项与修复建议') && zhRes.includes('补充提示（不扣分）'));
  assert.ok(zhRes.includes('○ 检测到本机历史账号与设备指纹痕迹'));
  assert.ok(zhRes.includes('npx -y claude-env-check --cleanup-check'));
  for (const line of zhRes.split('\n')) assert.equal(displayWidth(line), 74);

  const enRes = renderTerminalReport(withResidue, { lang: 'en', noColor: true });
  assert.ok(enRes.includes('○ INFO  Account / Device ID'), `Expected neutral INFO en 6th residue row:\n${enRes}`);
  assert.ok(enRes.includes('6 traces (active ok; audit to switch)'), `Missing en residue summary:\n${enRes}`);
  assert.ok(enRes.includes('Issues & Fixes') && enRes.includes('Notes (0 deduction)'));
  for (const line of enRes.split('\n')) assert.equal(displayWidth(line), 74);

  const cleanRes = renderTerminalReport(
    { ...tunProbed, checks: { ...tunProbed.checks, residue: { status: 'pass', hasResidue: false, highRiskCount: 0, summaryTags: [] } } },
    { lang: 'zh', noColor: true }
  );
  assert.ok(cleanRes.includes('● 正常  账号与设备残留'));
  assert.ok(cleanRes.includes('未发现旧账号或设备指纹残留'));
  for (const line of cleanRes.split('\n')) assert.equal(displayWidth(line), 74);
});

test('v0.6.1 renders compact 2-digit residue row without ellipsis, PAC warning, aux split tag, clock skew, anti-split IP, and DoH tip at 74 cols', () => {
  const v06Report = {
    ...sampleRiskReport,
    version: '0.6.0',
    mode: 'full',
    score: 70,
    grade: 'medium_risk',
    coverage: { complete: true, missing: [], skipped: [] },
    checks: {
      ...sampleRiskReport.checks,
      egress: { ...sampleRiskReport.checks.egress, status: 'pass', activeSource: 'tun_proxy' },
      ipv6: { ...sampleRiskReport.checks.ipv6, reachable: false, status: 'pass', code: 'ipv6_unreachable' },
      proxy: {
        status: 'warn',
        code: 'pac_ignored_by_cli',
        pacIgnoredByCli: true,
        tunActive: false,
        config: { system: { enabled: true, pacEnabled: true, url: null }, env: { enabled: false, primary: null } },
      },
      dns: {
        status: 'warn',
        hasFakeIp: true,
        hasHijack: false,
        auxIssues: ['assets-proxy.anthropic.com (bypassed Fake-IP)'],
        stripeRouteSplit: true,
        leakStatus: 'fakeip_domestic_underlying',
        endpoints: [
          { host: 'claude.ai', reachable: true, timingMs: 110, hasHijack: false, isAux: false },
          { host: 'api.anthropic.com', reachable: true, timingMs: 135, hasHijack: false, isAux: false },
          { host: 'assets-proxy.anthropic.com', reachable: true, timingMs: 90, hasHijack: false, isAux: true },
        ],
      },
      env: {
        localTimezone: 'America/New_York',
        localLocale: 'en-US',
        timezoneMismatch: false,
        clockSkewSec: 210,
        clockSkewWarning: true,
        status: 'warn',
      },
      residue: {
        status: 'warn',
        hasResidue: true,
        highRiskCount: 14,
        summaryTags: ['device_id', 'oauth_account', 'telemetry', 'credentials'],
      },
    },
    findings: [
      { id: 'proxy_pac_ignored_by_cli', severity: 'warn', category: 'proxy', deduction: 10, meta: {} },
      { id: 'anthropic_aux_domain_issue', severity: 'warn', category: 'dns', deduction: 10, meta: { auxIssues: ['assets-proxy.anthropic.com (bypassed Fake-IP)'] } },
      { id: 'system_clock_skew', severity: 'warn', category: 'env', deduction: 10, meta: { skewSec: 210 } },
      { id: 'stripe_checkout_route_split', severity: 'info', category: 'dns', deduction: 0, meta: {} },
      { id: 'dns_leak_under_fakeip', severity: 'info', category: 'dns', deduction: 0, meta: {} },
    ],
  };

  const zhOut = renderTerminalReport(v06Report, { lang: 'zh', noColor: true });
  assert.ok(zhOut.includes('14 项（在用无需处理，换号需清场）'), `Expected untruncated 2-digit Row 6:\n${zhOut}`);
  assert.ok(!zhOut.includes('公网 I '), 'wrapText must keep "IP。" intact across punctuation wraps');
  assert.ok(zhOut.includes('辅助域异常'));
  assert.ok(zhOut.includes('时钟偏差 +210秒'));
  assert.ok(zhOut.includes('DoH'));
  for (const [idx, line] of zhOut.split('\n').entries()) {
    assert.equal(displayWidth(line), 74, `v0.6.0 zh line ${idx + 1} width mismatch: ${line}`);
  }

  const enOut = renderTerminalReport(v06Report, { lang: 'en', noColor: true });
  assert.ok(enOut.includes('aux split'));
  assert.ok(enOut.includes('clock +210s'));
  assert.ok(enOut.includes('PAC'));
  for (const [idx, line] of enOut.split('\n').entries()) {
    assert.equal(displayWidth(line), 74, `v0.6.0 en line ${idx + 1} width mismatch: ${line}`);
  }
});

test('v0.7.0 renders unverified 85 cap, relay VPS 60 cap, and 55 high_risk heavy-residue host card at exact 74 cols', () => {
  const base = {
    ...sampleRiskReport,
    version: '0.7.0',
    mode: 'proxy',
    coverage: { complete: true, missing: [], skipped: ['direct', 'ipv6', 'local_dns'] },
    checks: {
      ...sampleRiskReport.checks,
      egress: {
        offline: false,
        activeSource: 'tun_proxy',
        status: 'pass',
        active: { ok: true, ip: '73.15.*.*', countryCode: 'US', colo: 'SJC', asn: 'AS7922', org: 'Comcast', regionStatus: 'supported', asnProfile: { type: 'residential' } },
      },
      ipv6: { offline: false, skipped: true, reachable: false, status: 'info', code: 'unverified' },
      proxy: { status: 'pass', code: 'direct_or_tun', tunActive: true, config: { system: { enabled: false, url: null }, env: { enabled: false, primary: null } } },
      dns: { offline: false, status: 'pass', hasFakeIp: false, hasHijack: false, endpoints: [{ host: 'claude.ai', reachable: true, timingMs: 120 }, { host: 'api.anthropic.com', reachable: true, timingMs: 140 }] },
      env: { localTimezone: 'America/New_York', localLocale: 'en-US', timezoneMismatch: false, clockSkewSec: 1, clockSkewWarning: false, status: 'pass' },
      residue: { status: 'pass', hasResidue: false, highRiskCount: 0, summaryTags: [] },
    },
    findings: [],
  };

  // 1. Clean residential proxy mode -> 85 capped with 1-line explanation
  const cap85 = { ...base, score: 85, grade: 'low_risk', scoreCap: { value: 85, reason: 'unverified' } };
  for (const [lang, expectedBadge, expectedHint] of [
    ['zh', '低风险（未全检封顶 85）', '默认模式跳过 IPv6/DNS 泄露核验'],
    ['en', 'Low Risk (capped 85)', 'Default mode skips IPv6/DNS leak checks'],
  ]) {
    const out = renderTerminalReport(cap85, { lang, noColor: true });
    assert.ok(out.includes(' 85 / 100') && out.includes(expectedBadge) && out.includes(expectedHint), `Missing cap85 UI (${lang}):\n${out}`);
    for (const [idx, line] of out.split('\n').entries()) assert.equal(displayWidth(line), 74, `cap85 ${lang} line ${idx + 1}`);
  }

  // 2. Relay VPS alone -> 60 capped
  const cap60 = {
    ...base,
    score: 60,
    grade: 'medium_risk',
    scoreCap: { value: 60, reason: 'relay_vps' },
    checks: {
      ...base.checks,
      egress: {
        ...base.checks.egress,
        status: 'warn',
        active: { ok: true, ip: '107.148.*.*', countryCode: 'US', colo: 'SJC', asn: 'AS54600', org: 'PEG TECH INC', regionStatus: 'supported', asnProfile: { type: 'datacenter', subType: 'relay_vps' } },
      },
    },
    findings: [{ id: 'egress_relay_vps_asn', severity: 'warn', category: 'egress', deduction: 35, meta: { asn: 'AS54600', org: 'PEG TECH INC', subType: 'relay_vps' } }],
  };
  for (const [lang, expectedBadge] of [
    ['zh', '中风险（高危出口封顶 60）'],
    ['en', 'Medium Risk (capped 60)'],
  ]) {
    const out = renderTerminalReport(cap60, { lang, noColor: true });
    assert.ok(out.includes(' 60 / 100') && out.includes(expectedBadge) && out.includes('(-35)'), `Missing cap60 UI (${lang}):\n${out}`);
    for (const [idx, line] of out.split('\n').entries()) assert.equal(displayWidth(line), 74, `cap60 ${lang} line ${idx + 1}`);
  }

  // 3. Relay VPS (-35) + heavy multi-surface residue (-10) -> 55 high_risk, Row 6 WARN
  const host55 = {
    ...cap60,
    score: 55,
    grade: 'high_risk',
    scoreCap: null,
    checks: {
      ...cap60.checks,
      residue: { status: 'warn', hasResidue: true, highRiskCount: 17, summaryTags: ['device_id', 'oauth_account', 'telemetry', 'sessions', 'credentials', 'desktop_storage'] },
    },
    findings: [
      ...cap60.findings,
      { id: 'local_account_residue_heavy', severity: 'warn', category: 'residue', deduction: 10, meta: { highRiskCount: 17, summaryTags: ['device_id', 'oauth_account', 'telemetry', 'sessions', 'credentials', 'desktop_storage'] } },
    ],
  };
  for (const [lang, expectedBadge, expectedRow6] of [
    ['zh', '高风险（2 项扣分）', '▲ 注意  账号与设备残留        17 项多维宿主机残留 (-10)'],
    ['en', 'High Risk (2 issues)', '▲ WARN  Account / Device ID   17 multi-surface traces (-10)'],
  ]) {
    const out = renderTerminalReport(host55, { lang, noColor: true });
    assert.ok(out.includes(' 55 / 100') && out.includes(expectedBadge) && out.includes(expectedRow6), `Missing host55 UI (${lang}):\n${out}`);
    for (const [idx, line] of out.split('\n').entries()) assert.equal(displayWidth(line), 74, `host55 ${lang} line ${idx + 1}`);
  }
});

test('agentMode terminal rendering strips all --full lures and maintains exact 74-col box width in zh and en', () => {
  const skippedTun = {
    ...sampleRiskReport,
    mode: 'proxy',
    agentMode: true,
    scored: false,
    score: null,
    grade: 'unscored',
    coverage: { complete: false, missing: ['web_trace', 'api_trace', 'connectivity'], skipped: ['direct', 'ipv6', 'local_dns', 'web', 'api'] },
    checks: {
      ...sampleRiskReport.checks,
      egress: { offline: false, status: 'info', activeSource: 'unverified', active: null, direct: null },
      ipv6: { reachable: false, status: 'info', code: 'unverified', skipped: true },
      proxy: {
        status: 'info',
        code: 'unverified',
        tunActive: true,
        config: { system: { enabled: false, url: null }, env: { enabled: false, primary: null } },
      },
      dns: { status: 'info', endpoints: [], hasFakeIp: false, hasHijack: false, maxRttMs: 0 },
      env: { localTimezone: 'Asia/Shanghai', localLocale: 'zh-CN', timezoneMismatch: false, status: 'pass' },
      residue: { status: 'pass', hasResidue: false, highRiskCount: 0, summaryTags: [] },
    },
    findings: [],
  };

  const skippedNoProxy = {
    ...skippedTun,
    checks: { ...skippedTun.checks, proxy: { ...skippedTun.checks.proxy, tunActive: false } },
  };

  const cap85Agent = {
    ...skippedTun,
    scored: true,
    score: 85,
    grade: 'low_risk',
    scoreCap: { value: 85, reason: 'unverified' },
    coverage: { complete: true, missing: [], skipped: ['direct', 'ipv6', 'local_dns'] },
    checks: {
      ...skippedTun.checks,
      egress: {
        offline: false,
        status: 'pass',
        activeSource: 'env_proxy',
        active: { ok: true, evidence: 'verified', ip: '73.15.*.*', countryCode: 'US', colo: 'SJC', asn: 'AS7922', org: 'Comcast', regionStatus: 'supported', asnProfile: { type: 'residential' } },
      },
      proxy: { status: 'pass', code: 'aligned', tunActive: false, config: { system: { enabled: false, url: null }, env: { enabled: true, primary: 'http://127.0.0.1:7890' } } },
      dns: { status: 'pass', hasFakeIp: false, hasHijack: false, endpoints: [{ host: 'claude.ai', reachable: true, timingMs: 110 }, { host: 'api.anthropic.com', reachable: true, timingMs: 125 }] },
    },
  };

  const cap85AgentGw = {
    ...cap85Agent,
    coverage: { complete: false, missing: ['upstream'], skipped: ['direct', 'ipv6', 'local_dns'] },
    checks: {
      ...cap85Agent.checks,
      env: {
        ...cap85Agent.checks.env,
        claudeCode: { baseUrlKind: 'local_gateway', activeBaseUrl: 'http://127.0.0.1:15721', localGatewayReachable: true },
      },
    },
  };

  for (const [label, rep] of [
    ['skippedTun', skippedTun],
    ['skippedNoProxy', skippedNoProxy],
    ['cap85Agent', cap85Agent],
    ['cap85AgentGw', cap85AgentGw],
  ]) {
    for (const lang of ['zh', 'en']) {
      const out = renderTerminalReport(rep, { lang, noColor: true });
      assert.ok(!out.includes('--full'), `agentMode ${label} (${lang}) must NOT contain --full:\n${out}`);
      assert.ok(out.includes('--agent'), `agentMode ${label} (${lang}) must show --agent footer:\n${out}`);
      for (const [idx, line] of out.split('\n').entries()) {
        assert.equal(displayWidth(line), 74, `agentMode ${label} (${lang}) line ${idx + 1} width mismatch: ${line}`);
      }
    }
  }
});
