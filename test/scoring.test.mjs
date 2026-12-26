import test from 'node:test';
import assert from 'node:assert/strict';
import { computeScoreAndFindings, failsStrict } from '../src/scoring.mjs';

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

test('unknown ASN deducts 5 points (cap 95) while local gateway, timezone mismatch, and Clash Fake-IP deduct 0 points', () => {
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

  assert.equal(res.score, 95);
  assert.equal(res.grade, 'low_risk');
  assert.ok(res.findings.some((f) => f.id === 'egress_unknown_asn' && f.deduction === 5));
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

test('scores v0.3.0 transit ASN, DNS leaks, local IPv6, TUN missing, localhost bypass, TLS, and auth conflict', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'system_proxy',
      active: {
        ok: true,
        countryCode: 'US',
        asn: 'AS3257',
        org: 'GTT Communications',
        regionStatus: 'supported',
        asnProfile: { type: 'transit', subType: null },
      },
    },
    ipv6: { code: 'ipv6_local_enabled', hasLocalGlobalV6: true, hasCnGlobalV6: true },
    proxySplit: {
      code: 'aligned_both_enabled',
      missingTunWarning: true,
      loopbackMissing: true,
      loopbackSources: ['env'],
      loopbackMissingItems: ['localhost', '127.0.0.1'],
      envConflicts: ['HTTPS_PROXY vs https_proxy'],
    },
    dns: {
      hasHijack: false,
      hasFakeIp: false,
      leakStatus: 'domestic_resolver',
      systemDns: { hasDomestic: true },
      dnsEgress: { resolverIp: '112.25.*.*', resolverCountry: 'CN' },
      endpoints: [],
    },
    envConsistency: {
      timezoneMismatch: false,
      tlsVerificationDisabled: true,
      claudeCode: {
        authEnvConflict: true,
        cloudProviderOverride: ['CLAUDE_CODE_USE_BEDROCK'],
      },
    },
  });

  const ids = res.findings.map((f) => f.id);
  for (const id of [
    'egress_transit_asn',
    'ipv6_local_enabled',
    'tun_not_active',
    'proxy_missing_localhost_bypass',
    'proxy_env_var_conflict',
    'dns_domestic_resolver',
    'tls_reject_unauthorized_disabled',
    'claude_auth_env_conflict',
    'claude_cloud_provider_override',
  ]) {
    assert.ok(ids.includes(id), `Expected finding ${id}`);
  }
  // 100 - 10 (transit) - 5 (v6_local) - 5 (tun) - 5 (loopback) - 5 (env conflict) - 10 (dns_domestic) - 10 (tls) - 5 (auth conflict) = 45
  assert.equal(res.score, 45);
  assert.equal(res.grade, 'high_risk');
});

test('dns leak under Fake-IP stays info with 0 deduction', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: {
        ok: true,
        countryCode: 'US',
        regionStatus: 'supported',
        asnProfile: { type: 'residential' },
      },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: {
      hasHijack: false,
      hasFakeIp: true,
      leakStatus: 'fakeip_domestic_underlying',
      dnsEgress: { resolverIp: '112.25.*.*', resolverCountry: 'CN' },
      endpoints: [],
    },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
  });

  assert.equal(res.score, 100);
  assert.ok(res.findings.some((f) => f.id === 'dns_leak_under_fakeip' && f.deduction === 0));
});

test('deducts 5 points when configured local_gateway port is unreachable', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: {
        ok: true,
        countryCode: 'US',
        regionStatus: 'supported',
        asnProfile: { type: 'residential' },
      },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: {
      timezoneMismatch: false,
      claudeCode: {
        baseUrlKind: 'local_gateway',
        activeBaseUrl: 'http://127.0.0.1:15721',
        baseUrlSource: '~/.claude/settings.json',
        localGatewayReachable: false,
      },
    },
  });

  assert.equal(res.score, 95);
  assert.ok(res.findings.some((f) => f.id === 'claude_local_gateway_unreachable' && f.severity === 'warn' && f.deduction === 5));
});

