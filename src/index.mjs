import { createRequire } from 'node:module';
import { detectProxyConfig, evaluateProxySplit } from './checks/proxy-split.mjs';
import { runEgressChecks } from './checks/egress-ip.mjs';
import { runIpv6LeakCheck } from './checks/ipv6-leak.mjs';
import { runDnsConnectivityCheck } from './checks/dns-connectivity.mjs';
import { runEnvConsistencyCheck, correlateTimezone } from './checks/env-consistency.mjs';
import { runCleanupAudit, runResidueQuickCheck } from './checks/cleanup-audit.mjs';
import { computeScoreAndFindings } from './scoring.mjs';
import { createProbeSession } from './net/probe-session.mjs';
import { maskIp } from './net/redact.mjs';
import { runWatchMode } from './watch.mjs';
import { renderCleanupReport } from './render/cleanup.mjs';

export { runWatchMode, runCleanupAudit, renderCleanupReport };

const require = createRequire(import.meta.url);
const pkg = require('../package.json');

function sanitizeEgressEntry(entry, shouldMaskIp) {
  if (!entry) return null;
  return {
    ...entry,
    ip: shouldMaskIp ? maskIp(entry.ip) : entry.ip,
  };
}

function sanitizeProxyConfig(proxyConfig) {
  return {
    platform: proxyConfig.platform,
    system: {
      supported: proxyConfig.system.supported,
      enabled: proxyConfig.system.enabled,
      url: proxyConfig.system.url,
      pacEnabled: proxyConfig.system.pacEnabled,
      exceptionCount: proxyConfig.system.exceptions?.length || 0,
      source: proxyConfig.system.source,
    },
    env: {
      enabled: proxyConfig.env.enabled,
      primary: proxyConfig.env.primary,
      httpsProxy: proxyConfig.env.httpsProxy,
      httpProxy: proxyConfig.env.httpProxy,
      allProxy: proxyConfig.env.allProxy,
      noProxyConfigured: Boolean(proxyConfig.env.noProxy),
      conflicts: proxyConfig.env.conflicts || [],
    },
    tun: proxyConfig.tun || { active: false, iface: null, mode: 'none' },
    noProxyRisk: proxyConfig.noProxyRisk,
    loopbackRisk: proxyConfig.loopbackRisk || { missing: false, sources: [], missingItems: [] },
  };
}

/**
 * Run all read-only environment and network checks for Claude Web, Desktop, and Claude Code.
 * @param {{
 *   offline?: boolean,
 *   tun?: boolean,
 *   full?: boolean,
 *   agentMode?: boolean,
 *   maskIp?: boolean,
 *   timeoutMs?: number,
 * }} [options]
 * @param {Record<string, any>} [deps]
 */
