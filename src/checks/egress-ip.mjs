import { requestUrl } from '../net/http-client.mjs';
import { classifyRegion } from '../data/anthropic-regions.mjs';
import { classifyAsn } from '../data/asn-classifier.mjs';

export function parseCloudflareTrace(body) {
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
    colo: fields.colo || null,
    warp: fields.warp || null,
    tls: fields.tls || null,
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

async function enrichIpMetadata(ip, { proxyUrl = null, family = 4, timeoutMs = 5000 }, deps = {}) {
  const httpClient = deps.httpClient || requestUrl;
  const targets = [
    {
      url: `https://ipwho.is/${encodeURIComponent(ip)}`,
      parse: IP_PROVIDERS[0].parse,
    },
    {
      url: `https://ipinfo.io/${encodeURIComponent(ip)}/json`,
      parse: IP_PROVIDERS[1].parse,
    },
  ];

  for (const target of targets) {
    try {
      const res = await httpClient(target.url, {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : family,
        timeoutMs: Math.min(timeoutMs, 4000),
      });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const meta = target.parse(res.body);
        if (meta) return meta;
      }
    } catch {
      // Ignore enrichment errors; caller still keeps claude.ai trace IP & country
    }
  }
  return null;
}

async function probeIpRisk(ip, { proxyUrl = null, family = 4, timeoutMs = 5000 } = {}, deps = {}) {
  const httpClient = deps.httpClient || requestUrl;
  let meta = { asn: null, org: null, isp: null };

  try {
    const res = await httpClient(`https://api.ipquery.io/${encodeURIComponent(ip)}`, {
      method: 'GET',
      proxyUrl,
      family: proxyUrl ? undefined : family,
      timeoutMs: Math.min(timeoutMs, 2000),
    });
    if (res.statusCode >= 200 && res.statusCode < 300) {
      const data = JSON.parse(res.body);
      if (data?.isp) {
        meta = {
          asn: data.isp.asn || null,
          org: data.isp.org || null,
          isp: data.isp.isp || null,
        };
      }
      const risk = data?.risk || {};
      if (risk.is_vpn || risk.is_tor) {
        return { ...meta, type: 'vpn', subType: null, matchedRule: 'ipquery_risk_vpn' };
      }
      if (risk.is_datacenter || risk.is_proxy) {
        return { ...meta, type: 'datacenter', subType: null, matchedRule: 'ipquery_risk_datacenter' };
      }
      if (risk.is_mobile) {
        return { ...meta, type: 'residential', subType: 'cellular', matchedRule: 'ipquery_risk_mobile' };
      }
    }
  } catch {
    // Ignore primary risk probe failures; continue to secondary fallback
  }

  try {
    const res = await httpClient(
      `http://ip-api.com/json/${encodeURIComponent(ip)}?fields=status,countryCode,isp,org,as,hosting,proxy,mobile`,
      {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : family,
        timeoutMs: Math.min(timeoutMs, 1500),
      }
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      const data = JSON.parse(res.body);
      if (data?.status === 'success') {
        const asMatch = String(data.as || '').match(/^(AS\d+)\s*(.*)$/i);
        const asn = meta.asn || (asMatch ? asMatch[1].toUpperCase() : null);
        const org = meta.org || data.org || (asMatch ? asMatch[2].trim() : null) || null;
        const isp = meta.isp || data.isp || null;
        meta = { asn, org, isp };
        if (data.hosting) {
          return { ...meta, type: 'datacenter', subType: null, matchedRule: 'ipapi_hosting' };
        }
        if (data.proxy) {
          return { ...meta, type: 'vpn', subType: null, matchedRule: 'ipapi_proxy' };
        }
        if (data.mobile) {
          return { ...meta, type: 'residential', subType: 'cellular', matchedRule: 'ipapi_mobile' };
        }
      }
    }
  } catch {
    // Silent fallback
  }

  return meta.asn || meta.org || meta.isp
    ? { ...meta, type: null, subType: null, matchedRule: null }
    : null;
}

async function finalizeEgressResult(parsed, providerName, timingMs, opts = {}, deps = {}) {
  const regionStatus = classifyRegion(parsed.countryCode);
  let merged = { ...parsed };
  let asnProfile = classifyAsn({
    asn: merged.asn,
    org: merged.org,
    isp: merged.isp,
  });

  if (merged.warp === 'on' || merged.warp === 'plus') {
    asnProfile = {
      type: 'vpn',
      subType: null,
      confidence: 'high',
      asnNumber: asnProfile.asnNumber,
      matchedRule: 'cloudflare_warp_trace',
    };
  } else if (asnProfile.type === 'unknown' && merged.ip) {
    const risk = await probeIpRisk(merged.ip, opts, deps);
    if (risk) {
      merged = {
        ...merged,
        asn: merged.asn || risk.asn || null,
        org: merged.org || risk.org || null,
        isp: merged.isp || risk.isp || null,
      };
      asnProfile = classifyAsn({
        asn: merged.asn,
        org: merged.org,
        isp: merged.isp,
      });
      if (asnProfile.type === 'unknown' && risk.type) {
        asnProfile = {
          type: risk.type,
          subType: risk.subType || null,
          confidence: 'medium',
          asnNumber: asnProfile.asnNumber,
          matchedRule: risk.matchedRule,
        };
      }
    }
  }

  return {
    ok: true,
    provider: providerName,
    timingMs,
    ...merged,
    regionStatus,
    asnProfile,
  };
}

