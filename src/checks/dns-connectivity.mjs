import dns from 'node:dns/promises';
import fs from 'node:fs/promises';
import net from 'node:net';
import { execFile as execFileCb } from 'node:child_process';
import { createRequire } from 'node:module';
import { promisify } from 'node:util';
import { requestUrl } from '../net/http-client.mjs';
import { classifyRegion } from '../data/anthropic-regions.mjs';

const execFileAsync = promisify(execFileCb);
const require = createRequire(import.meta.url);
const rules = require('../data/rules.json');

export const PRIMARY_HOSTS = ['claude.ai', 'api.anthropic.com'];
export const AUX_HOSTS = ['assets-proxy.anthropic.com', 'console.anthropic.com', 'claude.com'];
export const TARGET_HOSTS = [...PRIMARY_HOSTS, ...AUX_HOSTS];

export const DOMESTIC_CN_DNS = new Set(rules.domesticCnDns);

const OVERSEAS_PUBLIC_DNS = new Set(rules.overseasPublicDns);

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

/**
 * Classify an OS-configured DNS nameserver IP.
 * @param {string} ip
 * @returns {'domestic_cn' | 'local_proxy' | 'overseas_public' | 'private_lan' | 'other'}
 */
export function classifyDnsServer(ip) {
  const normalized = String(ip || '').trim().toLowerCase();
  if (!normalized) return 'other';
  if (DOMESTIC_CN_DNS.has(normalized)) return 'domestic_cn';
  if (
    normalized === '127.0.0.1' ||
    normalized === '::1' ||
    normalized === '198.18.0.1' ||
    normalized === '198.18.0.2'
  ) {
    return 'local_proxy';
  }
  if (OVERSEAS_PUBLIC_DNS.has(normalized)) return 'overseas_public';
  const kind = classifyResolvedIp(normalized);
  if (kind === 'private' || kind === 'loopback' || kind === 'fake_ip') return 'private_lan';
  return 'other';
}

/**
 * Parse unique nameserver IPs from `scutil --dns` output on macOS.
 * Prefers the global DNS configuration section (stops before `(for scoped queries)` so stale per-NIC DHCP DNS
 * doesn't pollute active VPN/TUN DNS), falling back to full output if the global section is empty.
 * @param {string} stdout
 * @returns {string[]}
 */
export function parseMacScutilDns(stdout) {
  if (!stdout || typeof stdout !== 'string') return [];
  const extract = (text) => {
    const seen = new Set();
    for (const line of text.split(/\r?\n/)) {
      const m = line.match(/^\s*nameserver\[\d+\]\s*:\s*([^\s]+)/i);
      if (m && m[1]) {
        seen.add(m[1].trim());
      }
    }
    return [...seen];
  };

  const scopedIdx = stdout.search(/^DNS configuration\s*\(for scoped queries\)/im);
  if (scopedIdx > 0) {
    const globalServers = extract(stdout.slice(0, scopedIdx));
    if (globalServers.length > 0) return globalServers;
  }
  return extract(stdout);
}

/**
 * Parse unique nameserver IPs from Linux `/etc/resolv.conf`.
 * @param {string} content
 * @returns {string[]}
 */
export function parseLinuxResolvConf(content) {
  if (!content || typeof content !== 'string') return [];
  const seen = new Set();
  for (const line of content.split(/\r?\n/)) {
    const stripped = line.replace(/#.*$/, '').trim();
    const m = stripped.match(/^nameserver\s+([^\s]+)/i);
    if (m && m[1]) {
      seen.add(m[1].trim());
    }
  }
  return [...seen];
}

/**
 * Detect configured OS DNS servers (read-only).
 * @param {{ execFile?: Function, readFile?: Function, platform?: string, dnsLookup?: Function, httpClient?: Function }} [deps]
 */
export async function detectSystemDnsServers(deps = {}) {
  if (deps.skipSystemDns) {
    return { servers: [], classified: [], hasDomesticCn: false };
  }

  const platform = deps.platform || process.platform;
  const execFile = deps.execFile || execFileAsync;
  const readFile = deps.readFile || fs.readFile;
  let servers = [];

  try {
    if (platform === 'darwin') {
      const { stdout } = await execFile('scutil', ['--dns'], { timeout: 2500 });
      servers = parseMacScutilDns(stdout);
    } else if (platform === 'linux') {
      const content = await readFile('/etc/resolv.conf', 'utf8');
      servers = parseLinuxResolvConf(content);
    } else if (platform === 'win32') {
      const { stdout } = await execFile(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          'Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ServerAddresses | Select-Object -Unique',
        ],
        { timeout: 2500 }
      );
      servers = [...new Set(String(stdout || '').split(/\r?\n/).map((s) => s.trim()).filter(Boolean))];
    }
  } catch {
    // Non-fatal degradation
  }

  const classified = servers.map((ip) => ({ ip, kind: classifyDnsServer(ip) }));
  const hasDomesticCn = classified.some((s) => s.kind === 'domestic_cn');
  return { servers, classified, hasDomesticCn };
}

