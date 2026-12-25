import net from 'node:net';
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
  if (!net.isIP(fields.ip || '') || !/^[a-z]{2}$/i.test(fields.loc || '')) return null;
  const rawTs = Number(fields.ts);
  const serverTs = Number.isFinite(rawTs) && rawTs > 1577836800 ? rawTs : null;
  return {
    ip: fields.ip,
    countryCode: fields.loc.toUpperCase(),
    colo: /^[A-Z]{3}$/.test(fields.colo) ? fields.colo : null,
    warp: ['on', 'off', 'plus'].includes(fields.warp) ? fields.warp : null,
    tls: /^TLSv[\d.]+$/.test(fields.tls) ? fields.tls : null,
    serverTs,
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
  if (!ip || net.isIP(String(ip).trim()) === 0) return null;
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
        if (meta?.ip === ip) return meta;
      }
    } catch {
      // Ignore enrichment errors; caller still keeps claude.ai trace IP & country
    }
  }
  return null;
}

/**
 * HTTPS-only real-time IP risk & ASN enrichment fallback.
 * Never makes plaintext HTTP calls.
 */
async function probeIpRisk(ip, { proxyUrl = null, family = 4, timeoutMs = 5000 } = {}, deps = {}) {
  if (!ip || net.isIP(String(ip).trim()) === 0) return null;
  const httpClient = deps.httpClient || requestUrl;
  let meta = { asn: null, org: null, isp: null };

  // 1) Primary HTTPS risk + ASN intelligence: api.ipquery.io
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
      if (classifyAsn(meta).type !== 'unknown') {
        return { ...meta, type: null, subType: null, matchedRule: null };
      }
    }
  } catch {
    // Ignore primary risk probe failures; continue to secondary HTTPS fallback
  }

  // 2) Secondary HTTPS fallback: api.ipapi.is
  try {
    const res = await httpClient(
      `https://api.ipapi.is/?q=${encodeURIComponent(ip)}`,
      {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : family,
        timeoutMs: Math.min(timeoutMs, 2000),
      }
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      const data = JSON.parse(res.body);
      const rawAsnField = typeof data?.asn === 'object' && data.asn ? `AS${data.asn.asn || ''} ${data.asn.org || ''}` : String(data?.asn || '');
      const asMatch = rawAsnField.trim().match(/^(AS\d+)\s*(.*)$/i);
      const asn = meta.asn || (asMatch ? asMatch[1].toUpperCase() : null);
      const org =
        meta.org ||
        (typeof data?.asn === 'object' ? data.asn?.org : null) ||
        (typeof data?.company === 'string' ? data.company : data?.company?.name) ||
        (asMatch ? asMatch[2].trim() : null) ||
        null;
      const isp = meta.isp || (typeof data?.company === 'string' ? data.company : data?.company?.name) || null;
      meta = { asn, org, isp };

      if (data?.is_vpn || data?.is_tor) {
        return { ...meta, type: 'vpn', subType: null, matchedRule: 'ipapi_is_vpn' };
      }
      if (data?.is_datacenter || data?.is_proxy) {
        return { ...meta, type: 'datacenter', subType: null, matchedRule: 'ipapi_is_datacenter' };
      }
      if (data?.is_mobile) {
        return { ...meta, type: 'residential', subType: 'cellular', matchedRule: 'ipapi_is_mobile' };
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
  const { enrich = true } = opts;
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
  } else if (enrich && asnProfile.type === 'unknown' && merged.ip) {
    const risk = await probeIpRisk(merged.ip, opts, deps);
    if (risk) {
      merged = {
        ...merged,
        asn: merged.asn || risk.asn || null,
        org: merged.org || risk.org || null,
        isp: merged.isp || risk.isp || null,
      };
      const reclassified = classifyAsn({
        asn: merged.asn,
        org: merged.org,
        isp: merged.isp,
      });
      // Prevent weak residential keyword matches (e.g. "Telecom") from overriding explicit live risk flags
      if (reclassified.type !== 'unknown' && (reclassified.confidence === 'high' || !risk.type)) {
        asnProfile = reclassified;
      } else if (risk.type) {
        asnProfile = {
          type: risk.type,
          subType: risk.subType || null,
          confidence: 'medium',
          asnNumber: reclassified.asnNumber,
          matchedRule: risk.matchedRule,
        };
      } else {
        asnProfile = reclassified;
      }
    }
  }

  return {
    ok: true,
    provider: providerName,
    evidence: providerName === 'claude.ai-trace' ? 'verified' : 'reference',
    timingMs,
    ...merged,
    regionStatus,
    asnProfile,
    _enriched: enrich,
  };
}

/**
 * Probe IPv4 egress metadata: prioritizes claude.ai/cdn-cgi/trace (true Anthropic-facing exit)
 * enriched by ipwho.is/<ip>, with fallback chain if claude.ai is unreachable.
 * When `enrich: false`, skips metadata/risk enrichment and bounds fallbacks for fast split comparison.
 * @param {{ proxyUrl?: string | null, family?: 4 | 6, timeoutMs?: number, enrich?: boolean }} [opts]
 * @param {{ httpClient?: typeof requestUrl }} [deps]
 */
export async function probeEgressIp(opts = {}, deps = {}) {
  const { proxyUrl = null, family = 4, timeoutMs = 5000, enrich = true } = opts;
  const send = deps.httpClient || requestUrl;
  const deadline = performance.now() + timeoutMs;
  const httpClient = (url, options) => {
    const remaining = Math.ceil(deadline - performance.now());
    if (remaining <= 0) throw new Error('Provider timeout');
    return send(url, { ...options, timeoutMs: Math.min(remaining, options.timeoutMs) });
  };
  deps = { ...deps, httpClient };
  const errors = [];
  const errorKind = err => /timeout|timedout/i.test(err.message) ? 'timeout' : 'request_failed';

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
      if (trace && classifyRegion(trace.countryCode) !== 'unknown') {
        const nowSec = (deps.nowMs ? deps.nowMs() : Date.now()) / 1000;
        const clockSkewSec = typeof trace.serverTs === 'number' ? Math.round(nowSec - trace.serverTs) : null;
        const meta = enrich ? await enrichIpMetadata(trace.ip, { proxyUrl, family, timeoutMs }, deps) : null;
        const merged = {
          ...trace,
          clockSkewSec,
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
          { proxyUrl, family, timeoutMs, enrich },
          deps
        );
      }
    }
    errors.push(`claude.ai-trace: HTTP ${traceRes.statusCode}`);
  } catch (err) {
    if (proxyUrl && /ECONNREFUSED|proxy CONNECT failed with HTTP 407|SOCKS5 username/i.test([err.code, err.message].join(' '))) {
      return { ok: false, evidence: 'unavailable', errors: ['proxy_down'] };
    }
    errors.push('claude.ai-trace: ' + errorKind(err));
  }

  // Lightweight comparison probes only need ipwho.is + cloudflare-trace fallback to avoid 25s stall on blocked direct links
  const providers = enrich ? IP_PROVIDERS : [IP_PROVIDERS[0], IP_PROVIDERS[3]];
  for (const provider of providers) {
    try {
      const res = await httpClient(provider.url, {
        method: 'GET',
        proxyUrl,
        family: proxyUrl ? undefined : family,
        timeoutMs,
      });
      if (res.statusCode >= 200 && res.statusCode < 300) {
        const parsed = provider.parse(res.body);
        if (parsed && net.isIP(parsed.ip) && /^[A-Z]{2}$/i.test(parsed.countryCode)) {
          const nowSec = (deps.nowMs ? deps.nowMs() : Date.now()) / 1000;
          const clockSkewSec = typeof parsed.serverTs === 'number' ? Math.round(nowSec - parsed.serverTs) : null;
          return await finalizeEgressResult(
            { ...parsed, ...(clockSkewSec !== null ? { clockSkewSec } : {}) },
            provider.name,
            res.timingMs,
            { proxyUrl, family, timeoutMs, enrich },
            deps
          );
        }
      }
      errors.push(`${provider.name}: HTTP ${res.statusCode}`);
    } catch (err) {
      errors.push(`${provider.name}: ${errorKind(err)}`);
    }
  }

  return {
    ok: false,
    provider: null,
    evidence: 'unavailable',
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

async function ensureEnriched(entry, opts, deps) {
  if (!entry || !entry.ok || entry._enriched) return entry;
  let merged = { ...entry };
  if (!merged.asn && !merged.org && merged.ip) {
    const meta = await enrichIpMetadata(merged.ip, opts, deps);
    if (meta) {
      merged = {
        ...merged,
        countryCode: merged.countryCode || meta.countryCode || null,
        country: merged.country || meta.country || null,
        city: merged.city || meta.city || null,
        asn: merged.asn || meta.asn || null,
        org: merged.org || meta.org || null,
        isp: merged.isp || meta.isp || null,
        timezone: merged.timezone || meta.timezone || null,
      };
    }
  }
  return finalizeEgressResult(merged, merged.provider, merged.timingMs, { ...opts, enrich: true }, deps);
}

function stripInternalFlags(entry) {
  if (!entry) return entry;
  const { _enriched, serverTs, ...rest } = entry;
  return rest;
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
      if (parsed && classifyRegion(parsed.countryCode) !== 'unknown') {
        const nowSec = (deps.nowMs ? deps.nowMs() : Date.now()) / 1000;
        const clockSkewSec = typeof parsed.serverTs === 'number' ? Math.round(nowSec - parsed.serverTs) : null;
        return {
          ok: true,
          ip: parsed.ip,
          countryCode: parsed.countryCode,
          colo: parsed.colo,
          warp: parsed.warp,
          clockSkewSec,
          timingMs: res.timingMs,
        };
      }
    }
  } catch {
    // Optional trace; do not fail if api trace is unavailable
  }
  return { ok: false, ip: null, countryCode: null, colo: null, warp: null, clockSkewSec: null };
}

