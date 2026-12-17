import { execFile as execFileCb } from 'node:child_process';
import { promisify } from 'node:util';
import { redactProxyUrl } from '../net/redact.mjs';

const execFileAsync = promisify(execFileCb);

const ANTHROPIC_DOMAINS = ['claude.ai', 'api.anthropic.com', 'anthropic.com'];

/**
 * Parse `scutil --proxy` output on macOS.
 * @param {string} stdout
 */
export function parseMacScutilProxy(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { enabled: false, url: null, http: null, https: null, socks: null };
  }

  const map = {};
  for (const line of stdout.split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Za-z0-9_]+)\s*:\s*(.+?)\s*$/);
    if (m) {
      map[m[1]] = m[2];
    }
  }

  const httpEnabled = map.HTTPEnable === '1' && map.HTTPProxy && map.HTTPPort;
  const httpsEnabled = map.HTTPSEnable === '1' && map.HTTPSProxy && map.HTTPSPort;
  const socksEnabled = map.SOCKSEnable === '1' && map.SOCKSProxy && map.SOCKSPort;

  const http = httpEnabled ? `http://${map.HTTPProxy}:${map.HTTPPort}` : null;
  const https = httpsEnabled ? `http://${map.HTTPSProxy}:${map.HTTPSPort}` : null;
  const socks = socksEnabled ? `socks5://${map.SOCKSProxy}:${map.SOCKSPort}` : null;

  const primary = https || http || socks || null;
  const pacEnabled = map.ProxyAutoConfigEnable === '1';

  return {
    enabled: Boolean(primary || pacEnabled),
    url: primary,
    http,
    https,
    socks,
    pacEnabled,
  };
}

/**
 * Parse Windows `reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings"` output.
 * @param {string} stdout
 */
export function parseWindowsRegProxy(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { enabled: false, url: null, http: null, https: null, socks: null };
  }

  let proxyEnable = false;
  let proxyServer = '';
  let autoConfigUrl = '';

  for (const line of stdout.split(/\r?\n/)) {
    const enableMatch = line.match(/^\s*ProxyEnable\s+REG_DWORD\s+(0x[0-9a-fA-F]+|\d+)/i);
    if (enableMatch) {
      const val = Number(enableMatch[1]);
      proxyEnable = val === 1;
    }
    const serverMatch = line.match(/^\s*ProxyServer\s+REG_SZ\s+(.+?)\s*$/i);
    if (serverMatch) {
      proxyServer = serverMatch[1].trim();
    }
    const pacMatch = line.match(/^\s*AutoConfigURL\s+REG_SZ\s+(.+?)\s*$/i);
    if (pacMatch) {
      autoConfigUrl = pacMatch[1].trim();
    }
  }

  if (!proxyEnable && !autoConfigUrl) {
    return { enabled: false, url: null, http: null, https: null, socks: null };
  }

  let http = null;
  let https = null;
  let socks = null;

  if (proxyEnable && proxyServer) {
    if (proxyServer.includes('=')) {
      for (const part of proxyServer.split(';')) {
        const [proto, hostPort] = part.split('=').map((s) => s.trim());
        if (!proto || !hostPort) continue;
        const p = proto.toLowerCase();
        if (p === 'http') http = hostPort.includes('://') ? hostPort : `http://${hostPort}`;
        if (p === 'https') https = hostPort.includes('://') ? hostPort : `http://${hostPort}`;
        if (p === 'socks') socks = hostPort.includes('://') ? hostPort : `socks5://${hostPort}`;
      }
    } else {
      const normalized = proxyServer.includes('://') ? proxyServer : `http://${proxyServer}`;
      http = normalized;
      https = normalized;
    }
  }

  const primary = https || http || socks || null;
  return {
    enabled: Boolean(primary || autoConfigUrl),
    url: primary,
    http,
    https,
    socks,
    pacEnabled: Boolean(autoConfigUrl),
  };
}

/**
 * Parse GNOME gsettings proxy values on Linux.
 * @param {{ mode?: string, httpHost?: string, httpPort?: string, httpsHost?: string, httpsPort?: string, socksHost?: string, socksPort?: string }} values
 */
