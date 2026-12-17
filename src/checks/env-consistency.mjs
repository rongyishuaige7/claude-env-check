import fs from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { redactBaseUrl, redactProxyUrl } from '../net/redact.mjs';
import { checkNoProxyRisk } from './proxy-split.mjs';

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
  'America/Toronto': ['CA'],
  'America/Vancouver': ['CA'],
};

const CLOUD_PROVIDER_KEYS = [
  'CLAUDE_CODE_USE_BEDROCK',
  'CLAUDE_CODE_USE_VERTEX',
  'CLAUDE_CODE_USE_FOUNDRY',
];

function inferCountryFromTz(tz) {
  if (!tz) return null;
  if (TIMEZONE_TO_COUNTRIES[tz]) return TIMEZONE_TO_COUNTRIES[tz][0];
  if (tz.startsWith('America/')) return 'US';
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
    const host = new URL(redactedUrl).hostname.toLowerCase();
    if (host === 'api.anthropic.com') return 'official';
    if (host === '127.0.0.1' || host === 'localhost' || host === '::1' || host === '0.0.0.0') {
      return 'local_gateway';
    }
    return 'remote_gateway';
  } catch {
    return 'remote_gateway';
  }
}

async function readSingleSettingsFile(targetPath, readFile) {
  try {
    const raw = await readFile(targetPath, 'utf8');
    const parsed = JSON.parse(raw);
    const sEnv = parsed && typeof parsed.env === 'object' && parsed.env ? parsed.env : {};

    // Allowlist ONLY non-secret network/endpoint keys and key-presence booleans (NEVER store secret values!)
    const rawSProxy = sEnv.HTTPS_PROXY || sEnv.https_proxy || sEnv.HTTP_PROXY || sEnv.http_proxy || sEnv.ALL_PROXY || sEnv.all_proxy;
    const rawSNoProxy = sEnv.NO_PROXY || sEnv.no_proxy;

    return {
      found: true,
      parseError: false,
      baseUrl: typeof sEnv.ANTHROPIC_BASE_URL === 'string' && sEnv.ANTHROPIC_BASE_URL.trim()
        ? redactBaseUrl(sEnv.ANTHROPIC_BASE_URL)
        : null,
      proxy: typeof rawSProxy === 'string' && rawSProxy.trim() ? redactProxyUrl(rawSProxy) : null,
      noProxy: typeof rawSNoProxy === 'string' && rawSNoProxy.trim() ? rawSNoProxy.trim() : null,
      tlsDisabled: String(sEnv.NODE_TLS_REJECT_UNAUTHORIZED ?? '').trim() === '0',
      hasApiKey: Boolean(typeof sEnv.ANTHROPIC_API_KEY === 'string' && sEnv.ANTHROPIC_API_KEY.trim()),
      hasAuthToken: Boolean(typeof sEnv.ANTHROPIC_AUTH_TOKEN === 'string' && sEnv.ANTHROPIC_AUTH_TOKEN.trim()),
      cloudKeys: CLOUD_PROVIDER_KEYS.filter((k) => Boolean(sEnv[k] && String(sEnv[k]).trim() && String(sEnv[k]) !== '0')),
    };
  } catch (err) {
    return {
      found: false,
      parseError: Boolean(err && err.code !== 'ENOENT'),
      baseUrl: null,
      proxy: null,
      noProxy: null,
      tlsDisabled: false,
      hasApiKey: false,
      hasAuthToken: false,
      cloudKeys: [],
    };
  }
}

/**
 * Safely inspect non-secret Claude Code configuration (`ANTHROPIC_BASE_URL`, proxy keys, and auth key-name conflicts only).
 * STRICT PRIVACY BOUNDARY: Never reads `~/.claude.json`, `.credentials.json`, API keys, OAuth tokens, or cookies.
 */
