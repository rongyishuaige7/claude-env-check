import { createRequire } from 'node:module';
import { detectProxyConfig, evaluateProxySplit } from './checks/proxy-split.mjs';
import { runEgressChecks } from './checks/egress-ip.mjs';
import { runIpv6LeakCheck } from './checks/ipv6-leak.mjs';
import { runDnsConnectivityCheck } from './checks/dns-connectivity.mjs';
import { runEnvConsistencyCheck } from './checks/env-consistency.mjs';
import { runCleanupAudit } from './checks/cleanup-audit.mjs';
import { computeScoreAndFindings } from './scoring.mjs';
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
      exceptions: proxyConfig.system.exceptions || [],
      source: proxyConfig.system.source,
    },
    env: {
      enabled: proxyConfig.env.enabled,
      primary: proxyConfig.env.primary,
      httpsProxy: proxyConfig.env.httpsProxy,
      httpProxy: proxyConfig.env.httpProxy,
      allProxy: proxyConfig.env.allProxy,
      noProxy: proxyConfig.env.noProxy,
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
 *   maskIp?: boolean,
 *   timeoutMs?: number,
 * }} [options]
 * @param {Record<string, any>} [deps]
 */
export async function runEnvCheck(options = {}, deps = {}) {
  const {
    offline = false,
    maskIp: shouldMaskIp = true,
    timeoutMs = 5000,
  } = options;

  const proxyConfig = await detectProxyConfig(deps);
  const egress = await runEgressChecks({ proxyConfig, timeoutMs, offline }, deps);

  const [ipv6, dns, envConsistency] = await Promise.all([
    runIpv6LeakCheck(
      { activeIpv4Egress: egress.active, timeoutMs, offline },
      deps
    ),
    runDnsConnectivityCheck(
      {
        proxyUrl: egress.activeProxyUrl,
        activeEgressCountry: egress.active?.countryCode || null,
        timeoutMs,
        offline,
      },
      deps
    ),
    runEnvConsistencyCheck(
      {
        activeEgress: egress.active,
        shellProxyPrimary: proxyConfig.env.primary,
        offline,
      },
      deps
    ),
  ]);

  const proxySplit = evaluateProxySplit({
    proxyConfig,
    egress,
    dnsHasFakeIp: dns.hasFakeIp,
  });

  // Correlate Clash/Mihomo/Surge TUN (route table OR Fake-IP) when OS & ENV proxies are unset
  const tunActive = Boolean(proxyConfig.tun?.active || dns.hasFakeIp);
  const resolvedActiveSource =
    !offline && egress.activeSource === 'direct' && tunActive
      ? 'tun_proxy'
      : egress.activeSource;

  const correlatedEgress = {
    ...egress,
    activeSource: resolvedActiveSource,
  };

  const { score, grade, deductions, findings } = computeScoreAndFindings({
    egress: correlatedEgress,
    ipv6,
    proxySplit,
    dns,
    envConsistency,
    offline,
  });

  const sanitizedEgress = {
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

  const sanitizedDns = {
    ...dns,
    endpoints: (dns.endpoints || []).map((ep) => ({
      ...ep,
      resolvedIps: (ep.resolvedIps || []).map((r) => ({
        ...r,
        address: shouldMaskIp && r.classification === 'public' ? maskIp(r.address) : r.address,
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

  return {
    version: pkg.version,
    timestamp: new Date().toISOString(),
    platform: deps.platform || process.platform,
    nodeVersion: process.version,
    offline,
    masked: shouldMaskIp,
    score,
    grade,
    deductions,
    checks: {
      egress: sanitizedEgress,
      ipv6: sanitizedIpv6,
      proxy: {
        ...proxySplit,
        config: sanitizeProxyConfig(proxyConfig),
      },
      dns: sanitizedDns,
      env: envConsistency,
    },
    findings: maskedFindings,
  };
}
