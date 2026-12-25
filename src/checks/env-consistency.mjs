import fs from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { redactBaseUrl, redactProxyUrl } from '../net/redact.mjs';
import { checkNoProxyRisk, normalizeProxyHostPort } from './proxy-split.mjs';

const TIMEZONE_TO_COUNTRIES = {
  'Asia/Shanghai': ['CN'],
  'Asia/Chongqing': ['CN'],
  'Asia/Urumqi': ['CN'],
  'Asia/Hong_Kong': ['HK'],
  'Asia/Macau': ['MO'],
  'Asia/Tokyo': ['JP'],
  'Asia/Singapore': ['SG'],
  'Asia/Seoul': ['KR'],
  'Asia/Taipei': ['TW'],
  'Europe/London': ['GB'],
  'Europe/Berlin': ['DE'],
  'Europe/Paris': ['FR'],
  'Europe/Amsterdam': ['NL'],
  'Australia/Sydney': ['AU'],
  'Australia/Melbourne': ['AU'],
  'America/New_York': ['US'],
  'America/Chicago': ['US'],
  'America/Denver': ['US'],
  'America/Los_Angeles': ['US'],
  'America/Phoenix': ['US'],
  'America/Anchorage': ['US'],
  'America/Detroit': ['US'],
  'America/Indiana/Indianapolis': ['US'],
  'Pacific/Honolulu': ['US'],
  'America/Toronto': ['CA'],
  'America/Vancouver': ['CA'],
  'America/Sao_Paulo': ['BR'],
  'America/Mexico_City': ['MX'],
  'America/Buenos_Aires': ['AR'],
  'America/Bogota': ['CO'],
  'America/Lima': ['PE'],
  'America/Santiago': ['CL'],
};

const CLOUD_PROVIDER_KEYS = [
  'CLAUDE_CODE_USE_BEDROCK',
  'CLAUDE_CODE_USE_VERTEX',
  'CLAUDE_CODE_USE_FOUNDRY',
];

function isTruthyCloudFlag(val) {
  if (val === undefined || val === null) return false;
  const s = String(val).trim().toLowerCase();
  return Boolean(s && s !== '0' && s !== 'false');
}

function inferCountryFromTz(tz) {
  if (!tz) return null;
  if (TIMEZONE_TO_COUNTRIES[tz]) return TIMEZONE_TO_COUNTRIES[tz][0];
  return null;
}

/**
 * Classify an ANTHROPIC_BASE_URL into official, local_gateway (loopback), or remote_gateway.
 * @param {string | null | undefined} redactedUrl
 * @returns {'official' | 'local_gateway' | 'remote_gateway' | null}
 */
export function classifyBaseUrl(redactedUrl) {
  if (!redactedUrl) return null;
  try {
    const host = new URL(redactedUrl).hostname.replace(/^\[|\]$/g, '').toLowerCase();
    if (host === 'api.anthropic.com') return 'official';
    if (host === '127.0.0.1' || host === 'localhost' || host === '::1' || host === '0.0.0.0') {
      return 'local_gateway';
    }
    return 'remote_gateway';
  } catch {
    return 'remote_gateway';
  }
}

async function readSingleSettingsFile(targetPath, label, readFile) {
  try {
    const raw = await readFile(targetPath, 'utf8');
    const parsed = JSON.parse(raw);
    const sEnv = parsed && typeof parsed.env === 'object' && parsed.env ? parsed.env : {};

    // Allowlist ONLY non-secret network/endpoint keys and key-presence booleans (NEVER store secret values!)
    const rawSProxy = sEnv.HTTPS_PROXY || sEnv.https_proxy || sEnv.ALL_PROXY || sEnv.all_proxy || sEnv.HTTP_PROXY || sEnv.http_proxy;
    const rawSNoProxy = sEnv.NO_PROXY || sEnv.no_proxy;

    return {
      label,
      found: true,
      parseError: false,
      baseUrl: typeof sEnv.ANTHROPIC_BASE_URL === 'string' && sEnv.ANTHROPIC_BASE_URL.trim()
        ? redactBaseUrl(sEnv.ANTHROPIC_BASE_URL)
        : null,
      proxy: typeof rawSProxy === 'string' && rawSProxy.trim() ? redactProxyUrl(rawSProxy) : null,
      noProxy: typeof rawSNoProxy === 'string' && rawSNoProxy.trim() ? rawSNoProxy.trim() : null,
      tlsDisabled: sEnv.NODE_TLS_REJECT_UNAUTHORIZED == null ? null : String(sEnv.NODE_TLS_REJECT_UNAUTHORIZED ?? '').trim() === '0',
      hasApiKey: Boolean(typeof sEnv.ANTHROPIC_API_KEY === 'string' && sEnv.ANTHROPIC_API_KEY.trim()),
      hasAuthToken: Boolean(typeof sEnv.ANTHROPIC_AUTH_TOKEN === 'string' && sEnv.ANTHROPIC_AUTH_TOKEN.trim()),
      cloudKeys: CLOUD_PROVIDER_KEYS.filter(k => Object.hasOwn(sEnv, k))
        .map(k => [k, isTruthyCloudFlag(sEnv[k])]),
    };
  } catch (err) {
    return {
      label,
      found: false,
      parseError: Boolean(err && err.code !== 'ENOENT'),
      baseUrl: null,
      proxy: null,
      noProxy: null,
      tlsDisabled: null,
      hasApiKey: false,
      hasAuthToken: false,
      cloudKeys: [],
    };
  }
}

