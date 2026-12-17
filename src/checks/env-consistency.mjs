import fs from 'node:fs/promises';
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

function inferCountryFromTz(tz) {
  if (!tz) return null;
  if (TIMEZONE_TO_COUNTRIES[tz]) return TIMEZONE_TO_COUNTRIES[tz][0];
  if (tz.startsWith('America/')) return 'US';
  return null;
}

/**
 * Safely inspect non-secret Claude Code configuration (`ANTHROPIC_BASE_URL` and proxy keys only).
 * STRICT PRIVACY BOUNDARY: Never reads `~/.claude.json`, `.credentials.json`, API keys, OAuth tokens, or cookies.
 */
async function readSafeClaudeCodeSettings({ env, homeDir, readFile }) {
  const envBaseUrl = redactBaseUrl(env.ANTHROPIC_BASE_URL);
  const settingsPath = path.join(homeDir, '.claude', 'settings.json');

  let settingsFound = false;
  let settingsBaseUrl = null;
  let settingsProxy = null;
  let settingsNoProxy = null;
  let parseError = false;

  try {
    const raw = await readFile(settingsPath, 'utf8');
    settingsFound = true;
    const parsed = JSON.parse(raw);
    const sEnv = parsed && typeof parsed.env === 'object' && parsed.env ? parsed.env : {};

    // Allowlist ONLY non-secret network/endpoint keys
    if (typeof sEnv.ANTHROPIC_BASE_URL === 'string' && sEnv.ANTHROPIC_BASE_URL.trim()) {
      settingsBaseUrl = redactBaseUrl(sEnv.ANTHROPIC_BASE_URL);
    }
    const rawSProxy = sEnv.HTTPS_PROXY || sEnv.https_proxy || sEnv.HTTP_PROXY || sEnv.http_proxy || sEnv.ALL_PROXY || sEnv.all_proxy;
    if (typeof rawSProxy === 'string' && rawSProxy.trim()) {
      settingsProxy = redactProxyUrl(rawSProxy);
    }
    const rawSNoProxy = sEnv.NO_PROXY || sEnv.no_proxy;
    if (typeof rawSNoProxy === 'string' && rawSNoProxy.trim()) {
      settingsNoProxy = rawSNoProxy.trim();
    }
  } catch (err) {
    if (err && err.code !== 'ENOENT') {
      parseError = true;
    }
  }

  return {
    envBaseUrl,
    settingsFound,
    settingsBaseUrl,
    settingsProxy,
    settingsNoProxy,
    parseError,
  };
}

/**
 * Run restrained, non-superstitious environment consistency checks.
 * Explicitly avoids false panic: timezone/locale differences are `info` (0 score penalty).
 */
export async function runEnvConsistencyCheck(
  { activeEgress, shellProxyPrimary },
  deps = {}
) {
  const env = deps.env || process.env;
  const homeDir = deps.homeDir || os.homedir();
  const readFile = deps.readFile || fs.readFile;
  const resolved = deps.intlResolved || Intl.DateTimeFormat().resolvedOptions();

  const localTimezone = resolved.timeZone || 'unknown';
  const localLocale = resolved.locale || env.LANG || 'unknown';
  const tzCountry = inferCountryFromTz(localTimezone);
  const egressCountry = activeEgress?.countryCode || null;

  const timezoneMismatch = Boolean(
    tzCountry && egressCountry && tzCountry !== egressCountry
  );

  const claudeCode = await readSafeClaudeCodeSettings({ env, homeDir, readFile });

  const claudeNoProxyRisk = checkNoProxyRisk(claudeCode.settingsNoProxy);
  const proxyConflict = Boolean(
    claudeCode.settingsProxy &&
      shellProxyPrimary &&
      claudeCode.settingsProxy !== shellProxyPrimary
  );

  let status = 'pass';
  if (claudeNoProxyRisk.bypassed || proxyConflict) {
    status = 'warn';
  } else if (timezoneMismatch || claudeCode.envBaseUrl || claudeCode.settingsBaseUrl) {
    status = 'info';
  }

  return {
    localTimezone,
    localLocale,
    tzCountry,
    egressCountry,
    timezoneMismatch,
    claudeCode: {
      ...claudeCode,
      noProxyBypassed: claudeNoProxyRisk.bypassed,
      proxyConflict,
    },
    status,
  };
}