/**
 * Probe IPv4 egress metadata: prioritizes claude.ai/cdn-cgi/trace (true Anthropic-facing exit)
 * enriched by ipwho.is/<ip>, with full fallback chain if claude.ai is unreachable.
 * @param {{ proxyUrl?: string | null, family?: 4 | 6, timeoutMs?: number }} [opts]
 * @param {{ httpClient?: typeof requestUrl }} [deps]
 */
export async function probeEgressIp(opts = {}, deps = {}) {
  const httpClient = deps.httpClient || requestUrl;
  const { proxyUrl = null, family = 4, timeoutMs = 5000 } = opts;
  const errors = [];

  // Primary: direct trace from claude.ai itself (accurate under Clash/Mihomo rule mode)
  try {
    const traceRes = await httpClient('https://claude.ai/cdn-cgi/trace', {
      method: 'GET',
      proxyUrl,
      family: proxyUrl ? undefined : family,
      timeoutMs,
    });
    if (traceRes.statusCode >= 200 && traceRes.statusCode < 300) {
      const trace = parseCloudflareTrace(traceRes.body);
      if (trace && trace.ip) {
        const meta = await enrichIpMetadata(trace.ip, { proxyUrl, family, timeoutMs }, deps);
        const merged = {
          ...trace,
          countryCode: trace.countryCode || meta?.countryCode || null,
          country: meta?.country || null,
          city: meta?.city || null,
          asn: meta?.asn || null,
          org: meta?.org || null,
          isp: meta?.isp || null,
          timezone: meta?.timezone || null,
        };
        return await finalizeEgressResult(
          merged,
          'claude.ai-trace',
          traceRes.timingMs,
          { proxyUrl, family, timeoutMs },
          deps
        );
      }
    }
    errors.push(`claude.ai-trace: HTTP ${traceRes.statusCode}`);
  } catch (err) {
    errors.push(`claude.ai-trace: ${err.message}`);
  }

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
          return await finalizeEgressResult(
            parsed,
            provider.name,
            res.timingMs,
            { proxyUrl, family, timeoutMs },
            deps
          );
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
    colo: null,
    warp: null,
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

async function probeApiTrace({ proxyUrl = null, timeoutMs = 5000 }, deps = {}) {
  const httpClient = deps.httpClient || requestUrl;
  try {
    const res = await httpClient('https://api.anthropic.com/cdn-cgi/trace', {
      method: 'GET',
      proxyUrl,
      family: proxyUrl ? undefined : 4,
      timeoutMs: Math.min(timeoutMs, 4500),
    });
    if (res.statusCode >= 200 && res.statusCode < 300) {
      const parsed = parseCloudflareTrace(res.body);
      if (parsed && parsed.ip) {
        return {
          ok: true,
          ip: parsed.ip,
          countryCode: parsed.countryCode,
          colo: parsed.colo,
          warp: parsed.warp,
          timingMs: res.timingMs,
        };
      }
    }
  } catch {
    // Optional trace; do not fail if api trace is unavailable
  }
  return { ok: false, ip: null, countryCode: null, colo: null, warp: null };
}

export function evaluateWebApiSplit(active, apiTrace) {
  if (!active?.ok || !apiTrace?.ok) {
    return { status: 'pass', code: 'unavailable' };
  }
  if (active.countryCode && apiTrace.countryCode && active.countryCode !== apiTrace.countryCode) {
    return {
      status: 'fail',
      code: 'region_split',
      webCountry: active.countryCode,
      apiCountry: apiTrace.countryCode,
    };
  }
  if (active.ip && apiTrace.ip && active.ip !== apiTrace.ip) {
    return {
      status: 'warn',
      code: 'ip_split',
      webIp: active.ip,
      apiIp: apiTrace.ip,
    };
  }
  return { status: 'pass', code: 'aligned' };
}

/**
 * Run egress checks across direct IPv4, env proxy, system proxy, and api.anthropic.com trace.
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
      apiTrace: null,
      webApiSplit: { status: 'pass', code: 'offline' },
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

  const apiTrace = await probeApiTrace({ proxyUrl: activeProxyUrl, timeoutMs }, deps);
  const webApiSplit = evaluateWebApiSplit(active, apiTrace);

  let status = 'pass';
  if (!active?.ok) {
    status = 'warn';
  } else if (active.regionStatus === 'unsupported' || webApiSplit.status === 'fail') {
    status = 'fail';
  } else if (
    active.regionStatus === 'unknown' ||
    active.asnProfile?.type === 'datacenter' ||
    active.asnProfile?.type === 'vpn' ||
    active.asnProfile?.type === 'transit' ||
    webApiSplit.status === 'warn'
  ) {
    status = 'warn';
  } else if (active.asnProfile?.type === 'unknown') {
    status = 'info';
  }

  return {
    offline: false,
    direct,
    envProxy,
    systemProxy,
    active,
    apiTrace,
    webApiSplit,
    activeSource,
    activeProxyUrl,
    status,
  };
}