/**
 * Probe the actual recursive DNS resolver egress IP using Akamai's `whoami.ds.akahelp.net` TXT record,
 * then geolocate it cleanly.
 * @param {{ proxyUrl?: string | null, timeoutMs?: number }} input
 * @param {{ dnsResolveTxt?: Function, httpClient?: typeof requestUrl, dnsLookup?: Function }} [deps]
 */
export async function probeDnsEgress({ proxyUrl = null, timeoutMs = 5000 } = {}, deps = {}) {
  if (deps.skipDnsEgress) {
    return { probed: false, resolverIp: null, countryCode: null, regionStatus: 'unknown', org: null };
  }

  const dnsResolveTxt = deps.dnsResolveTxt || dns.resolveTxt;
  const httpClient = deps.httpClient || requestUrl;
  const probeTimeout = Math.min(timeoutMs, 3000);

  let resolverIp = null;
  let timerId = null;
  try {
    const records = await Promise.race([
      dnsResolveTxt('whoami.ds.akahelp.net'),
      new Promise((_, reject) => {
        timerId = setTimeout(() => reject(new Error('DNS TXT timeout')), probeTimeout);
      }),
    ]);
    for (const entry of records || []) {
      if (Array.isArray(entry) && entry[0] === 'ns' && entry[1]) {
        resolverIp = String(entry[1]).trim();
        break;
      }
    }
  } catch {
    return { probed: false, resolverIp: null, countryCode: null, regionStatus: 'unknown', org: null };
  } finally {
    if (timerId) clearTimeout(timerId);
  }

  if (!net.isIP(resolverIp || '')) resolverIp = null;
  if (!resolverIp || classifyResolvedIp(resolverIp) !== 'public') {
    return {
      probed: Boolean(resolverIp),
      resolverIp,
      countryCode: null,
      regionStatus: 'unknown',
      org: null,
    };
  }

  let countryCode = null;
  let org = null;
  const geoProviders = [
    {
      url: `https://ipwho.is/${encodeURIComponent(resolverIp)}`,
      parse: (body) => {
        const d = JSON.parse(body);
        if (d.success === false) return null;
        return {
          countryCode: d.country_code || null,
          org: d.connection?.org || d.connection?.isp || null,
        };
      },
    },
    {
      url: `https://ipinfo.io/${encodeURIComponent(resolverIp)}/json`,
      parse: (body) => {
        const d = JSON.parse(body);
        return { countryCode: d.country || null, org: d.org || null };
      },
    },
  ];

  for (const gp of geoProviders) {
    try {
      const res = await httpClient(gp.url, { method: 'GET', proxyUrl, timeoutMs: probeTimeout });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const info = gp.parse(res.body);
        if (info && classifyRegion(info.countryCode) !== 'unknown') {
          countryCode = info.countryCode.trim().toUpperCase();
          org = info.org;
          break;
        }
      }
    } catch {
      // Fallback
    }
  }

  return {
    probed: true,
    resolverIp,
    countryCode,
    regionStatus: classifyRegion(countryCode),
    org,
  };
}

