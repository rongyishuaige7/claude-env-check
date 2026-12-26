import { execFile as execFileCb } from 'node:child_process';
import { promisify } from 'node:util';
import { redactProxyUrl } from '../net/redact.mjs';

const execFileAsync = promisify(execFileCb);

const ANTHROPIC_DOMAINS = [
  'claude.ai',
  'api.anthropic.com',
  'anthropic.com',
  'claude.com',
  'claudeusercontent.com',
  'assets-proxy.anthropic.com',
  'console.anthropic.com',
  'platform.claude.com',
];

/**
 * Parse `scutil --proxy` output on macOS, including ExceptionsList.
 * @param {string} stdout
 */
export function parseMacScutilProxy(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { enabled: false, url: null, http: null, https: null, socks: null, exceptions: [] };
  }

  const map = {};
  const exceptions = [];
  let inExceptions = false;

  for (const line of stdout.split(/\r?\n/)) {
    if (/^\s*ExceptionsList\s*:\s*<array>/i.test(line)) {
      inExceptions = true;
      continue;
    }
    if (inExceptions) {
      if (/^\s*\}\s*$/.test(line)) {
        inExceptions = false;
        continue;
      }
      const itemMatch = line.match(/^\s*\d+\s*:\s*(.+?)\s*$/);
      if (itemMatch && itemMatch[1]) {
        exceptions.push(itemMatch[1].trim());
      }
      continue;
    }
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
  const excludeSimpleHostnames = map.ExcludeSimpleHostnames === '1';

  return {
    enabled: Boolean(primary || pacEnabled),
    url: primary,
    http,
    https,
    socks,
    pacEnabled,
    excludeSimpleHostnames,
    exceptions,
  };
}

/**
 * Parse Windows `reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings"` output.
 * @param {string} stdout
 */
export function parseWindowsRegProxy(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { enabled: false, url: null, http: null, https: null, socks: null, exceptions: [] };
  }

  let proxyEnable = false;
  let proxyServer = '';
  let autoConfigUrl = '';
  let proxyOverride = '';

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
    const overrideMatch = line.match(/^\s*ProxyOverride\s+REG_SZ\s+(.+?)\s*$/i);
    if (overrideMatch) {
      proxyOverride = overrideMatch[1].trim();
    }
  }

  const exceptions = proxyOverride
    ? proxyOverride.split(/[;,]/).map((s) => s.trim()).filter(Boolean)
    : [];

  if (!proxyEnable && !autoConfigUrl) {
    return { enabled: false, url: null, http: null, https: null, socks: null, exceptions };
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
    exceptions,
  };
}

/**
 * Parse GNOME gsettings proxy values on Linux.
 * @param {{ mode?: string, httpHost?: string, httpPort?: string, httpsHost?: string, httpsPort?: string, socksHost?: string, socksPort?: string, ignoreHosts?: string }} values
 */
export function parseLinuxGsettingsProxy(values = {}) {
  const clean = (v) => String(v || '').trim().replace(/^'+|'+$/g, '');
  const mode = clean(values.mode);

  const rawIgnore = String(values.ignoreHosts || '');
  const exceptions = [];
  for (const m of rawIgnore.matchAll(/'([^']+)'|"([^"]+)"/g)) {
    const val = (m[1] || m[2] || '').trim();
    if (val) exceptions.push(val);
  }

  if (mode !== 'manual' && mode !== 'auto') {
    return { enabled: false, url: null, http: null, https: null, socks: null, exceptions };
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
    exceptions,
  };
}

export function normalizeProxyHostPort(rawUrl) {
  if (!rawUrl || typeof rawUrl !== 'string') return null;
  try {
    const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(rawUrl.trim())
      ? rawUrl.trim()
      : `http://${rawUrl.trim()}`;
    const u = new URL(withScheme);
    const bareHost = u.hostname.replace(/^\[|\]$/g, '').toLowerCase();
    return `${bareHost}:${u.port || ''}`;
  } catch {
    return rawUrl.trim().toLowerCase();
  }
}

