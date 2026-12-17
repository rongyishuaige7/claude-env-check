import { requestUrl } from '../net/http-client.mjs';
import { classifyRegion } from '../data/anthropic-regions.mjs';
import { classifyAsn } from '../data/asn-classifier.mjs';

function parseCloudflareTrace(body) {
  const fields = {};
  for (const line of String(body || '').split(/\r?\n/)) {
    const idx = line.indexOf('=');
    if (idx > 0) {
      fields[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
    }
  }
  if (!fields.ip) return null;
  return {
    ip: fields.ip,
    countryCode: fields.loc || null,
    country: null,
    city: null,
    asn: null,
    org: null,
    isp: null,
    timezone: null,
  };
}

const IP_PROVIDERS = [
  {
    name: 'ipwho.is',
    url: 'https://ipwho.is/',
    parse: (body) => {
      const data = JSON.parse(body);
      if (data.success === false || !data.ip) return null;
      return {
        ip: data.ip,
        countryCode: data.country_code || null,
        country: data.country || null,
        city: data.city || null,
        asn: data.connection?.asn ? `AS${data.connection.asn}` : null,
        org: data.connection?.org || null,
        isp: data.connection?.isp || null,
        timezone: data.timezone?.id || null,
      };
    },
  },
  {
    name: 'ipinfo.io',
    url: 'https://ipinfo.io/json',
    parse: (body) => {
      const data = JSON.parse(body);
      if (!data.ip) return null;
      const orgStr = String(data.org || '');
      const asnMatch = orgStr.match(/^(AS\d+)\s*(.*)$/i);
      return {
        ip: data.ip,
        countryCode: data.country || null,
        country: null,
        city: data.city || null,
        asn: asnMatch ? asnMatch[1].toUpperCase() : null,
        org: asnMatch ? asnMatch[2].trim() || orgStr : orgStr || null,
        isp: null,
        timezone: data.timezone || null,
      };
    },
  },
  {
    name: 'ipapi.co',
    url: 'https://ipapi.co/json/',
    parse: (body) => {
      const data = JSON.parse(body);
      if (data.error || !data.ip) return null;
      return {
        ip: data.ip,
        countryCode: data.country_code || null,
        country: data.country_name || null,
        city: data.city || null,
        asn: data.asn || null,
        org: data.org || null,
        isp: data.org || null,
        timezone: data.timezone || null,
      };
    },
  },
  {
    name: 'cloudflare-trace',
    url: 'https://cloudflare.com/cdn-cgi/trace',
    parse: parseCloudflareTrace,
  },
];

/**
 * Probe IPv4 egress metadata with multi-provider fallback.
 * @param {{ proxyUrl?: string | null, family?: 4 | 6, timeoutMs?: number }} [opts]
 * @param {{ httpClient?: typeof requestUrl }} [deps]
 */
export async function probeEgressIp(opts = {}, deps = {}) {
  const httpClient = deps.httpClient || requestUrl;
  const { proxyUrl = null, family = 4, timeoutMs = 5000 } = opts;
  const errors = [];

  for (const provider of IP_PROVIDERS) {
    try {
      const res = await httpClient(provider.url, {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : family,
        timeoutMs,
      });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const parsed = provider.parse(res.body);
        if (parsed && parsed.ip) {
          const regionStatus = classifyRegion(parsed.countryCode);
          const asnProfile = classifyAsn({
            asn: parsed.asn,
            org: parsed.org,
            isp: parsed.isp,
          });
          return {
            ok: true,
            provider: provider.name,
            timingMs: res.timingMs,
            ...parsed,
            regionStatus,
            asnProfile,
          };
        }
      }
      errors.push(`${provider.name}: HTTP ${res.statusCode}`);
    } catch (err) {
      errors.push(`${provider.name}: ${err.message}`);
    }
  }

  return {
    ok: false,
    provider: null,
    ip: null,
    countryCode: null,
    country: null,
    city: null,
    asn: null,
    org: null,
    isp: null,
    timezone: null,
    regionStatus: 'unknown',
    asnProfile: { type: 'unknown', confidence: 'low', asnNumber: null, matchedRule: 'none' },
    errors,
  };
}

/**
 * Run egress checks across direct IPv4, env proxy, and system proxy (deduplicated).
 * @param {{ proxyConfig: any, timeoutMs?: number, offline?: boolean }} input
 * @param {{ httpClient?: typeof requestUrl }} [deps]
 */
export async function runEgressChecks({ proxyConfig, timeoutMs = 5000, offline = false }, deps = {}) {
  if (offline) {
    return {
      offline: true,
      direct: null,
      envProxy: null,
      systemProxy: null,
      active: null,
      activeSource: 'offline',
      activeProxyUrl: null,
      status: 'info',
    };
  }

  const envRawUrl = proxyConfig?.env?.rawPrimary || null;
  const sysRawUrl = proxyConfig?.system?.rawUrl || null;

  const directPromise = probeEgressIp({ proxyUrl: null, family: 4, timeoutMs }, deps);
  const envPromise = envRawUrl
    ? probeEgressIp({ proxyUrl: envRawUrl, timeoutMs }, deps)
    : Promise.resolve(null);

  let sysPromise;
  if (sysRawUrl && sysRawUrl === envRawUrl) {
    sysPromise = envPromise;
  } else if (sysRawUrl) {
    sysPromise = probeEgressIp({ proxyUrl: sysRawUrl, timeoutMs }, deps);
  } else {
    sysPromise = Promise.resolve(null);
  }

  const [direct, envProxy, systemProxy] = await Promise.all([
    directPromise,
    envPromise,
    sysPromise,
  ]);

  let active = direct;
  let activeSource = 'direct';
  let activeProxyUrl = null;

  if (envRawUrl && envProxy?.ok) {
    active = envProxy;
    activeSource = 'env_proxy';
    activeProxyUrl = envRawUrl;
  } else if (sysRawUrl && systemProxy?.ok) {
    active = systemProxy;
    activeSource = 'system_proxy';
    activeProxyUrl = sysRawUrl;
  } else if (envRawUrl) {
    active = envProxy;
    activeSource = 'env_proxy';
    activeProxyUrl = envRawUrl;
  } else if (sysRawUrl) {
    active = systemProxy;
    activeSource = 'system_proxy';
    activeProxyUrl = sysRawUrl;
  }

  let status = 'pass';
  if (!active?.ok) {
    status = 'warn';
  } else if (active.regionStatus === 'unsupported') {
    status = 'fail';
  } else if (
    active.regionStatus === 'unknown' ||
    active.asnProfile?.type === 'datacenter' ||
    active.asnProfile?.type === 'vpn'
  ) {
    status = 'warn';
  }

  return {
    offline: false,
    direct,
    envProxy,
    systemProxy,
    active,
    activeSource,
    activeProxyUrl,
    status,
  };
}