/**
 * Safely inspect non-secret Claude Code configuration (`ANTHROPIC_BASE_URL`, proxy keys, and auth key-name conflicts only)
 * across user (`~/.claude/settings*.json`) and project (`<cwd>/.claude/settings*.json`) scopes.
 * Parses the complete settings documents. Only nonempty flags are retained for auth fields.
 */
async function readSafeClaudeCodeSettings({ env, homeDir, cwd, readFile }) {
  const envBaseUrl = redactBaseUrl(env.ANTHROPIC_BASE_URL);
  const targets = [
    { filePath: path.join(homeDir, '.claude', 'settings.json'), label: '~/.claude/settings.json', isLocal: false },
    { filePath: path.join(homeDir, '.claude', 'settings.local.json'), label: '~/.claude/settings.local.json', isLocal: true },
  ];

  if (cwd && path.resolve(cwd) !== path.resolve(homeDir)) {
    targets.push(
      { filePath: path.join(cwd, '.claude', 'settings.json'), label: '.claude/settings.json', isLocal: false },
      { filePath: path.join(cwd, '.claude', 'settings.local.json'), label: '.claude/settings.local.json', isLocal: true }
    );
  }

  const layers = await Promise.all(
    targets.map((t) => readSingleSettingsFile(t.filePath, t.label, readFile))
  );

  // Merge in Claude Code precedence order: user settings -> user local -> project settings -> project local
  let settingsBaseUrl = null;
  let settingsBaseUrlSource = null;
  let settingsProxy = null;
  let settingsProxySource = null;
  let settingsNoProxy = null;
  let settingsNoProxySource = null;
  let settingsFound = false;
  let localSettingsFound = false;
  const parseErrorFiles = [];
  let anySettingsApiKey = false;
  let anySettingsAuthToken = false;
  let tlsVerificationDisabled = String(env.NODE_TLS_REJECT_UNAUTHORIZED ?? '').trim() === '0';
  const cloudSet = new Set(CLOUD_PROVIDER_KEYS.filter((k) => isTruthyCloudFlag(env[k])));

  layers.forEach((layer, idx) => {
    if (layer.found) {
      settingsFound = true;
      if (targets[idx].isLocal) localSettingsFound = true;
    }
    if (layer.parseError) parseErrorFiles.push(layer.label);
    if (layer.baseUrl) {
      settingsBaseUrl = layer.baseUrl;
      settingsBaseUrlSource = layer.label;
    }
    if (layer.proxy) {
      settingsProxy = layer.proxy;
      settingsProxySource = layer.label;
    }
    if (layer.noProxy) {
      settingsNoProxy = layer.noProxy;
      settingsNoProxySource = layer.label;
    }
    if (layer.hasApiKey) anySettingsApiKey = true;
    if (layer.hasAuthToken) anySettingsAuthToken = true;
    if (layer.tlsDisabled != null) tlsVerificationDisabled = layer.tlsDisabled;
    for (const [key, enabled] of layer.cloudKeys) {
      if (enabled) cloudSet.add(key);
      else cloudSet.delete(key);
    }
  });

  // Keep only nonempty flags for authentication fields
  const hasEnvApiKey = Boolean(typeof env.ANTHROPIC_API_KEY === 'string' && env.ANTHROPIC_API_KEY.trim());
  const hasEnvAuthToken = Boolean(typeof env.ANTHROPIC_AUTH_TOKEN === 'string' && env.ANTHROPIC_AUTH_TOKEN.trim());
  const authEnvConflict = Boolean(
    (hasEnvApiKey || anySettingsApiKey) &&
    (hasEnvAuthToken || anySettingsAuthToken)
  );

  return {
    envBaseUrl,
    settingsFound,
    localSettingsFound,
    settingsBaseUrl,
    settingsBaseUrlSource,
    settingsProxy,
    settingsProxySource,
    settingsNoProxy,
    settingsNoProxySource,
    parseError: parseErrorFiles.length > 0,
    parseErrorFiles,
    authEnvConflict,
    cloudProviderOverride: [...cloudSet],
    tlsVerificationDisabled,
  };
}

/**
 * Read-only TCP handshake liveness probe for local loopback gateways (sends 0 bytes).
 * @param {string|null} baseUrl
 * @param {number} [timeoutMs]
 * @returns {Promise<boolean|null>}
 */