test('v0.7.0 calibrates relay VPS/VPN (-35, cap 60), heavy multi-surface residue (-10), light residue (0), and unverified coverage cap (85)', () => {
  // 1. Generic datacenter (non-relay) + light residue (<5 hits) -> 75, 0 residue deduction
  const dcRes = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asnProfile: { type: 'datacenter', subType: null } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    residue: {
      status: 'warn',
      hasResidue: true,
      highRiskCount: 3,
      summaryTags: ['device_id', 'telemetry'],
      claudeJsonTrackingKeys: ['userID'],
    },
  });
  assert.equal(dcRes.score, 75);
  assert.equal(dcRes.grade, 'medium_risk');
  assert.equal(dcRes.scoreCap, null);
  assert.ok(dcRes.findings.some((f) => f.id === 'egress_datacenter_asn' && f.deduction === 25));
  assert.ok(dcRes.findings.some((f) => f.id === 'local_account_residue' && f.severity === 'warn' && f.deduction === 0));

  // 2. High-risk relay VPS alone (AS54600) -> -35, capped at 60 (medium_risk edge)
  const relayAlone = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asn: 'AS54600', org: 'PEG TECH INC', asnProfile: { type: 'datacenter', subType: 'relay_vps' } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
  });
  assert.equal(relayAlone.score, 60);
  assert.equal(relayAlone.grade, 'medium_risk');
  assert.deepEqual(relayAlone.scoreCap, { value: 60, reason: 'relay_vps' });
  assert.ok(relayAlone.findings.some((f) => f.id === 'egress_relay_vps_asn' && f.deduction === 35));

  // 3. Commercial VPN alone -> -35, capped at 60
  const vpnAlone = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asn: 'AS136787', org: 'NordVPN', asnProfile: { type: 'vpn', subType: null } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
  });
  assert.equal(vpnAlone.score, 60);
  assert.equal(vpnAlone.grade, 'medium_risk');
  assert.deepEqual(vpnAlone.scoreCap, { value: 60, reason: 'vpn' });
  assert.ok(vpnAlone.findings.some((f) => f.id === 'egress_vpn_asn' && f.deduction === 35));

  // 4. Relay VPS + heavy multi-surface unisolated host residue (>=5 hits, >=3 tags) -> 100 - 35 - 10 = 55 (high_risk!)
  const relayWithHeavyHost = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asn: 'AS54600', org: 'PEG TECH INC', asnProfile: { type: 'datacenter', subType: 'relay_vps' } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    residue: {
      status: 'warn',
      hasResidue: true,
      highRiskCount: 17,
      summaryTags: ['device_id', 'oauth_account', 'telemetry', 'sessions', 'credentials', 'desktop_storage'],
      claudeJsonTrackingKeys: ['userID', 'oauthAccount'],
    },
    coverage: { complete: false, missing: ['upstream'], skipped: ['direct', 'ipv6', 'local_dns'] },
  });
  assert.equal(relayWithHeavyHost.score, 55);
  assert.equal(relayWithHeavyHost.grade, 'high_risk');
  assert.equal(relayWithHeavyHost.scoreCap, null);
  assert.ok(relayWithHeavyHost.findings.some((f) => f.id === 'local_account_residue_heavy' && f.severity === 'warn' && f.deduction === 10));

  // 5. Clean residential full-verified daily host with heavy residue -> 90 (low_risk), passes --strict
  const resDailyHost = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asnProfile: { type: 'residential' } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    residue: {
      status: 'warn',
      hasResidue: true,
      highRiskCount: 6,
      summaryTags: ['device_id', 'oauth_account', 'telemetry', 'credentials'],
      claudeJsonTrackingKeys: ['userID', 'oauthAccount'],
    },
    coverage: { complete: true, missing: [], skipped: [] },
  });
  assert.equal(resDailyHost.score, 90);
  assert.equal(resDailyHost.grade, 'low_risk');
  assert.equal(resDailyHost.scoreCap, null);
  assert.equal(failsStrict({ ...resDailyHost, coverage: { complete: true, missing: [], skipped: [] } }), false);

  // 6. Clean residential in default proxy mode (unverified IPv6/DNS) -> capped at 85 (still low_risk)
  const resProxyMode = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asnProfile: { type: 'residential' } },
    },
    ipv6: { code: 'unverified', skipped: true },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    coverage: { complete: true, missing: [], skipped: ['direct', 'ipv6', 'local_dns'] },
  });
  assert.equal(resProxyMode.score, 85);
  assert.equal(resProxyMode.grade, 'low_risk');
  assert.deepEqual(resProxyMode.scoreCap, { value: 85, reason: 'unverified' });

  // 7. Light residue on clean residential full mode stays 100
  const cleanIpWithLightResidue = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asnProfile: { type: 'residential' } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'direct_or_tun', tunActive: true },
    dns: { hasHijack: false, hasFakeIp: true, endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    residue: {
      status: 'warn',
      hasResidue: true,
      highRiskCount: 3,
      summaryTags: ['device_id', 'credentials'],
      claudeJsonTrackingKeys: ['userID'],
    },
    coverage: { complete: true, missing: [], skipped: [] },
  });
  assert.equal(cleanIpWithLightResidue.score, 100);
  assert.equal(cleanIpWithLightResidue.grade, 'low_risk');
  assert.equal(
    failsStrict({ ...cleanIpWithLightResidue, coverage: { complete: true, missing: [], skipped: [] } }),
    false
  );
});