async function readSafeClaudeCodeSettings({ env, homeDir, readFile }) {
  const envBaseUrl = redactBaseUrl(env.ANTHROPIC_BASE_URL);
  const settingsPath = path.join(homeDir, '.claude', 'settings.json');
  const localSettingsPath = path.join(homeDir, '.claude', 'settings.local.json');

  const [mainCfg, localCfg] = await Promise.all([
    readSingleSettingsFile(settingsPath, readFile),
    readSingleSettingsFile(localSettingsPath, readFile),
  ]);

  const settingsBaseUrl = localCfg.baseUrl || mainCfg.baseUrl || null;
  const settingsBaseUrlSource = localCfg.baseUrl
    ? '~/.claude/settings.local.json'
    : mainCfg.baseUrl
      ? '~/.claude/settings.json'
      : null;

  const settingsProxy = localCfg.proxy || mainCfg.proxy || null;
  const settingsNoProxy = localCfg.noProxy || mainCfg.noProxy || null;

  // Check key-name presence only (NEVER read/store secret values)
  const hasEnvApiKey = Boolean(typeof env.ANTHROPIC_API_KEY === 'string' && env.ANTHROPIC_API_KEY.trim());
  const hasEnvAuthToken = Boolean(typeof env.ANTHROPIC_AUTH_TOKEN === 'string' && env.ANTHROPIC_AUTH_TOKEN.trim());
  const authEnvConflict = Boolean(
    (hasEnvApiKey || mainCfg.hasApiKey || localCfg.hasApiKey) &&
    (hasEnvAuthToken || mainCfg.hasAuthToken || localCfg.hasAuthToken)
  );

  const cloudSet = new Set([
    ...mainCfg.cloudKeys,
    ...localCfg.cloudKeys,
    ...CLOUD_PROVIDER_KEYS.filter((k) => Boolean(env[k] && String(env[k]).trim() && String(env[k]) !== '0')),
  ]);

  const tlsVerificationDisabled = Boolean(
    String(env.NODE_TLS_REJECT_UNAUTHORIZED ?? '').trim() === '0' ||
    mainCfg.tlsDisabled ||
    localCfg.tlsDisabled
  );

  return {
    envBaseUrl,
    settingsFound: mainCfg.found || localCfg.found,
    localSettingsFound: localCfg.found,
    settingsBaseUrl,
    settingsBaseUrlSource,
    settingsProxy,
    settingsNoProxy,
    parseError: mainCfg.parseError || localCfg.parseError,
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
  const host = rawHost === '0.0.0.0' ? '127.0.0.1' : rawHost;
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
  const readFile = deps.readFile || fs.readFile;
  const probeTcp = deps.probeLocalTcpPort || probeLocalTcpPort;
  const resolved = deps.intlResolved || Intl.DateTimeFormat().resolvedOptions();

  const localTimezone = resolved.timeZone || 'unknown';
  const localLocale = resolved.locale || env.LANG || 'unknown';
  const tzCountry = inferCountryFromTz(localTimezone);
  const egressCountry = activeEgress?.countryCode || null;

  const timezoneMismatch = Boolean(
    tzCountry && egressCountry && tzCountry !== egressCountry
  );

  const claudeCode = await readSafeClaudeCodeSettings({ env, homeDir, readFile });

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
      claudeCode.settingsProxy !== shellProxyPrimary
  );

  const tlsVerificationDisabled = Boolean(claudeCode.tlsVerificationDisabled);
  let localGatewayReachable = null;
  if (baseUrlKind === 'local_gateway' && (!offline || typeof deps.probeLocalTcpPort === 'function')) {
    localGatewayReachable = await probeTcp(activeBaseUrl);
  }

  let status = 'pass';
  if (
    claudeNoProxyRisk.bypassed ||
    proxyConflict ||
    tlsVerificationDisabled ||
    claudeCode.authEnvConflict ||
    localGatewayReachable === false
  ) {
    status = 'warn';
  } else if (
    timezoneMismatch ||
    (baseUrlKind && baseUrlKind !== 'official') ||
    claudeCode.cloudProviderOverride.length > 0
  ) {
    status = 'info';
  }

  return {
    localTimezone,
    localLocale,
    tzCountry,
    egressCountry,
    timezoneMismatch,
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
  };
}