async function probeEndpoint({ host, proxyUrl, timeoutMs, full, isAux = false }, deps) {
  const dnsLookup = deps.dnsLookup || dns.lookup;
  const httpClient = deps.httpClient || requestUrl;

  let records = [];
  let dnsError = null;
  let timer;
  if (full) {
    try {
      records = await Promise.race([
        dnsLookup(host, { all: true }),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error('timeout')), timeoutMs);
        }),
      ]);
    } catch (err) {
      dnsError = err.message === 'timeout' ? 'timeout' : 'lookup_failed';
    } finally {
      clearTimeout(timer);
    }
  }

  const resolvedIps = (records || []).map((r) => ({
    address: r.address,
    family: r.family,
    classification: classifyResolvedIp(r.address),
  }));

  const localDnsPoisoned = resolvedIps.some(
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
      family: proxyUrl ? undefined : 4,
      timeoutMs,
      rejectUnauthorized: true,
    });
    if (res.statusCode === 405) {
      res = await httpClient(`https://${host}/`, {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : 4,
        timeoutMs,
        rejectUnauthorized: true,
      });
    }
    statusCode = res.statusCode;
    timingMs = res.timingMs;
    tlsAuthorized = res.tlsAuthorized;

    // 451 Unavailable For Legal Reasons indicates geo/network block; normal 2xx/3xx/401/403/404 from TLS-verified endpoint is reachable
    if (statusCode >= 500 || statusCode === 429) {
      httpError = 'HTTP ' + statusCode;
    } else if (statusCode === 451) {
      reachable = false;
      httpError = 'HTTP 451 Unavailable For Legal Reasons';
    } else if (statusCode > 0 && tlsAuthorized !== false) {
      reachable = true;
    }
  } catch (err) {
    httpError = /cert|tls|self.signed|unable to verify/i.test(err.message)
      ? 'tls_error' : /timeout|timedout/i.test(err.message) ? 'timeout' : 'request_failed';
  }

  // When an explicit HTTP/SOCKS5 proxy resolves DNS remotely and HTTPS succeeds through it,
  // local ISP DNS poisoning does NOT hijack Claude traffic.
  const hasHijack = localDnsPoisoned && (!proxyUrl || !reachable);

  let status = 'pass';
  let issue = null;

  if (hasHijack) {
    status = 'fail';
    issue = 'dns_hijack';
  } else if (!reachable) {
    status = 'fail';
    issue = httpError === 'tls_error' ? 'tls_error' : 'unreachable';
  } else if (!isAux && timingMs !== null && timingMs > 2000) {
    status = 'warn';
    issue = 'high_latency';
  }

  return {
    host,
    isAux,
    dnsChecked: full,
    dnsError,
    resolvedIps,
    hasFakeIp,
    hasHijack,
    localDnsPoisoned,
    reachable,
    statusCode,
    timingMs,
    tlsAuthorized,
    httpError,
    status,
    issue,
  };
}

