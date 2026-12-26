import { createRequire } from 'node:module';
import { classifyRegion } from './data/anthropic-regions.mjs';

const rules = createRequire(import.meta.url)('./data/rules.json');
/**
 * Deterministic 100-point risk scoring engine for claude-env-check.
 */

export function computeScoreAndFindings({
  egress,
  ipv6,
  proxySplit,
  dns,
  envConsistency,
  residue = null,
  offline = false,
  coverage = null,
}) {
  let score = 100;
  const deductions = [];
  const findings = [];
  const candidateCaps = [];

  let critical = false;
  const deduct = (id, meta = {}) => {
    const { severity, category, points } = rules.findings[id];
    if (rules.findings[id].critical) critical = true;
    if (points > 0) {
      score -= points;
      deductions.push({ id, points });
    }
    findings.push({ id, severity, category, deduction: points, meta });
  };

  // 1. Egress IP region & ASN checks
  if (!offline && egress && egress.activeSource !== 'unverified') {
    const unsupported = [egress.active, egress.envProxy, egress.systemProxy, egress.apiTrace]
      .find(entry => entry?.regionStatus === 'unsupported' || classifyRegion(entry?.countryCode) === 'unsupported');
    if (unsupported) {
      const source = unsupported === egress.active ? egress.activeSource
        : unsupported === egress.apiTrace ? 'api'
        : unsupported === egress.systemProxy ? 'system_proxy' : 'env_proxy';
      deduct('egress_unsupported_region', { countryCode: unsupported.countryCode, source });
    }
    if (egress.systemProxyFailed) deduct('proxy_system_unreachable');
    if (egress.envProxyFailed) deduct('proxy_env_unreachable');

    const active = egress.active;
    if (!active || !active.ok) {
      deduct('egress_probe_failed', {
        source: egress.activeSource,
      });
    } else {
      if (active.regionStatus === 'unknown') {
        deduct('egress_unknown_region', {
          countryCode: active.countryCode,
        });
      }

      const asnType = active.asnProfile?.type || 'unknown';
      if (asnType === 'datacenter') {
        if (active.asnProfile?.subType === 'relay_vps') {
          deduct('egress_relay_vps_asn', {
            asn: active.asn,
            org: active.org,
            subType: 'relay_vps',
          });
          candidateCaps.push({ value: rules.caps.relayVps, reason: 'relay_vps' });
        } else {
          deduct('egress_datacenter_asn', {
            asn: active.asn,
            org: active.org,
            subType: active.asnProfile?.subType || null,
          });
        }
      } else if (asnType === 'transit') {
        deduct('egress_transit_asn', {
          asn: active.asn,
          org: active.org,
        });
      } else if (asnType === 'vpn') {
        deduct('egress_vpn_asn', {
          asn: active.asn,
          org: active.org,
        });
        candidateCaps.push({ value: rules.caps.vpn, reason: 'vpn' });
      } else if (asnType === 'unknown') {
        deduct('egress_unknown_asn', {
          asn: active.asn,
          org: active.org,
        });
      }
    }

    if (egress.webApiSplit?.code === 'region_split') {
      deduct('anthropic_web_api_region_split', {
        webCountry: egress.webApiSplit.webCountry,
        apiCountry: egress.webApiSplit.apiCountry,
      });
    } else if (egress.webApiSplit?.code === 'ip_split') {
      deduct('anthropic_web_api_ip_split', {});
    }
  }

  // 2. IPv6 leak checks
  if (!offline && ipv6) {
    if (ipv6.code === 'ipv6_unsupported_leak') {
      deduct('ipv6_unsupported_leak', {
        countryCode: ipv6.countryCode,
      });
    } else if (ipv6.code === 'ipv6_region_split') {
      deduct('ipv6_region_split', {
        v6Country: ipv6.countryCode,
        v4Country: egress?.active?.countryCode || null,
      });
    } else if (ipv6.code === 'ipv6_unknown_region') {
      deduct('ipv6_unknown_region', {
        countryCode: ipv6.countryCode,
      });
    } else if (ipv6.code === 'ipv6_local_enabled') {
      deduct('ipv6_local_enabled', {
        hasCnGlobalV6: Boolean(ipv6.hasCnGlobalV6),
      });
    }
  } else if (offline && ipv6?.code === 'ipv6_local_enabled') {
    deduct('ipv6_local_enabled', {
      hasCnGlobalV6: Boolean(ipv6.hasCnGlobalV6),
    });
  }

  // 3. Proxy split, TUN, loopback & env conflict checks
  if (proxySplit) {
    if (proxySplit.code === 'no_proxy_bypass') {
      deduct('no_proxy_bypass', {
        patterns: proxySplit.matchedPatterns,
      });
    } else if (proxySplit.code === 'system_on_env_empty_split') {
      deduct('proxy_split_system_vs_terminal', {
        directCountry: proxySplit.directCountry,
        sysCountry: proxySplit.sysCountry,
        sysUrl: proxySplit.sysUrl || null,
      });
    } else if (
      proxySplit.code === 'system_on_env_empty_tun_masked' ||
      proxySplit.code === 'system_on_env_empty_unverified'
    ) {
      deduct('proxy_env_missing_tun_masked', {
        code: proxySplit.code,
        tunActive: Boolean(proxySplit.tunActive),
      });
    } else if (proxySplit.code === 'system_env_region_mismatch') {
      deduct('proxy_system_env_mismatch', {
        envCountry: proxySplit.envCountry,
        sysCountry: proxySplit.sysCountry,
      });
    } else if (proxySplit.code === 'env_on_system_off_direct_unsupported') {
      deduct('proxy_env_only_browser_risk', {
        directCountry: proxySplit.directCountry,
      });
    } else if (proxySplit.code === 'pac_ignored_by_cli') {
      deduct('proxy_pac_ignored_by_cli', {});
    }

    if (proxySplit.missingTunWarning) {
      deduct('tun_not_active', {});
    }
    if (proxySplit.loopbackMissing) {
      deduct('proxy_missing_localhost_bypass', {
        sources: proxySplit.loopbackSources || [],
        missingItems: proxySplit.loopbackMissingItems || [],
      });
    }
    if (proxySplit.envConflicts?.length > 0) {
      deduct('proxy_env_var_conflict', {
        conflicts: proxySplit.envConflicts,
      });
    }
  }

  // 4. DNS & connectivity & leak checks
  if (!offline && dns) {
    const primaryEndpoints = (dns.endpoints || []).filter((e) => !e.isAux);
    if (dns.hasHijack) {
      deduct('dns_hijack', {});
    } else if (primaryEndpoints.some((e) => e.issue === 'tls_error')) {
      deduct('tls_verification_failed', {});
    } else if (primaryEndpoints.some((e) => e.issue === 'unreachable')) {
      deduct('endpoint_unreachable', {
        hosts: primaryEndpoints.filter((e) => e.issue === 'unreachable').map((e) => e.host),
      });
    } else if (primaryEndpoints.some((e) => e.issue === 'high_latency')) {
      deduct('endpoint_high_latency', {
        maxRttMs: dns.maxRttMs,
      });
    }

    if (dns.auxIssues?.length > 0) {
      deduct('anthropic_aux_domain_issue', {
        hosts: dns.auxIssues.map((i) => i.host),
        reasons: dns.auxIssues.map((i) => i.reason),
      });
    }
    if (dns.stripeCheck?.split) {
      deduct('stripe_checkout_route_split', {});
    }

    if (dns.leakStatus === 'leak_unsupported') {
      deduct('dns_leak_unsupported', {
        countryCode: dns.dnsEgress?.countryCode || null,
        resolverIp: dns.dnsEgress?.resolverIp || null,
        org: dns.dnsEgress?.org || null,
      });
    } else if (dns.leakStatus === 'domestic_resolver' || dns.leakStatus === 'leak_mismatch') {
      deduct('dns_domestic_resolver', {
        countryCode: dns.dnsEgress?.countryCode || null,
        domesticServers: (dns.systemDns?.classified || [])
          .filter((s) => s.kind === 'domestic_cn')
          .map((s) => s.ip),
      });
    } else if (dns.leakStatus === 'fakeip_domestic_underlying') {
      deduct('dns_leak_under_fakeip', {
        resolverCountry: dns.dnsEgress?.countryCode || null,
      });
    }
  } else if (offline && dns?.leakStatus === 'domestic_resolver') {
    deduct('dns_domestic_resolver', {
      domesticServers: (dns.systemDns?.classified || [])
        .filter((s) => s.kind === 'domestic_cn')
        .map((s) => s.ip),
    });
  }

  // 5. Environment consistency & Claude Code config (restrained, anti-myth)
  if (envConsistency) {
    if (envConsistency.tlsVerificationDisabled) {
      deduct('tls_reject_unauthorized_disabled', {});
    }
    if (envConsistency.clockSkewWarning) {
      deduct('system_clock_skew', {
        clockSkewSec: envConsistency.clockSkewSec,
      });
    }
    if (envConsistency.claudeCode?.authEnvConflict) {
      deduct('claude_auth_env_conflict', {});
    }
    if (envConsistency.claudeCode?.parseError) {
      deduct('claude_settings_parse_error', {
        files: envConsistency.claudeCode.parseErrorFiles || [],
      });
    }
    if (envConsistency.claudeCode?.noProxyBypassed) {
      deduct('claude_settings_no_proxy_bypass', {
        source: envConsistency.claudeCode.settingsNoProxySource || '~/.claude/settings.json',
      });
    }
    if (envConsistency.claudeCode?.proxyConflict) {
      deduct('claude_settings_proxy_conflict', {
        settingsProxy: envConsistency.claudeCode.settingsProxy,
        source: envConsistency.claudeCode.settingsProxySource || '~/.claude/settings.json',
      });
    }
    if (envConsistency.claudeCode?.baseUrlKind === 'local_gateway') {
      if (envConsistency.claudeCode.localGatewayReachable === false) {
        deduct('claude_local_gateway_unreachable', {
          baseUrl: envConsistency.claudeCode.activeBaseUrl,
          source: envConsistency.claudeCode.baseUrlSource,
        });
      } else {
        deduct('claude_local_gateway', {
          baseUrl: envConsistency.claudeCode.activeBaseUrl,
          source: envConsistency.claudeCode.baseUrlSource,
          reachable: envConsistency.claudeCode.localGatewayReachable,
        });
      }
    } else if (envConsistency.claudeCode?.baseUrlKind === 'remote_gateway') {
      deduct('claude_custom_base_url', {
        baseUrl: envConsistency.claudeCode.activeBaseUrl,
        source: envConsistency.claudeCode.baseUrlSource,
      });
    }
    if (envConsistency.claudeCode?.cloudProviderOverride?.length > 0) {
      deduct('claude_cloud_provider_override', {
        keys: envConsistency.claudeCode.cloudProviderOverride,
      });
    }
    if (envConsistency.timezoneMismatch) {
      deduct('timezone_mismatch_harmless', {
        localTimezone: envConsistency.localTimezone,
        egressCountry: envConsistency.egressCountry,
      });
    }
  }

  // 6. Local account & device fingerprint residue:
  // Multi-surface unisolated host residue (>=5 hits across >=3 categories) deducts -10;
  // lighter traces stay 0-deduction advisory warning.
  if (residue?.hasResidue) {
    const residueMeta = {
      highRiskCount: residue.highRiskCount || 0,
      summaryTags: residue.summaryTags || [],
      claudeJsonTrackingKeys: residue.claudeJsonTrackingKeys || [],
    };
    const isHeavyResidue =
      residueMeta.highRiskCount >= rules.residueThresholds.heavyHits &&
      residueMeta.summaryTags.length >= rules.residueThresholds.heavyTags;
    deduct(isHeavyResidue ? 'local_account_residue_heavy' : 'local_account_residue', residueMeta);
  }

  // Unverified security coverage cap (applies only when network probes ran in non-offline mode)
  const networkProbed = Boolean(!offline && egress && egress.activeSource !== 'unverified');
  const rawScore = Math.max(0, Math.min(100, score));

  if (!networkProbed) {
    let grade = 'unscored';
    if (critical || rawScore < rules.thresholds.medium) grade = 'high_risk';
    else if (rawScore < rules.thresholds.low) grade = 'medium_risk';
    return {
      scored: false,
      score: null,
      grade,
      scoreCap: null,
      deductions,
      findings,
    };
  }

  const hasUnverifiedCoverage = Boolean(
    coverage &&
      ((Array.isArray(coverage.skipped) && coverage.skipped.length > 0) ||
        (Array.isArray(coverage.missing) && coverage.missing.length > 0))
  );
  if (hasUnverifiedCoverage) {
    candidateCaps.push({ value: rules.caps.unverified, reason: 'unverified' });
  }

  const capPriority = { relay_vps: 0, vpn: 1, unverified: 2 };
  candidateCaps.sort((a, b) => a.value - b.value || (capPriority[a.reason] ?? 9) - (capPriority[b.reason] ?? 9));

  let scoreCap = null;
  if (candidateCaps.length > 0 && rawScore > candidateCaps[0].value) {
    score = candidateCaps[0].value;
    scoreCap = { value: candidateCaps[0].value, reason: candidateCaps[0].reason };
  } else {
    score = rawScore;
  }

  let grade = 'low_risk';
  if (critical || score < rules.thresholds.medium) grade = 'high_risk';
  else if (score < rules.thresholds.low) grade = 'medium_risk';

  return {
    scored: true,
    score,
    grade,
    scoreCap,
    deductions,
    findings,
  };
}

export function failsStrict(report) {
  return !report.coverage.complete || report.grade === 'high_risk' ||
    report.findings.some(finding => finding.severity === 'fail');
}
