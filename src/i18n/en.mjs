export const en = {
  title: 'Claude Environment & Network Check',
  subtitle: 'Read-only local check · Zero credentials or history accessed',
  scoreLabel: 'Health Score',
  grades: {
    low_risk: 'Low Risk (Clean)',
    medium_risk: 'Medium Risk (Review)',
    high_risk: 'High Risk (Action Needed)',
  },
  statusBadge: {
    pass: 'PASS',
    warn: 'WARN',
    fail: 'FAIL',
    info: 'INFO',
  },
  asnTypes: {
    residential: 'Residential ISP',
    datacenter: 'Datacenter / VPS',
    vpn: 'Commercial VPN',
    unknown: 'Unknown ASN',
  },
  egressSources: {
    env_proxy: 'Env Proxy',
    system_proxy: 'System Proxy',
    tun_proxy: 'TUN Proxy',
    direct: 'Direct',
    offline: 'Offline',
  },
  labels: {
    egress: 'Egress IP & ASN',
    ipv6: 'IPv6 Leak Guard',
    proxy: 'Proxy Split Check',
    dns: 'DNS & Connectivity',
    env: 'Env Consistency',
    activePath: 'Active Exit',
    directPath: 'Direct IPv4',
    proxyMode: 'Proxy State',
    tunActive: 'TUN transparent proxy',
    offlineTag: 'Offline local checks only',
    none: 'None',
    on: 'ON',
    off: 'OFF',
    unreachable: 'Unreachable (Safe)',
    reachable: 'Reachable',
    fakeIpTag: 'Clash/Mihomo Fake-IP (Valid TUN)',
  },
  sections: {
    checks: 'Check Breakdown',
    findings: 'Findings & Fixes',
    mythNote: 'Reality Check',
  },
  antiMythSummary:
    'OS timezone/locale differences are normal and do NOT require changing your system clock or "warming up" an account for 2-3 days. Focus on avoiding unsupported direct traffic, proxy splits, and IPv6 leaks.',
  footer:
    '100% read-only · IP masked by default · --zh | --show-ip | --json',
  findings: {
    egress_probe_failed: {
      title: 'Could not determine public egress IP',
      detail: 'All public IP lookup providers failed or timed out. Verify proxy reachability or raise --timeout.',
      fix: 'node bin/claude-env-check.mjs --en --timeout 8000',
    },
    egress_unsupported_region: {
      title: 'Egress country is unsupported by Anthropic',
      detail: (m) => `Active egress is in ${m.countryCode || 'unknown'}, which triggers region blocks or account bans.`,
      fix: 'Switch your proxy node to a supported country (e.g., US, JP, SG, GB).',
    },
    egress_unknown_region: {
      title: 'Egress country could not be verified',
      detail: (m) => `Reported country code "${m.countryCode || 'unknown'}". Confirm node exit location manually.`,
      fix: null,
    },
    egress_datacenter_asn: {
      title: 'Exit IP belongs to a Datacenter / VPS ASN',
      detail: (m) => `Owner: ${m.asn || ''} ${m.org || ''}. Shared cloud/VPS ranges are more likely to trigger extra verification than residential ISPs.`,
      fix: null,
    },
    egress_vpn_asn: {
      title: 'Exit IP belongs to a commercial VPN ASN',
      detail: (m) => `Owner: ${m.asn || ''} ${m.org || ''}. Shared public VPN exits face higher abuse/risk scoring.`,
      fix: null,
    },
    egress_unknown_asn: {
      title: 'Egress ASN not yet in built-in list',
      detail: (m) =>
        m.asn || m.org
          ? `Reported owner: ${[m.asn, m.org].filter(Boolean).join(' ')}. Not matched as residential or datacenter; verify your line type manually.`
          : 'IP provider did not return ASN or org metadata.',
      fix: null,
    },
    ipv6_unsupported_leak: {
      title: 'Direct IPv6 leak into unsupported region',
      detail: (m) => `Direct IPv6 resolves from ${m.countryCode || 'unsupported region'} while your proxy only covers IPv4.`,
      fix: 'Disable IPv6 on the active interface or route IPv6 through your proxy/TUN.',
    },
    ipv6_region_split: {
      title: 'IPv4 and IPv6 egress countries differ',
      detail: (m) => `IPv4 exits in ${m.v4Country || '?'} while direct IPv6 exits in ${m.v6Country || '?'}.`,
      fix: 'Disable local IPv6 or ensure IPv6 uses the same exit region as IPv4.',
    },
    no_proxy_bypass: {
      title: 'NO_PROXY bypasses Anthropic domains',
      detail: (m) => `Matched pattern(s): ${(m.patterns || []).join(', ')}. Terminal tools will bypass your proxy.`,
      fix: 'Remove * and anthropic.com / claude.ai from NO_PROXY.',
    },
    proxy_split_system_vs_terminal: {
      title: 'Proxy split: Browser proxied, terminal direct',
      detail: (m) => `System proxy is ON (${m.sysCountry || '?'}) while terminal proxy env is empty (direct ${m.directCountry || '?'}). Claude Web works, but Claude Code leaks direct.`,
      fix: 'export HTTPS_PROXY=http://127.0.0.1:<PORT> HTTP_PROXY=http://127.0.0.1:<PORT>',
    },
    proxy_env_missing_tun_masked: {
      title: 'System proxy ON, terminal env vars unset',
      detail: 'Direct IP currently matches system proxy (likely masked by TUN mode). Disabling TUN would expose Claude Code.',
      fix: 'Also export HTTPS_PROXY / ALL_PROXY in your shell profile as a safeguard.',
    },
    proxy_system_env_mismatch: {
      title: 'System proxy and terminal proxy exit in different countries',
      detail: (m) => `System proxy exits in ${m.sysCountry || '?'}, terminal env exits in ${m.envCountry || '?'}.`,
      fix: 'Point both OS system proxy and terminal env vars to the same local proxy port.',
    },
    proxy_env_only_browser_risk: {
      title: 'Terminal proxy ON, OS system proxy OFF',
      detail: (m) => `Direct IPv4 is in ${m.directCountry || '?'} (unsupported). Claude Web/Desktop may leak unless TUN or browser proxy extension is active.`,
      fix: 'Enable OS system proxy or TUN mode before opening Claude Web or Desktop.',
    },
    dns_hijack: {
      title: 'Anthropic DNS resolves to loopback or private IP',
      detail: 'claude.ai or api.anthropic.com resolved to a local/private address (possible hosts override or DNS hijack).',
      fix: 'Inspect local hosts file: grep -E "claude|anthropic" /etc/hosts',
    },
    tls_verification_failed: {
      title: 'TLS certificate verification failed',
      detail: 'TLS validation failed when connecting to Anthropic endpoints (possible MITM or broken proxy CA).',
      fix: null,
    },
    endpoint_unreachable: {
      title: 'Anthropic endpoint unreachable',
      detail: (m) => `Failed to reach: ${(m.hosts || []).join(', ')} (timeout, reset, or HTTP 451).`,
      fix: 'Verify your active proxy node can reach https://claude.ai and https://api.anthropic.com.',
    },
    endpoint_high_latency: {
      title: 'High round-trip latency to Anthropic',
      detail: (m) => `Peak RTT was ${m.maxRttMs} ms, which may slow down streaming responses.`,
      fix: null,
    },
    clash_fake_ip_detected: {
      title: 'Fake-IP detected (198.18.0.0/15)',
      detail: 'Normal virtual IP assignment from Clash / Mihomo / Surge TUN mode, not DNS hijacking.',
      fix: null,
    },
    claude_settings_no_proxy_bypass: {
      title: 'NO_PROXY in ~/.claude/settings.json bypasses Anthropic',
      detail: 'env.NO_PROXY inside Claude Code settings will force direct connections.',
      fix: 'Remove Anthropic/wildcard entries from env.NO_PROXY in ~/.claude/settings.json.',
    },
    claude_settings_proxy_conflict: {
      title: '~/.claude/settings.json proxy differs from shell proxy',
      detail: (m) => `settings.json sets ${m.settingsProxy}, which differs from your active shell proxy.`,
      fix: null,
    },
    claude_local_gateway: {
      title: 'Local loopback gateway configured (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `Points to ${m.baseUrl} (from ${m.source}, common with cc-switch/local routers); upstream may still use official API depending on that service's proxy.`,
      fix: null,
    },
    anthropic_web_api_region_split: {
      title: 'claude.ai and api.anthropic.com exit in different countries',
      detail: (m) =>
        `claude.ai exits in ${m.webCountry || '?'} while api.anthropic.com exits in ${m.apiCountry || '?'}. Often caused by proxy rules matching claude.ai but missing anthropic.com.`,
      fix: 'Route both claude.ai and anthropic.com to the same proxy group/region.',
    },
    anthropic_web_api_ip_split: {
      title: 'claude.ai and api.anthropic.com use different exit IPs',
      detail: 'Both resolve to the same country but hit different exit IPs; verify both domains share one proxy node.',
      fix: null,
    },
    claude_custom_base_url: {
      title: 'Remote custom gateway configured (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `Points to ${m.baseUrl} (from ${m.source}). Claude Code routes via that remote endpoint rather than your local egress.`,
      fix: null,
    },
    timezone_mismatch_harmless: {
      title: 'Local timezone differs from egress region (Harmless)',
      detail: (m) => `Local TZ is ${m.localTimezone}, exit is ${m.egressCountry}. No need to change OS time or "warm up" accounts.`,
      fix: null,
    },
  },
};