export async function probeLocalTcpPort(baseUrl, timeoutMs = 400) {
  if (!baseUrl) return null;
  let parsed;
  try {
    parsed = new URL(baseUrl);
  } catch {
    return null;
  }
  const rawHost = parsed.hostname.replace(/^\[|\]$/g, '');
  if (!['127.0.0.1', '0.0.0.0', '::1', 'localhost'].includes(rawHost)) return null;
  const host = ['0.0.0.0', 'localhost'].includes(rawHost) ? '127.0.0.1' : rawHost;
  const port = Number(parsed.port) || (parsed.protocol === 'https:' ? 443 : 80);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return null;

  return new Promise((resolve) => {
    let settled = false;
    const socket = net.createConnection({ host, port });
    const finish = (ok) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      socket.destroy();
      resolve(ok);
    };
    const timer = setTimeout(() => finish(false), timeoutMs);
    socket.once('connect', () => finish(true));
    socket.once('error', () => finish(false));
  });
}

/**
 * Run restrained, non-superstitious environment consistency and TLS/env conflict checks.
 * Explicitly avoids false panic: timezone/locale differences are `info` (0 score penalty).
 */
export async function runEnvConsistencyCheck(
  { activeEgress, shellProxyPrimary, offline = false },
  deps = {}
) {
  const env = deps.env || process.env;
  const homeDir = deps.homeDir || os.homedir();
  const cwd = deps.cwd !== undefined ? deps.cwd : (deps.homeDir ? null : process.cwd());
  const readFile = deps.readFile || fs.readFile;
  const probeTcp = deps.probeLocalTcpPort || probeLocalTcpPort;
  const resolved = deps.intlResolved || Intl.DateTimeFormat().resolvedOptions();

  const localTimezone = resolved.timeZone || 'unknown';
  const localLocale = resolved.locale || env.LANG || 'unknown';
  const tzCountry = inferCountryFromTz(localTimezone);
  const claudeCode = await readSafeClaudeCodeSettings({ env, homeDir, cwd, readFile });

  const activeBaseUrl = claudeCode.settingsBaseUrl || claudeCode.envBaseUrl || null;
  const baseUrlSource = claudeCode.settingsBaseUrl
    ? claudeCode.settingsBaseUrlSource
    : claudeCode.envBaseUrl
      ? 'env'
      : null;
  const baseUrlKind = classifyBaseUrl(activeBaseUrl);

  const claudeNoProxyRisk = checkNoProxyRisk(claudeCode.settingsNoProxy);
  const proxyConflict = Boolean(
    claudeCode.settingsProxy &&
      shellProxyPrimary &&
      normalizeProxyHostPort(claudeCode.settingsProxy) !== normalizeProxyHostPort(shellProxyPrimary)
  );

  const tlsVerificationDisabled = Boolean(claudeCode.tlsVerificationDisabled);
  let localGatewayReachable = null;
  if (baseUrlKind === 'local_gateway' && !offline) {
    localGatewayReachable = await probeTcp(activeBaseUrl);
  }

  let status = 'pass';
  if (
    claudeNoProxyRisk.bypassed ||
    proxyConflict ||
    tlsVerificationDisabled ||
    claudeCode.authEnvConflict ||
    claudeCode.parseError ||
    localGatewayReachable === false
  ) {
    status = 'warn';
  } else if (
    (baseUrlKind && baseUrlKind !== 'official') ||
    claudeCode.cloudProviderOverride.length > 0
  ) {
    status = 'info';
  }

  return correlateTimezone({
    localTimezone,
    localLocale,
    tzCountry,
    tlsVerificationDisabled,
    claudeCode: {
      ...claudeCode,
      activeBaseUrl,
      baseUrlSource,
      baseUrlKind,
      localGatewayReachable,
      noProxyBypassed: claudeNoProxyRisk.bypassed,
      proxyConflict,
    },
    status,
  }, activeEgress);
}

export function correlateTimezone(result, activeEgress, apiTrace = null) {
  const egressCountry = activeEgress?.countryCode || null;
  const timezoneMismatch = Boolean(result.tzCountry && egressCountry && result.tzCountry !== egressCountry);
  const clockSkewSec =
    typeof activeEgress?.clockSkewSec === 'number'
      ? activeEgress.clockSkewSec
      : typeof apiTrace?.clockSkewSec === 'number'
        ? apiTrace.clockSkewSec
        : null;
  const clockSkewWarning = clockSkewSec !== null && Math.abs(clockSkewSec) > 120;
  let status = result.status;
  if (clockSkewWarning) {
    status = 'warn';
  } else if (timezoneMismatch && status === 'pass') {
    status = 'info';
  }
  return {
    ...result,
    egressCountry,
    timezoneMismatch,
    clockSkewSec,
    clockSkewWarning,
    status,
  };
}
