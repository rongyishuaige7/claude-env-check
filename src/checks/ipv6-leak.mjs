import net from 'node:net';
import os from 'node:os';
import { requestUrl } from '../net/http-client.mjs';
import { classifyRegion } from '../data/anthropic-regions.mjs';

function parseCloudflareTrace(body) {
  const fields = {};
  for (const line of String(body || '').split(/\r?\n/)) {
    const idx = line.indexOf('=');
    if (idx > 0) fields[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
  }
  if (!fields.ip || !fields.ip.includes(':')) return null;
  return { ip: fields.ip, countryCode: fields.loc || null };
}

const IPV6_PROVIDERS = [
  {
    name: 'claude.ai-trace-v6',
    url: 'https://claude.ai/cdn-cgi/trace',
    parse: parseCloudflareTrace,
  },
  {
    name: 'api6.ip.sb',
    url: 'https://api6.ip.sb/geoip',
    parse: (body) => {
      const data = JSON.parse(body);
      if (!data.ip || !String(data.ip).includes(':')) return null;
      return { ip: data.ip, countryCode: data.country_code || null };
    },
  },
  {
    name: 'cloudflare-trace-v6',
    url: 'https://cloudflare.com/cdn-cgi/trace',
    parse: parseCloudflareTrace,
  },
  {
    name: 'api6.ipify.org',
    url: 'https://api6.ipify.org?format=json',
    parse: (body) => {
      const data = JSON.parse(body);
      if (!data.ip || !String(data.ip).includes(':')) return null;
      return { ip: data.ip, countryCode: null };
    },
  },
];

const NO_IPV6_ROUTE_RE = /\b(ENETUNREACH|EHOSTUNREACH|EADDRNOTAVAIL|EAFNOSUPPORT)\b/i;

/**
 * Inspect local network interfaces strictly for whether global unicast IPv6 (2000::/3) or China ISP IPv6 is assigned.
 * Never stores interface names, MACs, or local IP addresses.
 * @returns {{ hasGlobalV6: boolean, hasCnGlobalV6: boolean }}
 */
export function inspectLocalIpv6Interfaces(networkInterfacesFn = os.networkInterfaces) {
  let hasGlobalV6 = false;
  let hasCnGlobalV6 = false;
  try {
    const ifaces = networkInterfacesFn();
    for (const entries of Object.values(ifaces || {})) {
      for (const entry of entries || []) {
        if (!entry || entry.internal) continue;
        if (entry.family === 'IPv6' || entry.family === 6) {
          const addr = String(entry.address || '').toLowerCase();
          // Global unicast IPv6 starts with 2xxx or 3xxx (2000::/3); excludes fe80:: link-local and fc00::/7 ULA
          if (/^[23][0-9a-f]{3}:/i.test(addr)) {
            hasGlobalV6 = true;
            // Major CN ISP IPv6 allocations:
            // 2408:: (Unicom), 2409:: (Mobile), 240a:: (CBN), 240c:: & 2001:da8:: (CERNET2),
            // 240e:: (Telecom), 2400:da00:: (CERNET/Cloud)
            if (/^(240[89ace]:|2400:da00:|2001:da8:)/i.test(addr)) {
              hasCnGlobalV6 = true;
            }
          }
        }
      }
    }
  } catch {
    return { hasGlobalV6: false, hasCnGlobalV6: false };
  }
  return { hasGlobalV6, hasCnGlobalV6 };
}

/**
 * Inspect local network interfaces strictly for whether a global unicast IPv6 (2000::/3) is assigned.
 * Does not store interface names, MACs, or local IP addresses.
 */
export function hasGlobalIpv6Interface(networkInterfacesFn = os.networkInterfaces) {
  return inspectLocalIpv6Interfaces(networkInterfacesFn).hasGlobalV6;
}

/**
 * Probe direct (bypass-proxy) IPv6 connectivity to detect naked IPv6 leaks, local NIC IPv6 exposure, or region splits.
 * @param {{ activeIpv4Egress: any, timeoutMs?: number, offline?: boolean }} input
 * @param {{ httpClient?: typeof requestUrl, networkInterfaces?: typeof os.networkInterfaces }} [deps]
 */
export async function runIpv6LeakCheck(
  { activeIpv4Egress, timeoutMs = 5000, offline = false },
  deps = {}
) {
  const httpClient = deps.httpClient || requestUrl;
  const networkInterfacesFn = deps.networkInterfaces || os.networkInterfaces;

  const { hasGlobalV6, hasCnGlobalV6 } = inspectLocalIpv6Interfaces(networkInterfacesFn);

  if (offline) {
    return {
      offline: true,
      hasLocalGlobalV6: hasGlobalV6,
      hasCnGlobalV6,
      reachable: false,
      ip: null,
      countryCode: null,
      regionStatus: 'unknown',
      status: hasGlobalV6 ? 'warn' : 'info',
      code: hasGlobalV6 ? 'ipv6_local_enabled' : 'offline',
    };
  }

  // Bound total IPv6 probing budget so IPv6 blackholes never stall for 4 * 3.5s = 14s
  const totalBudgetMs = Math.min(timeoutMs, 3500);
  const deadline = performance.now() + totalBudgetMs;
  let directV6 = null;
  let noRoute = false;

  for (const provider of IPV6_PROVIDERS) {
    const remaining = Math.ceil(deadline - performance.now());
    if (remaining <= 100) break;
    try {
      const res = await httpClient(provider.url, {
        method: 'GET',
        proxyUrl: null,
        family: 6,
        timeoutMs: remaining,
      });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const parsed = provider.parse(res.body);
        if (parsed && net.isIPv6(parsed.ip)) {
          directV6 = { ...parsed, provider: provider.name };
          break;
        }
      }
    } catch (err) {
      const msg = `${err?.code || ''} ${err?.message || ''}`;
      // OS explicitly reports no IPv6 route — no point probing more IPv6 hosts
      if (NO_IPV6_ROUTE_RE.test(msg)) {
        noRoute = true;
        break;
      }
    }
  }

  if (!directV6) {
    if (hasGlobalV6) {
      return {
        offline: false,
        hasLocalGlobalV6: true,
        hasCnGlobalV6,
        reachable: false,
        ip: null,
        countryCode: null,
        regionStatus: 'unknown',
        status: 'warn',
        code: 'ipv6_local_enabled',
      };
    }

    return {
      offline: false,
      hasLocalGlobalV6: false,
      hasCnGlobalV6: false,
      reachable: false,
      ip: null,
      countryCode: null,
      regionStatus: 'unknown',
      status: noRoute ? 'pass' : 'info',
      code: noRoute ? 'ipv6_unreachable' : 'ipv6_unverified',
    };
  }

  const v6RegionStatus = classifyRegion(directV6.countryCode);
  const v4Country = activeIpv4Egress?.countryCode || null;

  if (v6RegionStatus === 'unsupported') {
    return {
      offline: false,
      hasLocalGlobalV6: hasGlobalV6,
      hasCnGlobalV6,
      reachable: true,
      ip: directV6.ip,
      countryCode: directV6.countryCode,
      regionStatus: v6RegionStatus,
      provider: directV6.provider,
      status: 'fail',
      code: 'ipv6_unsupported_leak',
    };
  }

  // Never treat reachable direct IPv6 with unknown/missing country (e.g. api6.ipify.org) as safely aligned
  if (v6RegionStatus === 'unknown') {
    return {
      offline: false,
      hasLocalGlobalV6: hasGlobalV6,
      hasCnGlobalV6,
      reachable: true,
      ip: directV6.ip,
      countryCode: directV6.countryCode,
      regionStatus: v6RegionStatus,
      provider: directV6.provider,
      status: 'warn',
      code: 'ipv6_unknown_region',
    };
  }

  if (v4Country && directV6.countryCode && v4Country !== directV6.countryCode) {
    return {
      offline: false,
      hasLocalGlobalV6: hasGlobalV6,
      hasCnGlobalV6,
      reachable: true,
      ip: directV6.ip,
      countryCode: directV6.countryCode,
      regionStatus: v6RegionStatus,
      provider: directV6.provider,
      status: 'warn',
      code: 'ipv6_region_split',
    };
  }

  return {
    offline: false,
    hasLocalGlobalV6: hasGlobalV6,
    hasCnGlobalV6,
    reachable: true,
    ip: directV6.ip,
    countryCode: directV6.countryCode,
    regionStatus: v6RegionStatus,
    provider: directV6.provider,
    status: 'pass',
    code: 'ipv6_aligned',
  };
}
