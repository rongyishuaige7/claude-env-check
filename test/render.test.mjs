import test from 'node:test';
import assert from 'node:assert/strict';
import { renderTerminalReport } from '../src/render/terminal.mjs';
import { displayWidth, stripAnsi, wrapText } from '../src/render/display-width.mjs';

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
    {
      id: 'clash_fake_ip_detected',
      severity: 'info',
      category: 'dns',
      deduction: 0,
      meta: {},
    },
  ],
};

test('wrapText avoids orphaned leading CJK punctuation (避头尾)', () => {
  // 68 columns total: 33 CJK chars = 66 cols, plus '。' = 68 cols, let's force exact wrap at width 66
  const sample = '当前指向 http://127.0.0.1:15721，请求将走自定义网关而非直连官方接口。';
  const wrapped = wrapText(sample, 68);
  for (const line of wrapped) {
    assert.ok(!/^[。，、；：！？）》】”’]/.test(line), `Line starts with forbidden CJK punct: ${line}`);
  }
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
