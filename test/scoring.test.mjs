import test from 'node:test';
import assert from 'node:assert/strict';
import { computeScoreAndFindings } from '../src/scoring.mjs';

test('returns 100 and low_risk for clean residential US setup', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'env_proxy',
      active: {
        ok: true,
        countryCode: 'US',
        regionStatus: 'supported',
        asnProfile: { type: 'residential' },
      },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'aligned_both_enabled' },
    dns: {
      hasHijack: false,
      hasFakeIp: false,
      endpoints: [
        { host: 'claude.ai', reachable: true, timingMs: 120, issue: null },
        { host: 'api.anthropic.com', reachable: true, timingMs: 150, issue: null },
      ],
    },
    envConsistency: {
      timezoneMismatch: false,
      claudeCode: { noProxyBypassed: false, proxyConflict: false },
    },
  });

  assert.equal(res.score, 100);
  assert.equal(res.grade, 'low_risk');
  assert.equal(res.findings.length, 0);
});

test('clamps score at 0 for severe multi-risk environment', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'direct',
      active: {
        ok: true,
        countryCode: 'CN',
        regionStatus: 'unsupported',
        asn: 'AS45102',
        org: 'Alibaba',
        asnProfile: { type: 'datacenter' },
      },
    },
    ipv6: { code: 'ipv6_unsupported_leak', countryCode: 'CN' },
    proxySplit: { code: 'system_on_env_empty_split', directCountry: 'CN', sysCountry: 'US' },
    dns: {
      hasHijack: true,
      hasFakeIp: false,
      endpoints: [{ host: 'claude.ai', reachable: false, issue: 'dns_hijack' }],
    },
    envConsistency: {
      timezoneMismatch: true,
      localTimezone: 'Asia/Shanghai',
      egressCountry: 'CN',
      claudeCode: { noProxyBypassed: true, proxyConflict: false },
    },
  });

  assert.equal(res.score, 0);
  assert.equal(res.grade, 'high_risk');
});

test('unknown ASN, local gateway, timezone mismatch, and Clash Fake-IP deduct 0 points', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: {
        ok: true,
        countryCode: 'JP',
        asn: 'AS64512',
        org: 'Unknown Local ISP',
        regionStatus: 'supported',
        asnProfile: { type: 'unknown' },
      },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun' },
    dns: {
      hasHijack: false,
      hasFakeIp: true,
      endpoints: [{ host: 'claude.ai', reachable: true, timingMs: 1200, issue: null }],
    },
    envConsistency: {
      timezoneMismatch: true,
      localTimezone: 'Asia/Shanghai',
      egressCountry: 'JP',
      claudeCode: {
        noProxyBypassed: false,
        proxyConflict: false,
        baseUrlKind: 'local_gateway',
        activeBaseUrl: 'http://127.0.0.1:15721',
        baseUrlSource: '~/.claude/settings.json',
      },
    },
  });

  assert.equal(res.score, 100);
  assert.equal(res.grade, 'low_risk');
  assert.ok(res.findings.some((f) => f.id === 'egress_unknown_asn' && f.deduction === 0));
  assert.ok(res.findings.some((f) => f.id === 'claude_local_gateway' && f.deduction === 0));
  assert.ok(res.findings.some((f) => f.id === 'timezone_mismatch_harmless' && f.deduction === 0));
});

test('deducts 25 for claude.ai vs api.anthropic.com region split', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: {
        ok: true,
        countryCode: 'US',
        regionStatus: 'supported',
        asnProfile: { type: 'residential' },
      },
      webApiSplit: { status: 'fail', code: 'region_split', webCountry: 'US', apiCountry: 'CN' },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun' },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
  });

  assert.equal(res.score, 75);
  assert.equal(res.grade, 'medium_risk');
  assert.ok(res.findings.some((f) => f.id === 'anthropic_web_api_region_split' && f.deduction === 25));
});
