export const en = {
  title: 'Claude Environment & Network Check',
  subtitle: 'Read only · Score reflects observed risks',
  scoreLabel: 'Health Score',
  coverage: {
    offline: 'Local checks only', offline_unscored: 'Local only (no net)',
    incomplete: 'Incomplete checks', unscored: 'Network skipped', skipped: 'Not tested',
    proxy: 'Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.', reference: 'Third-party estimate',
    missing: 'Unverified', web_trace: 'Web exit', api_trace: 'API exit', direct: 'direct IPv4',
    env_proxy: 'terminal proxy', system_proxy: 'system proxy', pac: 'PAC rules',
    connectivity: 'connectivity', dns: 'DNS', ipv6: 'IPv6', settings: 'settings',
    upstream: 'upstream route', settings_proxy: 'proxy in settings', residue: 'local residue',
    hint_tun: 'Default TUN route detected; default mode uses explicit proxy only. Add --tun to probe via TUN or --full for full audit.',
    hint_tun_missing: 'No full-default TUN route detected (Fake-IP-only route is unsafe); enable full TUN or configure an explicit proxy.',
    hint_tun_probed: 'Probed exit & reachability via TUN; add --full for IPv6 & DNS leak audit.',
    hint_no_proxy: 'No explicit proxy detected; network checks skipped to prevent leaks. Configure a proxy, or add --tun / --full.',
    hint_proxy_dns: 'Safe proxy-only mode; add --full to verify Fake-IP over domestic OS DNS.',
    hint_proxy: 'Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.',
    verdict_high: 'Verdict: High ban risk detected; fix issues below before logging in.',
    verdict_medium: 'Verdict: Usable with caveats; review yellow warnings below.',
    verdict_low: 'Verdict: Verified checks look clean for Claude Web and Claude Code.',
    cap_unverified_proxy: 'Default mode skips IPv6/DNS leak checks; add --full for full score.',
    cap_unverified_proxy_upstream: 'Default mode skips IPv6/DNS and local gateway upstream is opaque; capped at 85 (--full cannot verify gateway upstream).',
    cap_unverified_upstream: 'Local gateway upstream is opaque; score capped at 85.',
    cap_unverified_generic: 'Some critical checks remain unverified; score capped at 85.',
    hint_agent_tun: 'Default TUN route detected; network probes skipped to prevent leaks. Ask the user to confirm full TUN before adding --tun; never run direct or custom external probes.',
    hint_agent_no_proxy: 'No explicit proxy detected; network probes skipped to prevent leaks. Ask the user to configure a proxy (or confirm full TUN before --tun); never run direct or custom external probes.',
    cap_unverified_agent_proxy: 'Safe proxy mode skips direct/IPv6/local DNS (capped at 85; direct probes are disabled in --agent mode).',
    cap_unverified_agent_proxy_upstream: 'Safe proxy mode skips IPv6/DNS and local gateway upstream is opaque (capped at 85; direct probes are disabled in --agent mode).',
  },
  grades: {
    unscored: 'Unscored',
    low_risk: 'Low Risk',
    medium_risk: 'Medium Risk (Review)',
    high_risk: 'High Risk',
  },
  statusBadge: {
    pass: 'PASS',
    warn: 'WARN',
    fail: 'FAIL',
    info: 'INFO',
    skip: 'SKIP',
  },
  asnTypes: {
    residential: 'Residential ISP',
    datacenter: 'Datacenter',
    transit: 'Transit / Backbone',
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
    dns: 'Domains & DNS',
    env: 'Env & Clock',
    residue: 'Account / Device ID',
    residueClean: 'No legacy account or device traces',
    residueUnverified: 'Some residue surfaces unreadable',
    residueActive: (n) => `${n} traces (active ok; audit to switch)`,
    residueHeavy: (n) => `${n} multi-surface traces (-10)`,
    ipv6ProxySkipped: 'Skipped in proxy mode (--full)',
    ipv6AgentSkipped: 'Skipped in agent mode (no direct)',
    clockOk: 'UTC OK',
    auxOkTag: 'aux OK',
    residueTags: {
      device_id: 'Device ID',
      oauth_account: 'OAuth',
      telemetry: 'Telemetry',
      sessions: 'Sessions',
      credentials: 'Creds',
      desktop_storage: 'Desktop',
    },
    activePath: 'Active Exit',
    directPath: 'Direct IPv4',
    proxyMode: 'Proxy State',
    tunActive: 'TUN transparent proxy',
    offlineTag: 'Offline local checks only',
    none: 'None',
    on: 'ON',
    off: 'OFF',
    unreachable: 'No IPv6 route',
    ipv6LocalOn: 'Local IPv6 on, exit unverified',
    lookupFailed: 'Lookup failed',
    reachable: 'Reachable',
    dnsLeakTag: '(DNS leak)',
    domesticDnsTag: '(Domestic DNS)',
    auxSplitTag: '(aux split)',
    fakeIpTag: 'Fake-IP',
  },
  sections: {
    checks: 'Check Breakdown',
    findings: 'Findings & Fixes',
    actionableFindings: 'Issues & Fixes',
    advisoryFindings: 'Notes (0 deduction)',
    mythNote: 'Reality Check',
  },
  antiMythSummary:
    'OS timezone/locale differences are harmless — no clock changes or account warm-up needed. Prefer a clean standard browser Profile (avoid anti-detect browsers) and never share Cookies or Org IDs.',
  footer:
    '--full IPv6/DNS · --cleanup-check residue · --watch monitor · --zh',
  agentFooter:
    '--agent safe read-only · --cleanup-check residue · --offline · --zh',
  findings: {
    egress_probe_failed: {
      title: 'Could not determine public egress IP',
      detail: 'All public IP lookup providers failed or timed out. Verify proxy reachability or raise --timeout.',
      fix: 'claude-env-check --en --timeout 8000',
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
    egress_relay_vps_asn: {
      title: 'Exit IP belongs to a high-risk Relay / Cloud VPS ASN',
      detail: (m) =>
        `${m.asn || ''} ${m.org || ''} (common relay/shared VPS, capped at 60). Use as an upstream hop rather than your direct Claude exit.`,
      fix: null,
    },
    egress_datacenter_asn: {
      title: 'Exit IP belongs to a Datacenter / VPS ASN',
      detail: (m) =>
        m.subType === 'relay_vps'
          ? `${m.asn || ''} ${m.org || ''} (common relay VPS). Use as an upstream hop rather than your direct Claude exit.`
          : `${m.asn || ''} ${m.org || ''}. Shared cloud/VPS IPs trigger extra verification more often than residential ISPs.`,
      fix: null,
    },
    egress_transit_asn: {
      title: 'Exit IP belongs to a Transit / Backbone ASN',
      detail: (m) =>
        `Owner: ${m.asn || ''} ${m.org || ''}. Backbone/transit carriers often back commercial proxies rather than native home broadband and face higher KYC rates.`,
      fix: null,
    },
    egress_vpn_asn: {
      title: 'Exit IP belongs to a commercial VPN ASN',
      detail: (m) =>
        `Owner: ${m.asn || ''} ${m.org || ''} (commercial VPN exit, capped at 60). High multi-tenant abuse scoring; avoid for main accounts.`,
      fix: null,
    },
    egress_unknown_asn: {
      title: 'Egress ASN not yet verified as residential',
      detail: (m) =>
        m.asn || m.org
          ? `Reported owner: ${[m.asn, m.org].filter(Boolean).join(' ')}. Unverified ASN ownership (conservative -5); verify whether this is a residential ISP or VPS.`
          : 'IP provider did not return ASN or org metadata (conservative -5); verify your line type manually.',
      fix: null,
    },
    ipv6_unsupported_leak: {
      title: 'Direct IPv6 leak into unsupported region',
      detail: (m) => `Direct IPv6 resolves from ${m.countryCode || 'unsupported region'} while your proxy only covers IPv4.`,
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Disable IPv6 in Windows network adapter properties or route IPv6 through your proxy/TUN.'
          : platform === 'linux'
            ? 'sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1 (or route IPv6 via proxy/TUN)'
            : 'macOS: networksetup -setv6off "Wi-Fi" (or route IPv6 through your proxy/TUN)',
    },
    ipv6_unknown_region: {
      title: 'Direct IPv6 reachable with unverified region',
      detail: 'Direct IPv6 bypasses your proxy, but the lookup provider could not verify its country code.',
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Disable IPv6 on the active Windows adapter or route IPv6 via TUN.'
          : 'Disable interface IPv6 or ensure your proxy/TUN handles IPv6 traffic.',
    },
    ipv6_region_split: {
      title: 'IPv4 and IPv6 egress countries differ',
      detail: (m) => `IPv4 exits in ${m.v4Country || '?'} while direct IPv6 exits in ${m.v6Country || '?'}.`,
      fix: 'Disable local IPv6 or ensure IPv6 uses the same exit region as IPv4.',
    },
    ipv6_local_enabled: {
      title: 'Global IPv6 address still assigned on local NIC',
      detail: (m) =>
        m.hasCnGlobalV6
          ? 'Direct IPv6 probe is currently blocked, but a domestic ISP IPv6 prefix is bound locally and can leak during proxy reconnect or sleep wake.'
          : 'Direct IPv6 probe is blocked, but a global IPv6 address remains enabled locally; disable NIC IPv6 to prevent reconnect leaks.',
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Uncheck Internet Protocol Version 6 (TCP/IPv6) in Windows adapter properties.'
          : platform === 'linux'
            ? 'Linux: sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1'
            : 'macOS: networksetup -setv6off "Wi-Fi"',
    },
    no_proxy_bypass: {
      title: 'NO_PROXY bypasses Anthropic domains',
      detail: (m) => `Matched pattern(s): ${(m.patterns || []).join(', ')}. Terminal tools will bypass your proxy.`,
      fix: 'Remove * and anthropic.com / claude.ai from NO_PROXY.',
    },
    proxy_split_system_vs_terminal: {
      title: 'Proxy split: Browser proxied, terminal direct',
      detail: (m) => `System proxy is ON (${m.sysCountry || '?'}) while terminal proxy env is empty (direct ${m.directCountry || '?'}). Claude Web works, but Claude Code leaks direct.`,
      fix: (m, platform) => {
        const u = m?.sysUrl || 'http://127.0.0.1:<PORT>';
        return platform === 'win32'
          ? `$env:HTTPS_PROXY="${u}"; $env:HTTP_PROXY="${u}"`
          : `export HTTPS_PROXY=${u} HTTP_PROXY=${u}`;
      },
    },
    proxy_env_missing_tun_masked: {
      title: 'System proxy ON, terminal env vars unset',
      detail: (m) =>
        m.tunActive
          ? 'Active TUN takeover matches your system proxy today, but disabling TUN would expose Claude Code directly.'
          : 'Direct IP currently matches system proxy (likely masked by TUN mode). Disabling TUN would expose Claude Code.',
      fix: 'Also export HTTPS_PROXY / ALL_PROXY in your shell profile as a safeguard.',
    },
    proxy_env_unreachable: { title: 'Terminal proxy probe failed', detail: 'Check the terminal proxy address and connectivity.' },
    proxy_system_unreachable: { title: 'System proxy probe failed', detail: 'Check the system proxy address and connectivity.' },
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
    tun_not_active: {
      title: 'No active TUN virtual interface detected',
      detail: 'System/env proxy alone cannot catch background desktop processes, UDP/QUIC, or browser WebRTC. Verify browser exit matches terminal and block WebRTC.',
      fix: 'Enable TUN mode in your proxy client and use --watch to monitor proxy connectivity.',
    },
    proxy_missing_localhost_bypass: {
      title: 'Proxy bypass list omits localhost / 127.0.0.1',
      detail: (m) =>
        `Bypass config (${(m.sources || []).join(', ')}) misses ${(m.missingItems || ['localhost', '127.0.0.1']).join(' / ')}. OAuth callbacks and local routers can hang.`,
      fix: 'Add localhost,127.0.0.1,::1 to system proxy exceptions and NO_PROXY.',
    },
    proxy_env_var_conflict: {
      title: 'Conflicting proxy environment variables',
      detail: (m) => `Detected mismatch across ${(m.conflicts || []).join(', ')}; different CLI tools may hit different exits.`,
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Run Get-ChildItem Env:*proxy* and align proxy port settings.'
          : 'Run env | grep -i proxy and align uppercase/lowercase variables.',
    },
    proxy_pac_ignored_by_cli: {
      title: 'OS PAC proxy (ignored by CLI)',
      detail: 'OS Proxy Auto-Config (PAC) applies to browsers only; without HTTPS_PROXY or TUN, Node.js and Claude Code bypass PAC and connect directly.',
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Enable TUN mode in your proxy client, or set $env:HTTPS_PROXY="http://127.0.0.1:<PORT>".'
          : 'Enable TUN mode in your proxy client, or export HTTPS_PROXY=http://127.0.0.1:<PORT> in your shell.',
    },
    dns_hijack: {
      title: 'Anthropic DNS resolves to loopback or private IP',
      detail: 'claude.ai or api.anthropic.com resolved to a local/private address (possible hosts override or DNS hijack).',
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Inspect hosts file: C:\\Windows\\System32\\drivers\\etc\\hosts'
          : 'Inspect local hosts file: grep -E "claude|anthropic" /etc/hosts',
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
    anthropic_aux_domain_issue: {
      title: 'Anthropic auxiliary domains split or unreachable',
      detail: (m) => {
        const list = (m.hosts || m.auxIssues || []).join(', ');
        return `Primary hosts work, but auxiliary host(s) failed or bypassed Fake-IP: ${list}.`;
      },
      fix: 'Route claude.ai, claude.com, anthropic.com, and claudeusercontent.com via the same proxy.',
    },
    stripe_checkout_route_split: {
      title: 'checkout.stripe.com bypassed Fake-IP proxy',
      detail: 'claude.ai uses Fake-IP while checkout.stripe.com resolved to a public IP. Normal chat is unaffected, but billing upgrades may trigger Stripe geo declines.',
      fix: 'Before subscribing, route DOMAIN-SUFFIX,stripe.com and stripe.network through the same exit node.',
    },
    dns_leak_unsupported: {
      title: 'DNS resolver egress leaks into unsupported region',
      detail: (m) =>
        `Recursive DNS resolver exits in ${m.countryCode || 'CN/HK'}${m.org ? ` (${m.org})` : ''}, mismatched with your proxy region.`,
      fix: 'Enable Fake-IP or remote DNS resolution in your proxy client.',
    },
    dns_domestic_resolver: {
      title: 'System uses domestic DNS without Fake-IP takeover',
      detail: (m) =>
        `OS DNS includes ${(m.domesticServers || []).join(', ') || 'domestic ISP DNS'}, which may leak overseas domain queries directly.`,
      fix: 'Enable proxy DNS / Fake-IP or switch OS DNS to an encrypted overseas resolver.',
    },
    dns_leak_under_fakeip: {
      title: 'Fake-IP and domestic system DNS detected',
      detail: 'Both primary domains returned Fake-IP addresses (upstream resolver unverified). Disable browser built-in Secure DNS (DoH) so Chrome/Edge does not bypass Fake-IP.',
      fix: null,
    },
    tls_reject_unauthorized_disabled: {
      title: 'NODE_TLS_REJECT_UNAUTHORIZED=0 disables TLS checks',
      detail: 'TLS certificate validation is turned off globally, exposing Claude Code to MITM or handshake errors.',
      fix: 'Unset NODE_TLS_REJECT_UNAUTHORIZED=0 from shell profiles and settings.json.',
    },
    system_clock_skew: {
      title: 'System UTC clock skew exceeds 2 minutes',
      detail: (m) => {
        const sec = Math.abs(m.clockSkewSec || 0);
        const dir = (m.clockSkewSec || 0) >= 0 ? 'ahead' : 'behind';
        return `Local UTC clock differs from Cloudflare by ~${sec}s (${dir}). Timezone differences are harmless, but UTC clock drift breaks Turnstile verification and OAuth tokens.`;
      },
      fix: (_m, platform) =>
        platform === 'win32'
          ? 'Enable automatic time sync in Windows Settings -> Time & language -> Date & time.'
          : 'Enable automatic NTP time synchronization in your OS Date & Time settings.',
    },
    claude_auth_env_conflict: {
      title: 'Both ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are set',
      detail: 'Simultaneous auth env keys detected (names only; values not printed), which can confuse Claude Code routing.',
      fix: 'Keep only the credential env var intended for your active login mode.',
    },
    claude_cloud_provider_override: {
      title: 'Cloud provider routing override active',
      detail: (m) => `Enabled ${(m.keys || []).join(', ')}; traffic routes to cloud provider endpoints instead of claude.ai.`,
      fix: null,
    },
    claude_settings_parse_error: {
      title: 'Invalid JSON syntax in Claude Code settings',
      detail: (m) => `Failed to parse ${(m.files || ['~/.claude/settings.json']).join(', ')}; proxy or gateway rules inside may be ignored.`,
      fix: 'Fix JSON syntax errors (such as trailing commas or comments) in the affected settings file.',
    },
    claude_settings_no_proxy_bypass: {
      title: 'NO_PROXY in Claude Code settings bypasses Anthropic',
      detail: (m) => `env.NO_PROXY inside ${m.source || '~/.claude/settings.json'} will force direct connections.`,
      fix: (m) => `Remove Anthropic/wildcard entries from env.NO_PROXY in ${m.source || '~/.claude/settings.json'}.`,
    },
    claude_settings_proxy_conflict: {
      title: 'Claude Code settings proxy differs from shell proxy',
      detail: (m) => `${m.source || '~/.claude/settings.json'} sets ${m.settingsProxy}, which differs from your active shell proxy.`,
      fix: null,
    },
    claude_local_gateway: {
      title: 'Local loopback gateway configured (ANTHROPIC_BASE_URL)',
      detail: (m) => {
        const compact = String(m.baseUrl || '').replace(/^http:\/\//i, '');
        const state = m.reachable === true ? ', listening' : '';
        return `${compact} (${m.source}${state}); actual upstream exit depends on that gateway's own proxy.`;
      },
      fix: null,
    },
    claude_local_gateway_unreachable: {
      title: 'Local gateway port is not listening (ANTHROPIC_BASE_URL)',
      detail: (m) =>
        `Configured to use ${m.baseUrl} (from ${m.source}), but nothing is listening on that loopback port, so Claude Code requests will fail.`,
      fix: 'Start cc-switch / your local router, or remove the stale ANTHROPIC_BASE_URL entry.',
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
    local_account_residue_heavy: {
      title: 'Unisolated host has multi-surface account & device traces',
      detail: (m) => {
        const tagMap = {
          device_id: 'device ID',
          oauth_account: 'oauthAccount',
          telemetry: 'telemetry/Statsig',
          sessions: 'sessions',
          credentials: 'OS creds',
          desktop_storage: 'Desktop storage',
        };
        const list = (m.summaryTags || []).map((k) => tagMap[k] || k);
        const top = list.slice(0, 4).join(', ') + (list.length > 4 ? ', etc.' : '');
        const extra = top ? ` (${top})` : '';
        return `Found ${m.highRiskCount || 5} cross-surface trace(s)${extra}. Safe for current active session, but switching or registering accounts on an unisolated host risks ban linkage:`;
      },
      fix: 'npx -y claude-env-check --en --cleanup-check',
    },
    local_account_residue: {
      title: 'Legacy Claude account & device fingerprint traces found',
      detail: (m) => {
        const tagMap = {
          device_id: 'device ID',
          oauth_account: 'oauthAccount',
          telemetry: 'telemetry/Statsig',
          sessions: 'sessions',
          credentials: 'OS creds',
          desktop_storage: 'Desktop storage',
        };
        const list = (m.summaryTags || []).map((k) => tagMap[k] || k);
        const top = list.slice(0, 4).join(', ') + (list.length > 4 ? ', etc.' : '');
        const extra = top ? ` (${top})` : '';
        return `Found ${m.highRiskCount || 1} cross-account trace(s)${extra}. Safe while using current account; audit before switching accounts or recovering from a ban:`;
      },
      fix: 'npx -y claude-env-check --en --cleanup-check',
    },
  },
  watch: {
    banner: 'Live Connectivity & Egress Monitor · Ctrl+C to stop',
    proxyHint: (src) => `Probe mode: ${src}`,
    ok: 'Exit stable',
    drift: 'Egress drifted',
    driftIp: 'Same-country IP shift',
    jump: (from, to) => `Cross-country jump (${from || '?'}->${to || '?'}) · auto-switch risk`,
    wakeBurst: (sec) => `System wake detected (${sec}s gap); running burst re-check`,
    leak: 'Unsupported exit region',
    proxy_down: 'Proxy unavailable',
    timeout: 'Request timed out',
    http_error: 'HTTP error',
    unknown: 'Unverified exit',
    summary: (s) => {
      const jumpPart = s.countryDrifts ? ` (${s.countryDrifts} cross-country)` : '';
      const wakePart = s.wakeEvents ? ` | wakes ${s.wakeEvents}` : '';
      return `Stopped · ${s.ticks} ticks | drifts ${s.drifts}${jumpPart} | leaks ${s.leaks} | errors ${s.errors}${wakePart}`;
    },
  },
  cleanup: {
    title: 'Claude Pre-Login / Post-Ban Residue Audit (Read-Only)',
    subtitle: '100% read-only · checks paths & var names only, never reads secrets',
    statusClean: 'Local Claude Code / Desktop paths and processes are clean',
    statusResidue: (n) => `Found ${n} local residue item(s) or running Claude process(es)`,
    sections: {
      liveAndKeys: 'Running Processes & Persistent Tracking Keys',
      processes: 'Running Claude Processes',
      trackingKeys: '~/.claude.json Persistent Tracking Keys (names only, survive logout)',
      telemetry: 'Telemetry, Sessions, Backups & Plaintext Creds',
      credentials: 'OS Credential Store & Desktop Storage',
      paths: 'Local Config & Cache Paths',
      backup: 'Back up before wiping',
      envVars: 'Env Vars & Persistent Shell Config (names only)',
      shellProfileVars: 'Persistent Shell RC / Registry Var Names (names only)',
      browserAdvisory: 'Browser Environment Advisory (dir names only)',
      commands: 'Reference Cleanup Commands (printed only — tool never deletes)',
      manual: 'Manual Checklist (not touched by this tool)',
    },
    allTelemetryClean: (n) => `All ${n} telemetry/session/backup paths clean`,
    restTelemetryClean: (n) => `${n} other telemetry/session/backup path(s) clean`,
    allPathsClean: (n) => `All ${n} local config/cache paths clean`,
    restPathsClean: (n) => `${n} other config/cache path(s) clean`,
    restCredsClean: (n) => `${n} other OS credential entry(s) clean`,
    backupInline: (items) => `Back up first: ${items.join(', ')}`,
    singleProfileHint: (browsers) =>
      `${browsers.join(' / ')} appears to use only the Default profile; create a dedicated Profile per Claude account and disable browser built-in Secure DNS (DoH).`,
    antiDetectHint: (apps) =>
      `Detected anti-detect browser app(s): ${apps.join(' / ')}. Anti-detect browsers often break TLS/Cookie consistency and trigger bans — prefer standard browser + dedicated Profile.`,
    noTrackingKeys: 'No persistent tracking keys found in ~/.claude.json',
    foundTrackingKeys: (keys) => `Found ${keys.length} tracking key(s): ${keys.join(', ')}`,
    noOsCreds: 'No Claude entries detected in OS credential store',
    noDesktopStorage: 'No Claude Desktop Electron storage files detected',
    desktopStorageHit: (names) => `Desktop storage present: ${names.join(', ')}`,
    refCommandsDarwin: [
      'Telemetry/sessions/backups: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup',
      'macOS Keychain: security delete-generic-password -s "Claude Code-credentials"; security delete-generic-password -s "Claude Safe Storage"',
      'Desktop residue: rm -rf ~/Library/Application\\ Support/Claude ~/Library/Caches/com.anthropic.claudefordesktop* ~/Library/HTTPStorages/com.anthropic.claudefordesktop* ~/Library/WebKit/com.anthropic.claudefordesktop* ~/Library/Logs/Claude',
      'Tracking IDs: back up & move ~/.claude.json (or strip userID/anonymousId/machineID/oauthAccount keys)',
    ],
    refCommandsLinux: [
      'Telemetry/sessions/backups: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup',
      'Tracking IDs: back up & move ~/.claude.json (or strip userID/anonymousId/machineID/oauthAccount keys)',
    ],
    refCommandsWin: [
      'Telemetry/sessions/backups: Remove-Item "$env:USERPROFILE\\.claude\\telemetry","$env:USERPROFILE\\.claude\\statsig","$env:USERPROFILE\\.claude\\projects","$env:USERPROFILE\\.claude\\backups","$env:USERPROFILE\\.claude\\session-env","$env:USERPROFILE\\.claude\\history.jsonl","$env:USERPROFILE\\.claude.json.backup" -Recurse -Force -ErrorAction SilentlyContinue',
      'Tracking IDs: back up & move $env:USERPROFILE\\.claude.json and delete claude/anthropic items in Credential Manager',
    ],
    noProcess: 'No running Claude Desktop / Claude Code processes detected',
    foundProcess: (n) => `Found ${n} active process(es) — quit completely first`,
    existsTag: 'EXISTS',
    emptyTag: 'EMPTY',
    cleanTag: 'CLEAN',
    noEnvVars: 'No leftover ANTHROPIC_* / CLAUDE_* env vars found',
    manualSteps: [
      'Credentials: Search "claude" & "anthropic" in macOS Keychain Access or Windows Credential Manager and delete old entries.',
      'Browser isolation: Create a fresh Browser Profile (signing out alone leaves LocalStorage/IndexedDB) and avoid anti-detect browsers.',
      'Site data: If reusing a profile, clear site data for claude.ai, anthropic.com, and stripe.com (including Stripe Link).',
      'Exit IP: If banned on a datacenter IP, swap to a clean residential exit too — local cleanup alone will not save a flagged IP.',
    ],
    footer: '100% read-only · Use --zh for Chinese · Use --json for structured JSON',
  },
};