function isAdjacentLoopbackDualPort(rawA, rawB) {
  try {
    const parse = (r) => {
      const s = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(r.trim()) ? r.trim() : `http://${r.trim()}`;
      return new URL(s);
    };
    const a = parse(rawA);
    const b = parse(rawB);
    const hostA = a.hostname.replace(/^\[|\]$/g, '').toLowerCase();
    const hostB = b.hostname.replace(/^\[|\]$/g, '').toLowerCase();
    const isLoop = (h) => h === '127.0.0.1' || h === 'localhost' || h === '::1';
    if (!isLoop(hostA) || !isLoop(hostB)) return false;
    const isHttp = (p) => p === 'http:' || p === 'https:';
    const isSocks = (p) => p === 'socks:' || p === 'socks5:' || p === 'socks5h:';
    const differentProtoFamily = (isHttp(a.protocol) && isSocks(b.protocol)) || (isSocks(a.protocol) && isHttp(b.protocol));
    if (!differentProtoFamily) return false;
    const portA = Number(a.port);
    const portB = Number(b.port);
    // Standard dual-port proxy clients (ClashX 7890/7891, v2rayN 10809/10808, Surge 6152/6153, SSX-NG 1087/1086)
    return Number.isInteger(portA) && Number.isInteger(portB) && Math.abs(portA - portB) === 1;
  } catch {
    return false;
  }
}

/**
 * Read proxy environment variables (uppercase and lowercase) and detect variable conflicts.
 * Keeps raw primary URL strictly internal for active probing while exposing redacted values for reports.
 * @param {Record<string, string | undefined>} env
 */
export function readEnvProxies(env = process.env) {
  const valOf = (key) => {
    const v = env[key];
    return typeof v === 'string' && v.trim() ? v.trim() : null;
  };
  const pick = (upper, lower) => valOf(upper) || valOf(lower) || null;

  const httpsUpper = valOf('HTTPS_PROXY');
  const httpsLower = valOf('https_proxy');
  const httpUpper = valOf('HTTP_PROXY');
  const httpLower = valOf('http_proxy');
  const allUpper = valOf('ALL_PROXY');
  const allLower = valOf('all_proxy');

  const httpsProxyRaw = httpsUpper || httpsLower;
  const httpProxyRaw = httpUpper || httpLower;
  const allProxyRaw = allUpper || allLower;
  const noProxyRaw = pick('NO_PROXY', 'no_proxy');

  const conflicts = [];
  if (httpsUpper && httpsLower && normalizeProxyHostPort(httpsUpper) !== normalizeProxyHostPort(httpsLower)) {
    conflicts.push('HTTPS_PROXY vs https_proxy');
  }
  if (httpUpper && httpLower && normalizeProxyHostPort(httpUpper) !== normalizeProxyHostPort(httpLower)) {
    conflicts.push('HTTP_PROXY vs http_proxy');
  }
  if (allUpper && allLower && normalizeProxyHostPort(allUpper) !== normalizeProxyHostPort(allLower)) {
    conflicts.push('ALL_PROXY vs all_proxy');
  }
  if (
    httpsProxyRaw &&
    allProxyRaw &&
    normalizeProxyHostPort(httpsProxyRaw) !== normalizeProxyHostPort(allProxyRaw) &&
    !isAdjacentLoopbackDualPort(httpsProxyRaw, allProxyRaw)
  ) {
    conflicts.push('HTTPS_PROXY vs ALL_PROXY');
  }

  const rawPrimary = httpsProxyRaw || allProxyRaw || httpProxyRaw || null;

  return {
    enabled: Boolean(rawPrimary),
    rawPrimary,
    primary: redactProxyUrl(rawPrimary),
    httpsProxy: redactProxyUrl(httpsProxyRaw),
    httpProxy: redactProxyUrl(httpProxyRaw),
    allProxy: redactProxyUrl(allProxyRaw),
    noProxy: noProxyRaw,
    conflicts,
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
    const clean = token.replace(/^(\*\.)?\.?/, '').replace(/:443$/, '');
    if (ANTHROPIC_DOMAINS.includes(clean)) matched.push(clean);
  }

  return {
    bypassed: matched.length > 0,
    matchedPatterns: matched,
  };
}