export function parseLinuxGsettingsProxy(values = {}) {
  const clean = (v) => String(v || '').trim().replace(/^'+|'+$/g, '');
  const mode = clean(values.mode);
  if (mode !== 'manual' && mode !== 'auto') {
    return { enabled: false, url: null, http: null, https: null, socks: null };
  }
  const hHost = clean(values.httpHost);
  const hPort = Number(clean(values.httpPort));
  const sHost = clean(values.httpsHost);
  const sPort = Number(clean(values.httpsPort));
  const kHost = clean(values.socksHost);
  const kPort = Number(clean(values.socksPort));

  const http = hHost && hPort > 0 ? `http://${hHost}:${hPort}` : null;
  const https = sHost && sPort > 0 ? `http://${sHost}:${sPort}` : null;
  const socks = kHost && kPort > 0 ? `socks5://${kHost}:${kPort}` : null;
  const primary = https || http || socks || null;

  return {
    enabled: Boolean(primary || mode === 'auto'),
    url: primary,
    http,
    https,
    socks,
    pacEnabled: mode === 'auto',
  };
}

/**
 * Read proxy environment variables (uppercase and lowercase).
 * Keeps raw primary URL strictly internal for active probing while exposing redacted values for reports.
 * @param {Record<string, string | undefined>} env
 */
export function readEnvProxies(env = process.env) {
  const pick = (upper, lower) => {
    const val = env[upper] || env[lower] || '';
    return typeof val === 'string' && val.trim() ? val.trim() : null;
  };

  const httpsProxyRaw = pick('HTTPS_PROXY', 'https_proxy');
  const httpProxyRaw = pick('HTTP_PROXY', 'http_proxy');
  const allProxyRaw = pick('ALL_PROXY', 'all_proxy');
  const noProxyRaw = pick('NO_PROXY', 'no_proxy');

  const rawPrimary = httpsProxyRaw || allProxyRaw || httpProxyRaw || null;

  return {
    enabled: Boolean(rawPrimary),
    rawPrimary,
    primary: redactProxyUrl(rawPrimary),
    httpsProxy: redactProxyUrl(httpsProxyRaw),
    httpProxy: redactProxyUrl(httpProxyRaw),
    allProxy: redactProxyUrl(allProxyRaw),
    noProxy: noProxyRaw,
  };
}

/**
 * Check whether NO_PROXY bypasses Anthropic or Claude domains.
 * @param {string | null | undefined} noProxy
 */
export function checkNoProxyRisk(noProxy) {
  if (!noProxy || typeof noProxy !== 'string') {
    return { bypassed: false, matchedPatterns: [] };
  }

  const tokens = noProxy
    .split(',')
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);

  const matched = [];
  for (const token of tokens) {
    if (token === '*') {
      matched.push(token);
      continue;
    }
    const clean = token.replace(/^\./, '').replace(/:\d+$/, '');
    if (
      ANTHROPIC_DOMAINS.some(
        (domain) => clean === domain || domain.endsWith(`.${clean}`) || clean.endsWith(`.${domain}`)
      )
    ) {
      matched.push(token);
    }
  }

  return {
    bypassed: matched.length > 0,
    matchedPatterns: matched,
  };
}

/**
 * Detect system proxy and terminal environment proxy configuration (read-only).
 * @param {{ execFile?: Function, platform?: string, env?: Record<string, string | undefined> }} [deps]
 */