test('v0.6.0 scores PAC CLI bypass, auxiliary domain split, Stripe Fake-IP advisory, and UTC clock skew', () => {
  const res = computeScoreAndFindings({
    egress: {
      activeSource: 'tun_proxy',
      active: { ok: true, countryCode: 'US', regionStatus: 'supported', asnProfile: { type: 'residential' } },
    },
    ipv6: { code: 'ipv6_unreachable' },
    proxySplit: { code: 'pac_ignored_by_cli', pacIgnoredByCli: true, tunActive: false },
    dns: {
      hasHijack: false,
      hasFakeIp: true,
      auxIssues: [{ host: 'assets-proxy.anthropic.com', reason: 'fakeip_bypass' }],
      stripeCheck: { checked: true, hasFakeIp: false, split: true },
      endpoints: [
        { host: 'claude.ai', reachable: true, timingMs: 120, issue: null, isAux: false },
        { host: 'api.anthropic.com', reachable: true, timingMs: 140, issue: null, isAux: false },
        { host: 'claude.com', reachable: true, timingMs: 2800, issue: null, isAux: true },
      ],
    },
    envConsistency: {
      timezoneMismatch: false,
      clockSkewSec: 245,
      clockSkewWarning: true,
      claudeCode: {},
    },
  });

  // 100 - 10 (pac_ignored_by_cli) - 10 (anthropic_aux_domain_issue) - 0 (stripe) - 10 (system_clock_skew) = 70
  assert.equal(res.score, 70);
  assert.equal(res.grade, 'medium_risk');
  assert.ok(res.findings.some((f) => f.id === 'proxy_pac_ignored_by_cli' && f.deduction === 10));
  assert.ok(res.findings.some((f) => f.id === 'anthropic_aux_domain_issue' && f.deduction === 10));
  assert.ok(res.findings.some((f) => f.id === 'stripe_checkout_route_split' && f.severity === 'info' && f.deduction === 0));
  assert.ok(res.findings.some((f) => f.id === 'system_clock_skew' && f.deduction === 10));
  assert.ok(!res.findings.some((f) => f.id === 'endpoint_high_latency'), 'Slow aux host must not emit endpoint_high_latency');
});

test('P1-2: unscored runs (offline or unverified activeSource) emit scored=false and score=null while preserving local findings', () => {
  const cleanOffline = computeScoreAndFindings({
    offline: true,
    egress: { offline: true, activeSource: 'offline', active: null },
    ipv6: { code: 'offline' },
    proxySplit: { code: 'unverified' },
    dns: { leakStatus: 'unverified', endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    coverage: { complete: false, missing: ['web_trace', 'api_trace', 'connectivity'], skipped: ['direct', 'ipv6', 'local_dns', 'web', 'api'] },
  });
  assert.equal(cleanOffline.scored, false);
  assert.equal(cleanOffline.score, null);
  assert.equal(cleanOffline.grade, 'unscored');
  assert.equal(cleanOffline.scoreCap, null);
  assert.equal(failsStrict({ ...cleanOffline, coverage: { complete: false, missing: ['web_trace'] } }), true);

  const riskyOffline = computeScoreAndFindings({
    offline: true,
    egress: { offline: true, activeSource: 'offline', active: null },
    ipv6: { code: 'offline' },
    proxySplit: { code: 'no_proxy_bypass', matchedPatterns: ['*'] },
    dns: { leakStatus: 'unverified', endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    coverage: { complete: false, missing: ['web_trace', 'api_trace', 'connectivity'], skipped: ['direct', 'ipv6', 'local_dns', 'web', 'api'] },
  });
  assert.equal(riskyOffline.scored, false);
  assert.equal(riskyOffline.score, null);
  assert.equal(riskyOffline.grade, 'medium_risk');
  assert.ok(riskyOffline.findings.some((f) => f.id === 'no_proxy_bypass' && f.deduction === 25));
  assert.ok(riskyOffline.deductions.some((d) => d.id === 'no_proxy_bypass' && d.points === 25));

  const skippedNet = computeScoreAndFindings({
    offline: false,
    egress: { offline: false, activeSource: 'unverified', active: null },
    ipv6: { code: 'unverified', skipped: true },
    proxySplit: { code: 'unverified' },
    dns: { leakStatus: 'unverified', endpoints: [] },
    envConsistency: { timezoneMismatch: false, claudeCode: {} },
    coverage: { complete: false, missing: ['web_trace', 'api_trace', 'connectivity'], skipped: ['direct', 'ipv6', 'local_dns', 'web', 'api'] },
  });
  assert.equal(skippedNet.scored, false);
  assert.equal(skippedNet.score, null);
  assert.equal(skippedNet.grade, 'unscored');
});