/**
 * Check whether loopback addresses (`localhost`, `127.0.0.1`) are included in proxy bypass rules.
 * Missing loopback bypass can break Claude Code OAuth browser callbacks and local loopback gateways.
 * @param {string[] | string | null | undefined} entriesOrCsv
 */
export function checkLoopbackBypass(entriesOrCsv, opts = {}) {
  const rawList = Array.isArray(entriesOrCsv)
    ? entriesOrCsv
    : typeof entriesOrCsv === 'string'
      ? entriesOrCsv.split(/[;,]/)
      : [];

  const tokens = rawList.map((s) => String(s || '').trim().toLowerCase()).filter(Boolean);
  const hasWildcard = tokens.includes('*');
  const hasLocalhost =
    hasWildcard ||
    Boolean(opts.excludeSimpleHostnames) ||
    tokens.some((t) => t === 'localhost' || t === '.localhost' || t === '*.localhost' || t === '<local>');
  const has127 =
    hasWildcard ||
    tokens.some(
      (t) =>
        t === '127.0.0.1' ||
        t === '127.0.0.0/8' ||
        t === '127.0.0.1/32' ||
        t === '127/8' ||
        t === '127.*' || t === '127.0.0.*'
    );

  const missingItems = [];
  if (!hasLocalhost) missingItems.push('localhost');
  if (!has127) missingItems.push('127.0.0.1');

  return {
    missingLoopback: missingItems.length > 0,
    missingItems,
  };
}

/**
 * Parse macOS `netstat -rn -f inet` output to detect active full-default or paired split-default TUN/VPN routes.
 * Note: Column 4 (`cols[3]`) is always Netif; an optional column 5 (`Expire`) may follow.
 * Partial Fake-IP-only routes (e.g. `198.18.0.0/15` while `default` uses `en0`) are NOT full TUN takeover.
 * @param {string} stdout
 */
export function parseMacNetstatTun(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { active: false, iface: null, mode: 'none' };
  }
  const tunRe = /^(u?tun\d+|wg\d+|ipsec\d+|ppp\d+)$/i;
  let primaryDefaultIface = null;
  let half0Iface = null;
  let half128Iface = null;
  for (const line of stdout.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('Destination') || trimmed.startsWith('Routing')) continue;
    const cols = trimmed.split(/\s+/);
    if (cols.length < 4) continue;
    const dest = cols[0];
    const flags = cols[2] || '';
    const iface = cols[3];
    if ((dest === 'default' || dest === '0.0.0.0/0') && !flags.includes('I')) {
      if (primaryDefaultIface === null) primaryDefaultIface = iface;
    } else if ((dest === '0/1' || dest === '0.0.0.0/1') && tunRe.test(iface)) {
      half0Iface = iface;
    } else if ((dest === '128.0/1' || dest === '128.0.0.0/1') && tunRe.test(iface)) {
      half128Iface = iface;
    }
  }
  if (half0Iface && half128Iface) {
    return { active: true, iface: half0Iface, mode: 'route_table' };
  }
  if (primaryDefaultIface && tunRe.test(primaryDefaultIface)) {
    return { active: true, iface: primaryDefaultIface, mode: 'route_table' };
  }
  return { active: false, iface: null, mode: 'none' };
}

/**
 * Parse Linux `ip -4 route` output to detect full-default or paired split-default TUN routes.
 * Partial Fake-IP-only routes (`198.18.0.0/15`) are NOT treated as full TUN takeover.
 * @param {string} stdout
 */