export async function runEnvCheck(options = {}, deps = {}) {
  const {
    offline = false,
    tun = false,
    full = false,
    agentMode = false,
    maskIp: requestedMaskIp = true,
    timeoutMs = 5000,
  } = options;

  if (agentMode && full) throw new Error('--full is blocked in --agent mode');
  if (offline && (full || tun)) throw new Error('--offline conflicts with --full and --tun');
  if (tun && full) throw new Error('--tun conflicts with --full');
  const shouldMaskIp = agentMode ? true : requestedMaskIp;
  const mode = offline ? 'offline' : full ? 'full' : tun ? 'tun' : 'proxy';
  const proxyConfig = await detectProxyConfig(deps);
  const hasExplicitProxy = Boolean(proxyConfig.env.rawPrimary || proxyConfig.system.rawUrl);
  const allowTunDirect = !offline && !full && tun && !hasExplicitProxy && Boolean(proxyConfig.tun?.active);
  deps = { ...deps, httpClient: createProbeSession({ full, offline, allowTunDirect, timeoutMs }, deps.httpClient) };
  const localCheck = runEnvConsistencyCheck({ shellProxyPrimary: proxyConfig.env.primary, offline }, deps);

  const egress = await runEgressChecks({ proxyConfig, timeoutMs, offline, full, allowTunDirect }, deps);

  const [ipv6, dns, localResult, residue] = await Promise.all([
    runIpv6LeakCheck(
      { activeIpv4Egress: egress.active, timeoutMs, offline: !full },
      deps
    ),
    runDnsConnectivityCheck(
      {
        proxyUrl: egress.activeProxyUrl,
        activeEgressCountry: egress.active?.countryCode || null,
        timeoutMs,
        full,
        allowTunDirect,
        offline,
      },
      deps
    ),
    localCheck,
    runResidueQuickCheck(deps),
  ]);
  const envConsistency = correlateTimezone(localResult, egress.active, egress.apiTrace);

  if (!full) {
    ipv6.skipped = true;
    ipv6.offline = offline;
    if (!offline && !ipv6.hasLocalGlobalV6) ipv6.code = 'unverified';
  }
  const proxySplit = evaluateProxySplit({
    proxyConfig,
    egress,
  });

  // A synthetic DNS response is not evidence of a TUN route.
  const tunActive = Boolean(proxyConfig.tun?.active);
  const resolvedActiveSource =
    !offline && egress.activeSource === 'direct' && tunActive
      ? 'tun_proxy'
      : egress.activeSource;

  const correlatedEgress = {
    ...egress,
    activeSource: resolvedActiveSource,
  };

  const missing = [];
  const code = envConsistency.claudeCode;
  const networkProbed = Boolean(!offline && resolvedActiveSource !== 'unverified');
  const secondaryEnv = Boolean(networkProbed && proxyConfig.env.rawPrimary && proxyConfig.env.rawPrimary !== egress.activeProxyUrl);
  const secondarySys = Boolean(networkProbed && proxyConfig.system.rawUrl && proxyConfig.system.rawUrl !== egress.activeProxyUrl);
  if (egress.active?.evidence !== 'verified') missing.push('web_trace');
  if (!egress.apiTrace?.ok) missing.push('api_trace');
  if (full && !egress.direct?.ok) missing.push('direct');
  if (egress.envProxyFailed || (secondaryEnv && egress.envProxy?.evidence !== 'verified')) missing.push('env_proxy');
  if (egress.systemProxyFailed || (secondarySys && egress.systemProxy?.evidence !== 'verified')) missing.push('system_proxy');
  if (proxyConfig.system.pacEnabled) missing.push('pac');
  const primaryEps = (dns.endpoints || []).filter(ep => !ep.isAux);
  if (primaryEps.length !== 2 || primaryEps.some(ep => !ep.reachable)) missing.push('connectivity');
  if (full && (!dns.dnsEgress?.countryCode || primaryEps.some(ep => !ep.resolvedIps.length))) missing.push('dns');
  if (full && ['ipv6_local_enabled', 'ipv6_unknown_region', 'ipv6_unverified'].includes(ipv6.code)) missing.push('ipv6');
  if (code.parseError) missing.push('settings');
  if (residue.coverage?.complete === false) missing.push('residue');
  if (code.baseUrlKind?.endsWith('_gateway') || code.cloudProviderOverride.length) missing.push('upstream');
  if (code.settingsProxy && (code.proxyConflict || !proxyConfig.env.enabled)) missing.push('settings_proxy');
  const coverage = {
    complete: missing.length === 0,
    missing,
    skipped: full ? [] : ['direct', 'ipv6', 'local_dns', ...(egress.active ? [] : ['web', 'api'])],
  };

  const { scored, score, grade, scoreCap, deductions, findings } = computeScoreAndFindings({
    egress: correlatedEgress,
    ipv6,
    proxySplit,
    dns,
    envConsistency,
    residue,
    offline,
    coverage,
  });

  const sanitizedEgress = {
    envProxyFailed: egress.envProxyFailed,
    systemProxyFailed: egress.systemProxyFailed,
    offline: egress.offline,
    activeSource: resolvedActiveSource,
    status: egress.status,
    active: sanitizeEgressEntry(egress.active, shouldMaskIp),
    direct: sanitizeEgressEntry(egress.direct, shouldMaskIp),
    envProxy: sanitizeEgressEntry(egress.envProxy, shouldMaskIp),
    systemProxy: sanitizeEgressEntry(egress.systemProxy, shouldMaskIp),
    apiTrace: egress.apiTrace
      ? {
          ...egress.apiTrace,
          ip: shouldMaskIp ? maskIp(egress.apiTrace.ip) : egress.apiTrace.ip,
        }
      : null,
    webApiSplit: egress.webApiSplit
      ? {
          ...egress.webApiSplit,
          webIp: shouldMaskIp ? maskIp(egress.webApiSplit.webIp) : egress.webApiSplit.webIp,
          apiIp: shouldMaskIp ? maskIp(egress.webApiSplit.apiIp) : egress.webApiSplit.apiIp,
        }
      : null,
  };

  const sanitizedIpv6 = {
    ...ipv6,
    ip: shouldMaskIp ? maskIp(ipv6.ip) : ipv6.ip,
  };

  const safeIp = (ip) => shouldMaskIp ? maskIp(ip) : ip;
  const { settingsNoProxy, ...publicCode } = code;
  const sanitizedDns = {
    ...dns,
    fakeIpByHost: Object.fromEntries(dns.endpoints.map(ep => [ep.host, ep.hasFakeIp])),
    systemDns: {
      ...dns.systemDns,
      servers: dns.systemDns.servers.map(safeIp),
      classified: dns.systemDns.classified.map(item => ({ ...item, ip: safeIp(item.ip) })),
    },
    endpoints: (dns.endpoints || []).map((ep) => ({
      ...ep,
      resolvedIps: (ep.resolvedIps || []).map((r) => ({
        ...r,
        address: safeIp(r.address),
      })),
    })),
    dnsEgress: dns.dnsEgress
      ? {
          ...dns.dnsEgress,
          resolverIp: shouldMaskIp ? maskIp(dns.dnsEgress.resolverIp) : dns.dnsEgress.resolverIp,
        }
      : null,
  };

  const maskedFindings = findings.map((f) => {
    if (f.meta?.domesticServers) {
      return { ...f, meta: { ...f.meta, domesticServers: f.meta.domesticServers.map(safeIp) } };
    }
    if (f.id === 'dns_leak_unsupported' && f.meta?.resolverIp) {
      return {
        ...f,
        meta: {
          ...f.meta,
          resolverIp: shouldMaskIp ? maskIp(f.meta.resolverIp) : f.meta.resolverIp,
        },
      };
    }
    return f;
  });

  let agentGuidance = null;
  if (agentMode) {
    if (!offline && !egress.active?.ok) {
      if (mode === 'tun' && !tunActive) {
        agentGuidance =
          'No full-default TUN route detected (Fake-IP-only route is unsafe). Ask the user to enable full TUN or configure an explicit proxy. Never run direct probes or external curl/fetch checks.';
      } else if (tunActive) {
        agentGuidance =
          'Default TUN route detected; network probes skipped to prevent direct leaks. Ask the user to confirm full TUN before re-running with --agent --tun --json. Never run direct probes or external curl/fetch checks.';
      } else {
        agentGuidance =
          'No explicit proxy detected; network probes skipped to prevent direct leaks. Ask the user to configure an explicit proxy (or confirm full TUN before --agent --tun --json). Never run direct probes or external curl/fetch checks.';
      }
    } else {
      agentGuidance =
        'Safe read-only agent mode: direct IP/DNS probes and unmasked IPs are disabled. Do not run external curl/fetch probes or destructive cleanup commands automatically.';
    }
  }

  return {
    version: pkg.version,
    timestamp: new Date().toISOString(),
    platform: deps.platform || process.platform,
    nodeVersion: process.version,
    offline,
    mode,
    ...(agentMode ? { agentMode: true, agentGuidance } : {}),
    coverage,
    masked: shouldMaskIp,
    scored,
    score,
    grade,
    scoreCap,
    deductions,
    checks: {
      egress: sanitizedEgress,
      ipv6: sanitizedIpv6,
      proxy: {
        ...proxySplit,
        config: sanitizeProxyConfig(proxyConfig),
      },
      dns: sanitizedDns,
      env: {
        ...envConsistency,
        claudeCode: { ...publicCode, settingsNoProxyConfigured: Boolean(settingsNoProxy) },
      },
      residue,
    },
    findings: maskedFindings,
  };
}
