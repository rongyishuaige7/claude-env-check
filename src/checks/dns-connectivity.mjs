import dns from 'node:dns/promises';
import net from 'node:net';
import { requestUrl } from '../net/http-client.mjs';

export const TARGET_HOSTS = ['claude.ai', 'api.anthropic.com'];

/**
 * Classify a resolved IP address into public, fake_ip (Clash/Mihomo/Surge 198.18.0.0/15),
 * loopback, unspecified, or private/link-local.
 * @param {string} ip
 * @returns {'public' | 'fake_ip' | 'loopback' | 'unspecified' | 'private' | 'unknown'}
 */
export function classifyResolvedIp(ip) {
  if (!ip || typeof ip !== 'string') return 'unknown';
  const normalized = ip.trim().toLowerCase();

  if (net.isIPv4(normalized)) {
    const [a, b] = normalized.split('.').map(Number);
    if (a === 127) return 'loopback';
    if (a === 0) return 'unspecified';
    if (a === 10) return 'private';
    if (a === 172 && b >= 16 && b <= 31) return 'private';
    if (a === 192 && b === 168) return 'private';
    if (a === 169 && b === 254) return 'private';
    // 198.18.0.0/15 (198.18.x.x - 198.19.x.x) RFC 2544 benchmarking block, used by Clash/Mihomo/Surge Fake-IP
    if (a === 198 && (b === 18 || b === 19)) return 'fake_ip';
    return 'public';
  }

  if (net.isIPv6(normalized)) {
    if (normalized === '::1') return 'loopback';
    if (normalized === '::') return 'unspecified';
    if (normalized.startsWith('fe80:') || normalized.startsWith('fc') || normalized.startsWith('fd')) {
      return 'private';
    }
    return 'public';
  }

  return 'unknown';
}

async function probeEndpoint({ host, proxyUrl, timeoutMs }, deps) {
  const dnsLookup = deps.dnsLookup || dns.lookup;
  const httpClient = deps.httpClient || requestUrl;

  let records = [];
  let dnsError = null;
  try {
    records = await dnsLookup(host, { all: true });
  } catch (err) {
    dnsError = err.message;
  }

  const resolvedIps = (records || []).map((r) => ({
    address: r.address,
    family: r.family,
    classification: classifyResolvedIp(r.address),
  }));

  const hasHijack = resolvedIps.some(
    (r) => r.classification === 'loopback' || r.classification === 'unspecified' || r.classification === 'private'
  );
  const hasFakeIp = resolvedIps.some((r) => r.classification === 'fake_ip');

  let reachable = false;
  let statusCode = null;
  let timingMs = null;
  let tlsAuthorized = null;
  let httpError = null;

  try {
    let res = await httpClient(`https://${host}/`, {
      method: 'HEAD',
      proxyUrl,
      timeoutMs,
      rejectUnauthorized: true,
    });
    if (res.statusCode === 405) {
      res = await httpClient(`https://${host}/`, {
        method: 'GET',
        proxyUrl,
        timeoutMs,
        rejectUnauthorized: true,
      });
    }
    statusCode = res.statusCode;
    timingMs = res.timingMs;
    tlsAuthorized = res.tlsAuthorized;

    // 451 Unavailable For Legal Reasons indicates geo/network block; normal 2xx/3xx/401/403/404 from TLS-verified endpoint is reachable
    if (statusCode === 451) {
      reachable = false;
      httpError = 'HTTP 451 Unavailable For Legal Reasons';
    } else if (statusCode > 0 && tlsAuthorized !== false) {
      reachable = true;
    }
  } catch (err) {
    httpError = err.message;
  }

  let status = 'pass';
  let issue = null;

  if (hasHijack) {
    status = 'fail';
    issue = 'dns_hijack';
  } else if (!reachable) {
    status = 'fail';
    issue = httpError && /cert|tls|self.signed|unable to verify/i.test(httpError)
      ? 'tls_error'
      : 'unreachable';
  } else if (timingMs !== null && timingMs > 2000) {
    status = 'warn';
    issue = 'high_latency';
  }

  return {
    host,
    dnsError,
    resolvedIps,
    hasFakeIp,
    hasHijack,
    reachable,
    statusCode,
    timingMs,
    tlsAuthorized,
    httpError,
    status,
    issue,
  };
}

/**
 * Check DNS resolution consistency, Fake-IP awareness, TLS authenticity, and RTT to Anthropic endpoints.
 * @param {{ proxyUrl?: string | null, timeoutMs?: number, offline?: boolean }} input
 * @param {{ dnsLookup?: Function, httpClient?: typeof requestUrl }} [deps]
 */
export async function runDnsConnectivityCheck(
  { proxyUrl = null, timeoutMs = 5000, offline = false },
  deps = {}
) {
  if (offline) {
    return {
      offline: true,
      endpoints: [],
      status: 'info',
      hasFakeIp: false,
      hasHijack: false,
      maxRttMs: null,
    };
  }

  const endpoints = await Promise.all(
    TARGET_HOSTS.map((host) => probeEndpoint({ host, proxyUrl, timeoutMs }, deps))
  );

  const hasHijack = endpoints.some((e) => e.hasHijack);
  const hasFakeIp = endpoints.some((e) => e.hasFakeIp);
  const anyFail = endpoints.some((e) => e.status === 'fail');
  const anyWarn = endpoints.some((e) => e.status === 'warn');

  const rtts = endpoints.map((e) => e.timingMs).filter((v) => typeof v === 'number');
  const maxRttMs = rtts.length > 0 ? Math.max(...rtts) : null;

  let status = 'pass';
  if (anyFail || hasHijack) status = 'fail';
  else if (anyWarn) status = 'warn';

  return {
    offline: false,
    endpoints,
    status,
    hasFakeIp,
    hasHijack,
    maxRttMs,
  };
}
