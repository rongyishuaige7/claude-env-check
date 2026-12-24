import { classifyRegion } from './data/anthropic-regions.mjs';
/**
 * Deterministic 100-point risk scoring engine for claude-env-check.
 */

export function computeScoreAndFindings({
  egress,
  ipv6,
  proxySplit,
  dns,
  envConsistency,
  offline = false,
}) {
  let score = 100;
  const deductions = [];
  const findings = [];

  const deduct = (id, severity, category, points, meta = {}) => {
    if (points > 0) {
      score -= points;
      deductions.push({ id, points });
    }
    findings.push({ id, severity, category, deduction: points, meta });
  };

  // 1. Egress IP region & ASN checks
  let critical = false;
  if (!offline && egress && egress.activeSource !== 'unverified') {
    const unsupported = [egress.active, egress.envProxy, egress.systemProxy, egress.apiTrace]
      .find(entry => entry?.regionStatus === 'unsupported' || classifyRegion(entry?.countryCode) === 'unsupported');
    if (unsupported) {
      critical = true;
      if (unsupported !== egress.active && egress.active?.regionStatus !== 'unsupported') {
        deduct('egress_unsupported_region', 'fail', 'egress', 45, {
          countryCode: unsupported.countryCode,
          source: unsupported === egress.apiTrace ? 'api' : unsupported === egress.systemProxy ? 'system_proxy' : 'env_proxy',
        });
      }
    }
    if (egress.systemProxyFailed) deduct('proxy_system_unreachable', 'fail', 'proxy', 15);
    if (egress.envProxyFailed) deduct('proxy_env_unreachable', 'fail', 'proxy', 15);

    const active = egress.active;
    if (!active || !active.ok) {
      deduct('egress_probe_failed', 'warn', 'egress', 25, {
        source: egress.activeSource,
      });
    } else {
      if (active.regionStatus === 'unsupported') {
        deduct('egress_unsupported_region', 'fail', 'egress', 45, {
          countryCode: active.countryCode,
          source: egress.activeSource,
        });
      } else if (active.regionStatus === 'unknown') {
        deduct('egress_unknown_region', 'warn', 'egress', 10, {
          countryCode: active.countryCode,
        });
      }

      const asnType = active.asnProfile?.type || 'unknown';
      if (asnType === 'datacenter') {
        deduct('egress_datacenter_asn', 'warn', 'egress', 20, {
          asn: active.asn,
          org: active.org,
          subType: active.asnProfile?.subType || null,
        });
      } else if (asnType === 'transit') {
        deduct('egress_transit_asn', 'warn', 'egress', 10, {
          asn: active.asn,
          org: active.org,
        });
      } else if (asnType === 'vpn') {
        deduct('egress_vpn_asn', 'warn', 'egress', 20, {
          asn: active.asn,
          org: active.org,
        });
      } else if (asnType === 'unknown') {
        deduct('egress_unknown_asn', 'info', 'egress', 5, {
          asn: active.asn,
          org: active.org,
        });
      }
    }

    if (egress.webApiSplit?.code === 'region_split') {
      deduct('anthropic_web_api_region_split', 'fail', 'proxy', 25, {
        webCountry: egress.webApiSplit.webCountry,
        apiCountry: egress.webApiSplit.apiCountry,
      });
    } else if (egress.webApiSplit?.code === 'ip_split') {
      deduct('anthropic_web_api_ip_split', 'warn', 'proxy', 10, {});
    }
  }

  // 2. IPv6 leak checks
  if (!offline && ipv6) {
    if (ipv6.code === 'ipv6_unsupported_leak') {
      deduct('ipv6_unsupported_leak', 'fail', 'ipv6', 30, {
        countryCode: ipv6.countryCode,
      });
    } else if (ipv6.code === 'ipv6_region_split') {
      deduct('ipv6_region_split', 'warn', 'ipv6', 15, {
        v6Country: ipv6.countryCode,
        v4Country: egress?.active?.countryCode || null,
      });
    } else if (ipv6.code === 'ipv6_unknown_region') {
      deduct('ipv6_unknown_region', 'warn', 'ipv6', 10, {
        countryCode: ipv6.countryCode,
      });
    } else if (ipv6.code === 'ipv6_local_enabled') {
      deduct('ipv6_local_enabled', 'warn', 'ipv6', 5, {
        hasCnGlobalV6: Boolean(ipv6.hasCnGlobalV6),
      });
    }
  } else if (offline && ipv6?.code === 'ipv6_local_enabled') {
    deduct('ipv6_local_enabled', 'warn', 'ipv6', 5, {
      hasCnGlobalV6: Boolean(ipv6.hasCnGlobalV6),
    });
  }

  // 3. Proxy split, TUN, loopback & env conflict checks
  if (proxySplit) {
    if (proxySplit.code === 'no_proxy_bypass') {
      deduct('no_proxy_bypass', 'fail', 'proxy', 25, {
        patterns: proxySplit.matchedPatterns,
      });
    } else if (proxySplit.code === 'system_on_env_empty_split') {
      deduct('proxy_split_system_vs_terminal', 'fail', 'proxy', 25, {
        directCountry: proxySplit.directCountry,
        sysCountry: proxySplit.sysCountry,
      });
    } else if (
      proxySplit.code === 'system_on_env_empty_tun_masked' ||
      proxySplit.code === 'system_on_env_empty_unverified'
    ) {
      deduct('proxy_env_missing_tun_masked', 'warn', 'proxy', 10, {
        code: proxySplit.code,
        tunActive: Boolean(proxySplit.tunActive),
      });
    } else if (proxySplit.code === 'system_env_region_mismatch') {
      deduct('proxy_system_env_mismatch', 'warn', 'proxy', 10, {
        envCountry: proxySplit.envCountry,
        sysCountry: proxySplit.sysCountry,
      });
    } else if (proxySplit.code === 'env_on_system_off_direct_unsupported') {
      deduct('proxy_env_only_browser_risk', 'warn', 'proxy', 10, {
        directCountry: proxySplit.directCountry,
      });
    }

    if (proxySplit.missingTunWarning) {
      deduct('tun_not_active', 'warn', 'proxy', 5, {});
    }
    if (proxySplit.loopbackMissing) {
      deduct('proxy_missing_localhost_bypass', 'warn', 'proxy', 5, {
        sources: proxySplit.loopbackSources || [],
        missingItems: proxySplit.loopbackMissingItems || [],
      });
    }
    if (proxySplit.envConflicts?.length > 0) {
      deduct('proxy_env_var_conflict', 'warn', 'proxy', 5, {
        conflicts: proxySplit.envConflicts,
      });
    }
  }

  // 4. DNS & connectivity & leak checks
  if (!offline && dns) {
    if (dns.hasHijack) {
      deduct('dns_hijack', 'fail', 'dns', 25, {});
    } else if (dns.endpoints?.some((e) => e.issue === 'tls_error')) {
      deduct('tls_verification_failed', 'fail', 'dns', 25, {});
    } else if (dns.endpoints?.some((e) => e.issue === 'unreachable')) {
      deduct('endpoint_unreachable', 'fail', 'dns', 20, {
        hosts: dns.endpoints.filter((e) => e.issue === 'unreachable').map((e) => e.host),
      });
    } else if (dns.endpoints?.some((e) => e.issue === 'high_latency')) {
      deduct('endpoint_high_latency', 'warn', 'dns', 5, {
        maxRttMs: dns.maxRttMs,
      });
    }

    if (dns.leakStatus === 'leak_unsupported') {
      deduct('dns_leak_unsupported', 'fail', 'dns', 20, {
        countryCode: dns.dnsEgress?.countryCode || null,
        resolverIp: dns.dnsEgress?.resolverIp || null,
        org: dns.dnsEgress?.org || null,
      });
    } else if (dns.leakStatus === 'domestic_resolver' || dns.leakStatus === 'leak_mismatch') {
      deduct('dns_domestic_resolver', 'warn', 'dns', 10, {
        countryCode: dns.dnsEgress?.countryCode || null,
        domesticServers: (dns.systemDns?.classified || [])
          .filter((s) => s.kind === 'domestic_cn')
          .map((s) => s.ip),
      });
    } else if (dns.leakStatus === 'fakeip_domestic_underlying') {
      deduct('dns_leak_under_fakeip', 'info', 'dns', 0, {
        resolverCountry: dns.dnsEgress?.countryCode || null,
      });
    }
  } else if (offline && dns?.leakStatus === 'domestic_resolver') {
    deduct('dns_domestic_resolver', 'warn', 'dns', 10, {
      domesticServers: (dns.systemDns?.classified || [])
        .filter((s) => s.kind === 'domestic_cn')
        .map((s) => s.ip),
    });
  }

  // 5. Environment consistency & Claude Code config (restrained, anti-myth)
  if (envConsistency) {
    if (envConsistency.tlsVerificationDisabled) {
      deduct('tls_reject_unauthorized_disabled', 'warn', 'env', 10, {});
    }
    if (envConsistency.claudeCode?.authEnvConflict) {
      deduct('claude_auth_env_conflict', 'warn', 'env', 5, {});
    }
    if (envConsistency.claudeCode?.parseError) {
      deduct('claude_settings_parse_error', 'warn', 'env', 5, {
        files: envConsistency.claudeCode.parseErrorFiles || [],
      });
    }
    if (envConsistency.claudeCode?.noProxyBypassed) {
      deduct('claude_settings_no_proxy_bypass', 'warn', 'env', 10, {
        source: envConsistency.claudeCode.settingsNoProxySource || '~/.claude/settings.json',
      });
    }
    if (envConsistency.claudeCode?.proxyConflict) {
      deduct('claude_settings_proxy_conflict', 'warn', 'env', 5, {
        settingsProxy: envConsistency.claudeCode.settingsProxy,
        source: envConsistency.claudeCode.settingsProxySource || '~/.claude/settings.json',
      });
    }
    if (envConsistency.claudeCode?.baseUrlKind === 'local_gateway') {
      if (envConsistency.claudeCode.localGatewayReachable === false) {
        deduct('claude_local_gateway_unreachable', 'warn', 'env', 5, {
          baseUrl: envConsistency.claudeCode.activeBaseUrl,
          source: envConsistency.claudeCode.baseUrlSource,
        });
      } else {
        deduct('claude_local_gateway', 'info', 'env', 0, {
          baseUrl: envConsistency.claudeCode.activeBaseUrl,
          source: envConsistency.claudeCode.baseUrlSource,
          reachable: envConsistency.claudeCode.localGatewayReachable,
        });
      }
    } else if (envConsistency.claudeCode?.baseUrlKind === 'remote_gateway') {
      deduct('claude_custom_base_url', 'info', 'env', 0, {
        baseUrl: envConsistency.claudeCode.activeBaseUrl,
        source: envConsistency.claudeCode.baseUrlSource,
      });
    }
    if (envConsistency.claudeCode?.cloudProviderOverride?.length > 0) {
      deduct('claude_cloud_provider_override', 'info', 'env', 0, {
        keys: envConsistency.claudeCode.cloudProviderOverride,
      });
    }
    if (envConsistency.timezoneMismatch) {
      deduct('timezone_mismatch_harmless', 'info', 'env', 0, {
        localTimezone: envConsistency.localTimezone,
        egressCountry: envConsistency.egressCountry,
      });
    }
  }

  score = Math.max(0, Math.min(100, score));

  let grade = 'low_risk';
  if (critical || ipv6?.code === 'ipv6_unsupported_leak' || dns?.leakStatus === 'leak_unsupported' || score < 60) grade = 'high_risk';
  else if (score < 85) grade = 'medium_risk';

  return {
    score,
    grade,
    deductions,
    findings,
  };
}