export function parseLinuxIpRouteTun(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { active: false, iface: null, mode: 'none' };
  }
  const tunRe = /^(u?tun\d*|tap\d*|wg\d*|singbox\S*|mihomo\S*|Meta|clash\S*|tailscale\d*)$/i;
  let bestDefault = null;
  let half0Iface = null;
  let half128Iface = null;
  for (const line of stdout.split(/\r?\n/)) {
    const trimmed = line.trim();
    const m = trimmed.match(/^(default|0\.0\.0\.0\/0|0\.0\.0\.0\/1|128\.0\.0\.0\/1)\b.*\bdev\s+([^\s]+)/);
    if (!m) continue;
    const dest = m[1];
    const iface = m[2];
    if (dest === 'default' || dest === '0.0.0.0/0') {
      const metricMatch = trimmed.match(/\bmetric\s+(\d+)/);
      const metric = metricMatch ? Number(metricMatch[1]) : 0;
      if (!bestDefault || metric < bestDefault.metric) {
        bestDefault = { iface, metric };
      }
    } else if (dest === '0.0.0.0/1' && tunRe.test(iface)) {
      half0Iface = iface;
    } else if (dest === '128.0.0.0/1' && tunRe.test(iface)) {
      half128Iface = iface;
    }
  }
  if (half0Iface && half128Iface) {
    return { active: true, iface: half0Iface, mode: 'route_table' };
  }
  if (bestDefault && tunRe.test(bestDefault.iface)) {
    return { active: true, iface: bestDefault.iface, mode: 'route_table' };
  }
  return { active: false, iface: null, mode: 'none' };
}

/**
 * Parse Windows routing output (`Get-NetRoute` JSON or `route print -4` text) to detect full-default
 * or paired split-default TUN routes. Partial Fake-IP-only routes are NOT treated as full TUN takeover.
 * @param {string} stdout
 */
export function parseWindowsRouteTun(stdout) {
  if (!stdout || typeof stdout !== 'string') {
    return { active: false, iface: null, mode: 'none' };
  }
  const tunRe = /(wintun|clash|mihomo|meta|sing-box|singbox|surge|shadowrocket|utun|tun|wireguard|tailscale|v2ray|nekobox)/i;
  const trimmed = stdout.trim();
  if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
    try {
      const parsed = JSON.parse(trimmed);
      const list = Array.isArray(parsed) ? parsed : [parsed];
      let bestDefault = null;
      let half0Iface = null;
      let half128Iface = null;
      for (const item of list) {
        const prefix = String(item?.DestinationPrefix || '');
        const alias = String(item?.InterfaceAlias || '');
        const routeMetric = Number.isFinite(Number(item?.RouteMetric)) ? Number(item.RouteMetric) : 0;
        const ifaceMetric = Number.isFinite(Number(item?.InterfaceMetric)) ? Number(item.InterfaceMetric) : 0;
        const totalMetric = routeMetric + ifaceMetric;
        if (prefix === '0.0.0.0/0') {
          if (!bestDefault || totalMetric < bestDefault.metric) {
            bestDefault = { alias, metric: totalMetric };
          }
        } else if (prefix === '0.0.0.0/1' && tunRe.test(alias)) {
          half0Iface = alias;
        } else if (prefix === '128.0.0.0/1' && tunRe.test(alias)) {
          half128Iface = alias;
        }
      }
      if (half0Iface && half128Iface) {
        return { active: true, iface: half0Iface, mode: 'route_table' };
      }
      if (bestDefault && tunRe.test(bestDefault.alias)) {
        return { active: true, iface: bestDefault.alias, mode: 'route_table' };
      }
      return { active: false, iface: null, mode: 'none' };
    } catch {
      // fall through to line scan
    }
  }
  let hasHalf0 = false;
  let hasHalf128 = false;
  for (const line of stdout.split(/\r?\n/)) {
    if (!tunRe.test(line)) continue;
    if (/^\s*0\.0\.0\.0\s+0\.0\.0\.0\b/.test(line)) {
      return { active: true, iface: 'TUN', mode: 'route_table' };
    }
    if (/^\s*0\.0\.0\.0\s+128\.0\.0\.0\b/.test(line)) hasHalf0 = true;
    if (/^\s*128\.0\.0\.0\s+128\.0\.0\.0\b/.test(line)) hasHalf128 = true;
  }
  if (hasHalf0 && hasHalf128) {
    return { active: true, iface: 'TUN', mode: 'route_table' };
  }
  return { active: false, iface: null, mode: 'none' };
}