export function evaluateWebApiSplit(active, apiTrace) {
  if (!active?.ok || active.provider !== 'claude.ai-trace' || !apiTrace?.ok) {
    return { status: 'info', code: 'unavailable' };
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
export async function runEgressChecks({ proxyConfig, timeoutMs = 5000, offline = false, full = false, allowTunDirect = false }, deps = {}) {
  const envRawUrl = proxyConfig?.env?.rawPrimary || null;
  const sysRawUrl = proxyConfig?.system?.rawUrl || null;
  const hasExplicitProxy = Boolean(envRawUrl || sysRawUrl);
  const tunDefaultRoute = Boolean(allowTunDirect && !full && !hasExplicitProxy);

  if (offline || (!full && !hasExplicitProxy && !tunDefaultRoute)) {
    return {
      offline,
      direct: null,
      envProxy: null,
      systemProxy: null,
      active: null,
      apiTrace: null,
      webApiSplit: { status: 'info', code: offline ? 'offline' : 'unavailable' },
      activeSource: offline ? 'offline' : 'unverified',
      activeProxyUrl: null,
      envProxyFailed: false,
      systemProxyFailed: false,
      status: 'info',
    };
  }

  const directPromise = (!full && !tunDefaultRoute) ? null : probeEgressIp(
    {
      proxyUrl: null,
      family: 4,
      timeoutMs: hasExplicitProxy ? Math.min(timeoutMs, 3000) : timeoutMs,
      enrich: !hasExplicitProxy,
    },
    deps
  );
  const envPromise = envRawUrl
    ? probeEgressIp({ proxyUrl: envRawUrl, timeoutMs, enrich: true }, deps)
    : Promise.resolve(null);

  let sysPromise;
  if (sysRawUrl && sysRawUrl === envRawUrl) {
    sysPromise = envPromise;
  } else if (sysRawUrl) {
    sysPromise = probeEgressIp({ proxyUrl: sysRawUrl, timeoutMs, enrich: !envRawUrl }, deps);
  } else {
    sysPromise = Promise.resolve(null);
  }

  const [direct, envProxy, rawSystemProxy] = await Promise.all([
    directPromise,
    envPromise,
    sysPromise,
  ]);

  let systemProxy = rawSystemProxy;
  let active = direct;
  let activeSource = tunDefaultRoute ? 'tun_proxy' : 'direct';
  let activeProxyUrl = null;

  if (envRawUrl && envProxy?.ok) {
    active = envProxy;
    activeSource = 'env_proxy';
    activeProxyUrl = envRawUrl;
  } else if (sysRawUrl && systemProxy?.ok) {
    systemProxy = await ensureEnriched(systemProxy, { proxyUrl: sysRawUrl, timeoutMs }, deps);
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

  const apiTrace = active?.errors?.includes('proxy_down')
    ? null : await probeApiTrace({ proxyUrl: activeProxyUrl, timeoutMs }, deps);
  const webApiSplit = evaluateWebApiSplit(active, apiTrace);
  const envProxyFailed = Boolean(envRawUrl && !envProxy?.ok);
  const systemProxyFailed = Boolean(sysRawUrl && !systemProxy?.ok);

  let status = 'pass';
  if ([active, envProxy, systemProxy].some(p => p?.regionStatus === 'unsupported') ||
      webApiSplit.status === 'fail' ||
      classifyRegion(apiTrace?.countryCode) === 'unsupported') {
    status = 'fail';
  } else if (!active?.ok || active.evidence !== 'verified') {
    status = 'warn';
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
    direct: full ? stripInternalFlags(direct) : null,
    envProxy: stripInternalFlags(envProxy),
    systemProxy: stripInternalFlags(systemProxy),
    active: stripInternalFlags(active),
    apiTrace,
    webApiSplit,
    activeSource,
    activeProxyUrl,
    envProxyFailed,
    systemProxyFailed,
    status,
  };
}