export async function detectProxyConfig(deps = {}) {
  const execFile = deps.execFile || execFileAsync;
  const platform = deps.platform || process.platform;
  const env = deps.env || process.env;

  const envProxy = readEnvProxies(env);
  let systemProxy = {
    supported: false,
    enabled: false,
    url: null,
    http: null,
    https: null,
    socks: null,
    pacEnabled: false,
    source: 'none',
  };

  try {
    if (platform === 'darwin') {
      const { stdout } = await execFile('scutil', ['--proxy'], { timeout: 3000 });
      const parsed = parseMacScutilProxy(stdout);
      systemProxy = { ...parsed, supported: true, source: 'scutil' };
    } else if (platform === 'win32') {
      const { stdout } = await execFile(
        'reg',
        ['query', 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings'],
        { timeout: 3000 }
      );
      const parsed = parseWindowsRegProxy(stdout);
      systemProxy = { ...parsed, supported: true, source: 'registry' };
    } else if (platform === 'linux') {
      const { stdout: mode } = await execFile(
        'gsettings',
        ['get', 'org.gnome.system.proxy', 'mode'],
        { timeout: 2000 }
      );
      const cleanMode = String(mode || '').trim().replace(/^'+|'+$/g, '');
      if (cleanMode === 'manual' || cleanMode === 'auto') {
        const readKey = async (schema, key) => {
          try {
            const res = await execFile('gsettings', ['get', schema, key], { timeout: 1500 });
            return res.stdout;
          } catch {
            return '';
          }
        };
        const [httpHost, httpPort, httpsHost, httpsPort, socksHost, socksPort] = await Promise.all([
          readKey('org.gnome.system.proxy.http', 'host'),
          readKey('org.gnome.system.proxy.http', 'port'),
          readKey('org.gnome.system.proxy.https', 'host'),
          readKey('org.gnome.system.proxy.https', 'port'),
          readKey('org.gnome.system.proxy.socks', 'host'),
          readKey('org.gnome.system.proxy.socks', 'port'),
        ]);
        const parsed = parseLinuxGsettingsProxy({
          mode: cleanMode,
          httpHost,
          httpPort,
          httpsHost,
          httpsPort,
          socksHost,
          socksPort,
        });
        systemProxy = { ...parsed, supported: true, source: 'gsettings' };
      } else {
        systemProxy = { ...systemProxy, supported: true, source: 'gsettings' };
      }
    }
  } catch {
    // Graceful degradation when OS proxy tool is unavailable (e.g. headless Linux)
  }

  const noProxyRisk = checkNoProxyRisk(envProxy.noProxy);

  return {
    platform,
    system: {
      supported: systemProxy.supported,
      enabled: systemProxy.enabled,
      url: redactProxyUrl(systemProxy.url),
      rawUrl: systemProxy.url,
      pacEnabled: Boolean(systemProxy.pacEnabled),
      source: systemProxy.source,
    },
    env: envProxy,
    noProxyRisk,
  };
}

/**
 * Evaluate proxy split risk by comparing system proxy, terminal env proxy, and egress probe outcomes.
 * @param {{ proxyConfig: ReturnType<typeof detectProxyConfig> extends Promise<infer T> ? T : any, egress: any }} input
 */
export function evaluateProxySplit({ proxyConfig, egress }) {
  const sysOn = Boolean(proxyConfig?.system?.enabled);
  const envOn = Boolean(proxyConfig?.env?.enabled);
  const noProxyBypass = Boolean(proxyConfig?.noProxyRisk?.bypassed);

  const direct = egress?.direct;
  const sysProbe = egress?.systemProxy;
  const envProbe = egress?.envProxy;

  if (noProxyBypass && envOn) {
    return {
      status: 'fail',
      code: 'no_proxy_bypass',
      sysOn,
      envOn,
      matchedPatterns: proxyConfig.noProxyRisk.matchedPatterns,
    };
  }

  // Classic trap: browser/Desktop uses system proxy, but terminal has no proxy env vars
  if (sysOn && !envOn) {
    const directCountry = direct?.countryCode || null;
    const sysCountry = sysProbe?.countryCode || null;
    const sameIp = Boolean(direct?.ip && sysProbe?.ip && direct.ip === sysProbe.ip);
    const directUnsupported = direct?.regionStatus === 'unsupported';
    const countryDiffers = Boolean(directCountry && sysCountry && directCountry !== sysCountry);

    if (directUnsupported || countryDiffers) {
      return {
        status: 'fail',
        code: 'system_on_env_empty_split',
        sysOn,
        envOn,
        directCountry,
        sysCountry,
      };
    }

    if (sameIp) {
      return {
        status: 'warn',
        code: 'system_on_env_empty_tun_masked',
        sysOn,
        envOn,
        directCountry,
        sysCountry,
      };
    }

    // Offline or probe inconclusive: still warn because terminal lacks env proxy
    return {
      status: 'warn',
      code: 'system_on_env_empty_unverified',
      sysOn,
      envOn,
      directCountry,
      sysCountry,
    };
  }

  // Both set, check whether they diverge to different exit regions
  if (sysOn && envOn) {
    const envCountry = envProbe?.countryCode || null;
    const sysCountry = sysProbe?.countryCode || null;
    if (envCountry && sysCountry && envCountry !== sysCountry) {
      return {
        status: 'warn',
        code: 'system_env_region_mismatch',
        sysOn,
        envOn,
        envCountry,
        sysCountry,
      };
    }
    return {
      status: 'pass',
      code: 'aligned_both_enabled',
      sysOn,
      envOn,
    };
  }

  // Terminal env proxy set, system proxy off
  if (!sysOn && envOn) {
    if (direct?.regionStatus === 'unsupported') {
      return {
        status: 'warn',
        code: 'env_on_system_off_direct_unsupported',
        sysOn,
        envOn,
        directCountry: direct.countryCode || null,
      };
    }
    return {
      status: 'pass',
      code: 'env_only_clean',
      sysOn,
      envOn,
    };
  }

  // Neither system nor env proxy set (e.g., TUN/router VPN or direct residential connection)
  return {
    status: 'pass',
    code: 'direct_or_tun',
    sysOn,
    envOn,
  };
}