async function probeStripeFakeIp({ timeoutMs }, deps) {
  const dnsLookup = deps.dnsLookup || dns.lookup;
  let timer;
  try {
    const records = await Promise.race([
      dnsLookup('checkout.stripe.com', { all: true }),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('timeout')), Math.min(timeoutMs, 2500));
      }),
    ]);
    const ips = (records || []).map((r) => classifyResolvedIp(r.address));
    if (ips.length === 0) return { checked: true, hasFakeIp: null, split: false };
    const hasFakeIp = ips.some((c) => c === 'fake_ip');
    const hasPublic = ips.some((c) => c === 'public');
    return { checked: true, hasFakeIp, split: !hasFakeIp && hasPublic };
  } catch {
    return { checked: false, hasFakeIp: null, split: false };
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Check DNS resolution consistency, Fake-IP awareness, real DNS leak egress, TLS authenticity, and RTT.
 * @param {{ proxyUrl?: string | null, activeEgressCountry?: string | null, timeoutMs?: number, offline?: boolean }} input
 * @param {{ dnsLookup?: Function, dnsResolveTxt?: Function, httpClient?: typeof requestUrl, execFile?: Function, readFile?: Function, platform?: string }} [deps]
 */
export async function runDnsConnectivityCheck(
  { proxyUrl = null, activeEgressCountry = null, timeoutMs = 5000, offline = false, full = false, allowTunDirect = false },
  deps = {}
) {
  const systemDns = await detectSystemDnsServers(deps);

  if (offline || (!full && !proxyUrl && !allowTunDirect)) {
    const offlineDomestic = offline && systemDns.hasDomesticCn;
    return {
      offline,
      endpoints: [],
      auxIssues: [],
      stripeCheck: { checked: false, hasFakeIp: null, split: false },
      status: offlineDomestic ? 'warn' : 'info',
      hasFakeIp: false,
      hasHijack: false,
      maxRttMs: null,
      systemDns,
      dnsEgress: null,
      leakStatus: offlineDomestic ? 'domestic_resolver' : 'unverified',
    };
  }

  const auxSet = new Set(AUX_HOSTS);
  const [endpoints, dnsEgress] = await Promise.all([
    Promise.all(
      TARGET_HOSTS.map((host) =>
        probeEndpoint({ host, proxyUrl, timeoutMs, full, isAux: auxSet.has(host) }, deps)
      )
    ),
    full ? probeDnsEgress({ proxyUrl, timeoutMs }, deps) : null,
  ]);

  const primaryEndpoints = endpoints.filter((e) => !e.isAux);
  const auxEndpoints = endpoints.filter((e) => e.isAux);

  const hasHijack = primaryEndpoints.some((e) => e.hasHijack);
  const hasFakeIp = primaryEndpoints.some((e) => e.hasFakeIp);
  const allFakeIp =
    primaryEndpoints.length > 0 &&
    primaryEndpoints.every((e) => e.resolvedIps.length > 0 && e.resolvedIps.every((ip) => ip.classification === 'fake_ip'));
  const primaryAllReachable =
    primaryEndpoints.length === PRIMARY_HOSTS.length &&
    primaryEndpoints.every((e) => e.reachable && !e.hasHijack);

  const auxIssues = [];
  if (primaryAllReachable) {
    for (const ep of auxEndpoints) {
      if (ep.hasHijack) {
        auxIssues.push({ host: ep.host, reason: 'dns_hijack' });
      } else if (!ep.reachable) {
        auxIssues.push({ host: ep.host, reason: ep.issue || 'unreachable' });
      } else if (full && allFakeIp && ep.resolvedIps.length > 0 && !ep.hasFakeIp) {
        auxIssues.push({ host: ep.host, reason: 'fakeip_bypass' });
      }
    }
  }

  const stripeCheck = full && allFakeIp
    ? await probeStripeFakeIp({ timeoutMs }, deps)
    : { checked: false, hasFakeIp: null, split: false };

  const anyFail = primaryEndpoints.some((e) => e.status === 'fail');
  const anyWarn = primaryEndpoints.some((e) => e.status === 'warn') || auxIssues.length > 0;

  const rtts = primaryEndpoints.map((e) => e.timingMs).filter((v) => typeof v === 'number');
  const maxRttMs = rtts.length > 0 ? Math.max(...rtts) : null;

  const hasDomesticOsDns = Boolean(systemDns.hasDomesticCn);
  let leakStatus = dnsEgress?.countryCode ? 'clean' : 'unverified';

  if (dnsEgress?.regionStatus === 'unsupported') {
    leakStatus = 'leak_unsupported';
  } else if (
    activeEgressCountry &&
    dnsEgress?.countryCode &&
    dnsEgress.countryCode !== activeEgressCountry &&
    hasDomesticOsDns
  ) {
    leakStatus = 'leak_mismatch';
  } else if (full && !allFakeIp && hasDomesticOsDns && !dnsEgress?.countryCode) {
    leakStatus = 'domestic_resolver';
  } else if (allFakeIp && hasDomesticOsDns && !dnsEgress?.countryCode) {
    leakStatus = 'fakeip_domestic_underlying';
  }

  let status = 'pass';
  if (anyFail || hasHijack || leakStatus === 'leak_unsupported') {
    status = 'fail';
  } else if (anyWarn || leakStatus === 'leak_mismatch' || leakStatus === 'domestic_resolver') {
    status = 'warn';
  }

  return {
    offline: false,
    endpoints,
    auxIssues,
    stripeCheck,
    status,
    hasFakeIp,
    hasHijack,
    maxRttMs,
    systemDns,
    dnsEgress,
    leakStatus,
  };
}
