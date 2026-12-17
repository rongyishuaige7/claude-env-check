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

/**
 * Inspect local network interfaces strictly for whether a global unicast IPv6 (2000::/3) is assigned.
 * Does not store interface names, MACs, or local IP addresses.
 */
export function hasGlobalIpv6Interface(networkInterfacesFn = os.networkInterfaces) {
  try {
    const ifaces = networkInterfacesFn();
    for (const entries of Object.values(ifaces || {})) {
      for (const entry of entries || []) {
        if (!entry || entry.internal) continue;
        if (entry.family === 'IPv6' || entry.family === 6) {
          const addr = String(entry.address || '').toLowerCase();
          // Global unicast IPv6 starts with 2xxx or 3xxx (2000::/3); excludes fe80:: link-local and fc00::/7 ULA
          if (/^[23][0-9a-f]{3}:/i.test(addr)) {
            return true;
          }
        }
      }
    }
  } catch {
    return false;
  }
  return false;
}

/**
 * Probe direct (bypass-proxy) IPv6 connectivity to detect naked IPv6 leaks or IPv4/IPv6 region splits.
 * @param {{ activeIpv4Egress: any, timeoutMs?: number, offline?: boolean }} input
 * @param {{ httpClient?: typeof requestUrl, networkInterfaces?: typeof os.networkInterfaces }} [deps]
 */
export async function runIpv6LeakCheck(
  { activeIpv4Egress, timeoutMs = 5000, offline = false },
  deps = {}
) {
  const httpClient = deps.httpClient || requestUrl;
  const networkInterfacesFn = deps.networkInterfaces || os.networkInterfaces;
  const hasLocalGlobalV6 = hasGlobalIpv6Interface(networkInterfacesFn);

  if (offline) {
    return {
      offline: true,
      hasLocalGlobalV6,
      reachable: false,
      ip: null,
      countryCode: null,
      regionStatus: 'unknown',
      status: 'info',
      code: 'offline',
    };
  }

  const probeTimeout = Math.min(timeoutMs, 3500);
  let directV6 = null;

  for (const provider of IPV6_PROVIDERS) {
    try {
      const res = await httpClient(provider.url, {
        method: 'GET',
        proxyUrl: null,
        family: 6,
        timeoutMs: probeTimeout,
      });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const parsed = provider.parse(res.body);
        if (parsed && parsed.ip) {
          directV6 = { ...parsed, provider: provider.name };
          break;
        }
      }
    } catch {
      // Expected on IPv4-only / IPv6-disabled networks
    }
  }

  if (!directV6) {
    return {
      offline: false,
      hasLocalGlobalV6,
      reachable: false,
      ip: null,
      countryCode: null,
      regionStatus: 'unknown',
      status: 'pass',
      code: 'ipv6_unreachable',
    };
  }

  const v6RegionStatus = classifyRegion(directV6.countryCode);
  const v4Country = activeIpv4Egress?.countryCode || null;

  if (v6RegionStatus === 'unsupported') {
    return {
      offline: false,
      hasLocalGlobalV6,
      reachable: true,
      ip: directV6.ip,
      countryCode: directV6.countryCode,
      regionStatus: v6RegionStatus,
      provider: directV6.provider,
      status: 'fail',
      code: 'ipv6_unsupported_leak',
    };
  }

  if (v4Country && directV6.countryCode && v4Country !== directV6.countryCode) {
    return {
      offline: false,
      hasLocalGlobalV6,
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
    hasLocalGlobalV6,
    reachable: true,
    ip: directV6.ip,
    countryCode: directV6.countryCode,
    regionStatus: v6RegionStatus,
    provider: directV6.provider,
    status: 'pass',
    code: 'ipv6_aligned',
  };
}