/**
 * Inspect local routing table (read-only) for active TUN interfaces.
 * @param {{ execFile?: Function, platform?: string }} [deps]
 */
export async function detectTunInterface(deps = {}) {
  const execFile = deps.execFile || execFileAsync;
  const platform = deps.platform || process.platform;

  try {
    if (platform === 'darwin') {
      const { stdout } = await execFile('netstat', ['-rn', '-f', 'inet'], { timeout: 2500 });
      return parseMacNetstatTun(stdout);
    }
    if (platform === 'linux') {
      const { stdout } = await execFile('ip', ['-4', 'route', 'show'], { timeout: 2500 });
      return parseLinuxIpRouteTun(stdout);
    }
    if (platform === 'win32') {
      const { stdout } = await execFile(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          "Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -in '0.0.0.0/0','0.0.0.0/1','128.0.0.0/1' } | Select-Object DestinationPrefix,InterfaceAlias,RouteMetric,InterfaceMetric | ConvertTo-Json -Compress",
        ],
        { timeout: 3000 }
      );
      return parseWindowsRouteTun(stdout);
    }
  } catch {
    // Non-fatal fallback
  }
  return { active: false, iface: null, mode: 'none' };
}

/**
 * Detect system proxy, terminal environment proxy, TUN route status, and loopback bypass config (read-only).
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
    exceptions: [],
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
        const [httpHost, httpPort, httpsHost, httpsPort, socksHost, socksPort, ignoreHosts] = await Promise.all([
          readKey('org.gnome.system.proxy.http', 'host'),
          readKey('org.gnome.system.proxy.http', 'port'),
          readKey('org.gnome.system.proxy.https', 'host'),
          readKey('org.gnome.system.proxy.https', 'port'),
          readKey('org.gnome.system.proxy.socks', 'host'),
          readKey('org.gnome.system.proxy.socks', 'port'),
          readKey('org.gnome.system.proxy', 'ignore-hosts'),
        ]);
        const parsed = parseLinuxGsettingsProxy({
          mode: cleanMode,
          httpHost,
          httpPort,
          httpsHost,
          httpsPort,
          socksHost,
          socksPort,
          ignoreHosts,
        });
        systemProxy = { ...parsed, supported: true, source: 'gsettings' };
      } else {
        systemProxy = { ...systemProxy, supported: true, source: 'gsettings' };
      }
    }
  } catch {
    // Graceful degradation when OS proxy tool is unavailable (e.g. headless Linux)
  }

  const tun = await detectTunInterface({ execFile, platform });
  const noProxyRisk = checkNoProxyRisk(envProxy.noProxy);

  const loopbackSources = [];
  const missingItemsSet = new Set();
  if (systemProxy.enabled && !systemProxy.pacEnabled) {
    const sysLoop = checkLoopbackBypass(systemProxy.exceptions, {
      excludeSimpleHostnames: Boolean(systemProxy.excludeSimpleHostnames),
    });
    if (sysLoop.missingLoopback) {
      loopbackSources.push('system');
      for (const item of sysLoop.missingItems) missingItemsSet.add(item);
    }
  }
  if (envProxy.enabled) {
    const envLoop = checkLoopbackBypass(envProxy.noProxy);
    if (envLoop.missingLoopback) {
      loopbackSources.push('env');
      for (const item of envLoop.missingItems) missingItemsSet.add(item);
    }
  }

  return {
    platform,
    system: {
      supported: systemProxy.supported,
      enabled: systemProxy.enabled,
      url: redactProxyUrl(systemProxy.url),
      rawUrl: systemProxy.url,
      pacEnabled: Boolean(systemProxy.pacEnabled),
      exceptions: systemProxy.exceptions || [],
      source: systemProxy.source,
    },
    env: envProxy,
    tun,
    noProxyRisk,
    loopbackRisk: {
      missing: loopbackSources.length > 0,
      sources: loopbackSources,
      missingItems: [...missingItemsSet],
    },
  };
}

/**
 * Evaluate proxy split risk by comparing system proxy, terminal env proxy, TUN state, and egress probe outcomes.
 * @param {{ proxyConfig: any, egress: any }} input
 */
export function evaluateProxySplit({ proxyConfig, egress }) {
  const sysOn = Boolean(proxyConfig?.system?.enabled);
  const envOn = Boolean(proxyConfig?.env?.enabled);
  const noProxyBypass = Boolean(proxyConfig?.noProxyRisk?.bypassed);
  const tunActive = Boolean(proxyConfig?.tun?.active);
  const loopbackMissing = Boolean(proxyConfig?.loopbackRisk?.missing);
  const loopbackSources = proxyConfig?.loopbackRisk?.sources || [];
  const loopbackMissingItems = proxyConfig?.loopbackRisk?.missingItems || [];
  const envConflicts = proxyConfig?.env?.conflicts || [];
  const pacIgnoredByCli = Boolean(proxyConfig?.system?.pacEnabled && !envOn && !tunActive);
  const missingTunWarning = Boolean((sysOn || envOn) && !tunActive);

  const direct = egress?.direct;
  const sysProbe = egress?.systemProxy;
  const envProbe = egress?.envProxy;

  const extra = {
    tunActive,
    tunIface: proxyConfig?.tun?.iface || null,
    missingTunWarning,
    pacIgnoredByCli,
    loopbackMissing,
    loopbackSources,
    loopbackMissingItems,
    envConflicts,
  };

  if (noProxyBypass && envOn) {
    return {
      status: 'fail',
      code: 'no_proxy_bypass',
      sysOn,
      envOn,
      matchedPatterns: proxyConfig.noProxyRisk.matchedPatterns,
      ...extra,
    };
  }

  if (egress?.systemProxyFailed || egress?.envProxyFailed) {
    const code = egress.systemProxyFailed
      ? (egress.envProxyFailed ? 'both_proxies_unreachable' : 'system_proxy_unreachable')
      : 'env_proxy_unreachable';
    return { status: 'fail', code, sysOn, envOn, ...extra };
  }
  if (pacIgnoredByCli) {
    return { status: 'warn', code: 'pac_ignored_by_cli', sysOn, envOn, ...extra };
  }
  if (proxyConfig?.system?.pacEnabled || egress?.offline || egress?.activeSource === 'unverified') {
    return { status: 'info', code: 'unverified', sysOn, envOn, ...extra };
  }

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
        sysUrl: proxyConfig?.system?.url || null,
        ...extra,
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
        ...extra,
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
      ...extra,
    };
  }

  // Both set: catch broken/dead terminal proxy even when system proxy succeeds, or region divergence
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
        ...extra,
      };
    }
    if (envProbe?.evidence !== 'verified' || sysProbe?.evidence !== 'verified') {
      return {
        status: 'info',
        code: 'unverified',
        sysOn,
        envOn,
        ...extra,
      };
    }
    return {
      status: 'pass',
      code: 'aligned_both_enabled',
      sysOn,
      envOn,
      ...extra,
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
        ...extra,
      };
    }
    return {
      status: 'pass',
      code: 'env_only_clean',
      sysOn,
      envOn,
      ...extra,
    };
  }

  // Neither system nor env proxy set (e.g., TUN/router VPN or direct residential connection)
  return {
    status: 'pass',
    code: 'direct_or_tun',
    sysOn,
    envOn,
    ...extra,
  };
}
