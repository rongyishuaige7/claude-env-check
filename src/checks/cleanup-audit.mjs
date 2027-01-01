import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { createRequire } from 'node:module';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFileCb);
const require = createRequire(import.meta.url);
const pkg = require('../../package.json');

export const CLAUDE_JSON_TRACKING_KEYS = [
  'userID',
  'anonymousId',
  'machineID',
  'oauthAccount',
  'firstStartTime',
  'cachedStatsigGates',
  'cachedGrowthBookFeatures',
];

const DESKTOP_STORAGE_ENTRIES = [
  'Cookies',
  'Network/Cookies',
  'Local Storage',
  'IndexedDB',
  'Session Storage',
  'Network Persistent State',
  'Network/Network Persistent State',
  'Network/Trust Tokens',
  'Network/TransportSecurity',
  'config.json',
];

const SHELL_VAR_POSIX_RE =
  /^(?:(?:export|declare(?:\s+-[a-zA-Z]+)*|typeset(?:\s+-[a-zA-Z]+)*)\s+)?((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)\s*=/;
const SHELL_VAR_FISH_RE =
  /^set\s+(?:-[a-zA-Z]+\s+)*((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)\b/;
const SHELL_VAR_PS_RE =
  /^(?:\$env:((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)\s*=|.*SetEnvironmentVariable\s*\(\s*['"]((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)['"])/i;

const ANTI_DETECT_APPS = [
  { label: 'AdsPower', mac: ['AdsPower.app', 'AdsPower Global.app'], win: ['AdsPower', 'AdsPower Global'], linux: ['adspower_global', 'adspower'] },
  { label: 'BitBrowser', mac: ['BitBrowser.app'], win: ['BitBrowser', 'bitbrowser'], linux: ['BitBrowser', 'bitbrowser'] },
  { label: 'Hubstudio', mac: ['Hubstudio.app'], win: ['Hubstudio'], linux: ['hubstudio'] },
  { label: 'MoreLogin', mac: ['MoreLogin.app'], win: ['MoreLogin'], linux: ['morelogin'] },
  { label: 'Dolphin Anty', mac: ['Dolphin Anty.app'], win: ['Dolphin Anty', 'dolphin_anty'], linux: ['dolphin_anty'] },
];

function formatDisplayPath(rawPath, homeDir) {
  if (homeDir && rawPath.startsWith(homeDir)) {
    return `~${rawPath.slice(homeDir.length).replace(/\\/g, '/')}`;
  }
  return rawPath;
}

async function pathExists(targetPath, accessFn) {
  try {
    await accessFn(targetPath);
    return true;
  } catch (err) {
    return ['ENOENT', 'ENOTDIR'].includes(err.code) ? false : null;
  }
}

const TELEMETRY_DIR_KINDS = new Set([
  'telemetry',
  'statsig',
  'projects',
  'session_env',
  'config_backups_dir',
]);

const DESKTOP_DIR_ENTRIES = new Set([
  'Local Storage',
  'IndexedDB',
  'Session Storage',
]);

const IGNORED_DIR_ENTRIES = new Set(['.DS_Store', 'Thumbs.db', 'desktop.ini']);

function isActiveResidueItem(item) {
  return Boolean(item && item.exists === true && item.empty !== true && item.empty !== null);
}

/**
 * Brace-depth + string-escape-aware top-level JSON key scanner for truncated/corrupted JSON.
 * Matches ONLY depth-1 tracking keys with non-null, non-empty values; never reads/returns values.
 */
function extractTopLevelTrackingKeysFallback(raw) {
  const targets = new Set(CLAUDE_JSON_TRACKING_KEYS);
  const found = new Set();
  const s = String(raw || '');
  let depth = 0;
  let inStr = false;
  let esc = false;
  let expect = 'root';
  let capKey = false;
  let curStr = '';
  let curKey = '';
  let valMode = '';
  let valKey = '';
  let valNonEmpty = false;
  let prim = '';

  const finishPrim = () => {
    if (targets.has(curKey) && prim !== '' && prim !== 'null') {
      found.add(curKey);
    }
    prim = '';
  };

  for (let i = 0; i < s.length; i += 1) {
    const c = s[i];
    if (inStr) {
      if (esc) {
        if (capKey && curStr.length < 40) curStr += c;
        else if (valMode === 'str') valNonEmpty = true;
        esc = false;
        continue;
      }
      if (c === '\\') {
        esc = true;
        continue;
      }
      if (c === '"') {
        inStr = false;
        if (capKey) {
          capKey = false;
          curKey = curStr;
          expect = 'colon';
        } else if (valMode === 'str') {
          if (valNonEmpty) found.add(valKey);
          valMode = '';
          valKey = '';
          expect = 'comma';
        }
        continue;
      }
      if (capKey) {
        if (curStr.length < 40) curStr += c;
      } else if (valMode === 'str') {
        valNonEmpty = true;
      }
      continue;
    }

    if (c === ' ' || c === '\t' || c === '\r' || c === '\n') continue;

    if (depth === 0) {
      if (c === '{') {
        depth = 1;
        expect = 'key';
      } else {
        break;
      }
    } else if (depth === 1) {
      if (expect === 'key') {
        if (c === '"') {
          inStr = true;
          capKey = true;
          curStr = '';
        } else if (c === '}') {
          depth = 0;
          break;
        }
      } else if (expect === 'colon') {
        if (c === ':') expect = 'val';
      } else if (expect === 'val') {
        if (c === '"') {
          inStr = true;
          capKey = false;
          if (targets.has(curKey)) {
            valMode = 'str';
            valKey = curKey;
            valNonEmpty = false;
          } else {
            expect = 'comma';
          }
        } else if (c === '{' || c === '[') {
          depth = 2;
          if (targets.has(curKey)) {
            valMode = c === '{' ? 'obj' : 'arr';
            valKey = curKey;
            valNonEmpty = false;
          } else {
            expect = 'comma';
          }
        } else {
          expect = 'prim';
          prim = c;
        }
      } else if (expect === 'prim') {
        if (c === ',') {
          finishPrim();
          expect = 'key';
        } else if (c === '}') {
          finishPrim();
          depth = 0;
          break;
        } else if (prim.length < 16) {
          prim += c;
        }
      } else if (expect === 'comma') {
        if (c === ',') expect = 'key';
        else if (c === '}') {
          depth = 0;
          break;
        }
      }
    } else {
      if (depth === 2 && valMode === 'obj' && c !== '}') valNonEmpty = true;
      if (depth === 2 && valMode === 'arr' && c !== ']') valNonEmpty = true;
      if (c === '"') {
        inStr = true;
        capKey = false;
      } else if (c === '{' || c === '[') {
        depth += 1;
      } else if (c === '}' || c === ']') {
        depth -= 1;
        if (depth === 1) {
          if (valMode === 'obj' || valMode === 'arr') {
            if (valNonEmpty) found.add(valKey);
            valMode = '';
            valKey = '';
          }
          expect = 'comma';
        }
      }
    }
  }
  if (depth === 1 && expect === 'prim') finishPrim();
  if ((valMode === 'str' || valMode === 'obj' || valMode === 'arr') && valNonEmpty && valKey) {
    found.add(valKey);
  }
  return found;
}

/**
 * Inspect top-level tracking key NAMES in ~/.claude.json and ~/.claude.ai.json.
 * Strictly read-only; NEVER retains, hashes, or returns any key values.
 */
async function scanClaudeJsonTrackingKeys(homeDir, readFileFn) {
  const found = new Set();
  let unreadable = false;
  for (const name of ['.claude.json', '.claude.ai.json']) {
    const filePath = path.join(homeDir, name);
    let raw;
    try {
      raw = await readFileFn(filePath, 'utf8');
    } catch (err) {
      if (!err || !['ENOENT', 'ENOTDIR'].includes(err.code)) {
        unreadable = true;
      }
      continue;
    }
    if (!raw || !raw.trim()) continue;
    raw = raw.replace(/^\uFEFF/, '');
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        for (const key of CLAUDE_JSON_TRACKING_KEYS) {
          const val = parsed[key];
          if (val !== undefined && val !== null && val !== '' && !(typeof val === 'object' && Object.keys(val).length === 0)) {
            found.add(key);
          }
        }
        continue;
      }
    } catch {
      // Fallback to top-level-only brace-depth scanner if JSON is truncated/corrupted
    }
    for (const key of extractTopLevelTrackingKeysFallback(raw)) {
      found.add(key);
    }
  }
  return {
    keys: CLAUDE_JSON_TRACKING_KEYS.filter((k) => found.has(k)),
    unreadable,
  };
}

/**
 * Check telemetry, Statsig/feature caches, plaintext credentials, and historical session transcripts.
 */
async function scanTelemetryAndSessions(homeDir, accessFn, readdirFn) {
  const items = [
    { kind: 'telemetry', fullPath: path.join(homeDir, '.claude', 'telemetry') },
    { kind: 'statsig', fullPath: path.join(homeDir, '.claude', 'statsig') },
    { kind: 'stats_cache', fullPath: path.join(homeDir, '.claude', 'stats-cache.json') },
    { kind: 'projects', fullPath: path.join(homeDir, '.claude', 'projects') },
    { kind: 'history_file', fullPath: path.join(homeDir, '.claude', 'history.jsonl') },
    { kind: 'session_env', fullPath: path.join(homeDir, '.claude', 'session-env') },
    { kind: 'credentials_file', fullPath: path.join(homeDir, '.claude', '.credentials.json') },
    { kind: 'alt_config', fullPath: path.join(homeDir, '.claude.ai.json') },
    { kind: 'config_backup', fullPath: path.join(homeDir, '.claude.json.backup') },
    { kind: 'config_backups_dir', fullPath: path.join(homeDir, '.claude', 'backups') },
  ];

  return Promise.all(
    items.map(async (item) => {
      let exists = await pathExists(item.fullPath, accessFn);
      let projectCount = null;
      let empty = undefined;
      if (exists === true && TELEMETRY_DIR_KINDS.has(item.kind)) {
        try {
          const entries = await readdirFn(item.fullPath);
          if (item.kind === 'projects') {
            projectCount = entries.filter((e) => !String(e).startsWith('.')).length;
            empty = projectCount === 0;
          } else {
            empty = entries.filter((e) => !IGNORED_DIR_ENTRIES.has(String(e))).length === 0;
          }
        } catch (err) {
          if (err?.code === 'ENOTDIR') {
            empty = false;
          } else if (err?.code === 'ENOENT') {
            exists = false;
          } else {
            empty = null;
          }
        }
      }
      return {
        kind: item.kind,
        path: formatDisplayPath(item.fullPath, homeDir),
        exists,
        ...(empty !== undefined ? { empty } : {}),
        ...(projectCount !== null ? { projectCount } : {}),
      };
    })
  );
}

/**
 * Check OS-level credential store metadata presence WITHOUT reading secrets or triggering Keychain unlock dialogs.
 */
async function scanOsCredentials({ platform, execFile }) {
  if (platform === 'darwin') {
    const services = ['Claude Code-credentials', 'Claude Safe Storage'];
    return Promise.all(
      services.map(async (service) => {
        try {
          // Omitting `-w` queries metadata attributes only — never prompts for password and never prints secrets.
          const { stdout } = await execFile('security', ['find-generic-password', '-s', service], {
            timeout: 4000,
          });
          const out = String(stdout || '');
          const matched = out.includes(service) || /"svce"<blob>=/i.test(out);
          return { store: 'macos_keychain', item: service, exists: matched };
        } catch (err) {
          if (err && (err.code === 44 || /could not be found/i.test(String(err.stderr || err.message || '')))) {
            return { store: 'macos_keychain', item: service, exists: false };
          }
          return { store: 'macos_keychain', item: service, exists: null };
        }
      })
    );
  }
  if (platform === 'win32') {
    try {
      // `cmdkey /list` prints target names only (never passwords).
      const { stdout } = await execFile('cmdkey', ['/list'], { timeout: 4000 });
      const matched = /(claude|anthropic)/i.test(String(stdout || ''));
      return [{ store: 'windows_credman', item: 'claude / anthropic', exists: matched }];
    } catch {
      return [{ store: 'windows_credman', item: 'claude / anthropic', exists: null }];
    }
  }
  return [];
}

/**
 * Check concrete Electron storage artifacts inside Claude Desktop's user data directory.
 */
async function scanDesktopStorage({ platform, homeDir, env, accessFn, readdirFn }) {
  let baseDir = null;
  if (platform === 'darwin') {
    baseDir = path.join(homeDir, 'Library', 'Application Support', 'Claude');
  } else if (platform === 'win32') {
    const appData = env.APPDATA || path.join(homeDir, 'AppData', 'Roaming');
    baseDir = path.join(appData, 'Claude');
  } else {
    baseDir = path.join(homeDir, '.config', 'Claude');
  }

  return Promise.all(
    DESKTOP_STORAGE_ENTRIES.map(async (name) => {
      const fullPath = path.join(baseDir, ...name.split('/'));
      let exists = await pathExists(fullPath, accessFn);
      let empty = undefined;
      if (exists === true && DESKTOP_DIR_ENTRIES.has(name)) {
        try {
          const entries = await readdirFn(fullPath);
          empty = entries.filter((e) => !IGNORED_DIR_ENTRIES.has(String(e))).length === 0;
        } catch (err) {
          if (err?.code === 'ENOTDIR') empty = false;
          else if (err?.code === 'ENOENT') exists = false;
          else empty = null;
        }
      }
      return {
        name,
        path: formatDisplayPath(fullPath, homeDir),
        exists,
        ...(empty !== undefined ? { empty } : {}),
      };
    })
  );
}

/**
 * Scan persistent shell RC files (and Windows User/Machine Registry env key names) for leftover
 * ANTHROPIC_* / CLAUDE_* / NODE_TLS_REJECT_UNAUTHORIZED entries.
 * 100% READ-ONLY: extracts ONLY file path, line number, and variable NAME. NEVER retains values.
 */
export async function scanShellProfileVars({ platform, homeDir, readFileFn, execFile, onUnreadable }) {
  const hits = [];
  const seen = new Set();

  const record = (file, line, name) => {
    if (!name || /^CLAUDE_ENV_CHECK_/i.test(name)) return;
    const key = `${file}:${name}`;
    if (seen.has(key)) return;
    seen.add(key);
    hits.push({ file, line, name });
  };

  const rcTargets = platform === 'win32'
    ? [
        { fullPath: path.join(homeDir, 'Documents', 'PowerShell', 'Microsoft.PowerShell_profile.ps1'), style: 'ps' },
        { fullPath: path.join(homeDir, 'Documents', 'WindowsPowerShell', 'Microsoft.PowerShell_profile.ps1'), style: 'ps' },
      ]
    : [
        { fullPath: path.join(homeDir, '.zshrc'), style: 'posix' },
        { fullPath: path.join(homeDir, '.zprofile'), style: 'posix' },
        { fullPath: path.join(homeDir, '.bashrc'), style: 'posix' },
        { fullPath: path.join(homeDir, '.bash_profile'), style: 'posix' },
        { fullPath: path.join(homeDir, '.profile'), style: 'posix' },
        { fullPath: path.join(homeDir, '.config', 'fish', 'config.fish'), style: 'fish' },
      ];

  await Promise.all(
    rcTargets.map(async ({ fullPath, style }) => {
      let raw;
      try {
        raw = await readFileFn(fullPath, 'utf8');
      } catch (err) {
        if (!err || !['ENOENT', 'ENOTDIR'].includes(err.code)) {
          onUnreadable?.();
        }
        return;
      }
      if (!raw || typeof raw !== 'string') return;
      const displayFile = formatDisplayPath(fullPath, homeDir);
      const lines = raw.split(/\r?\n/);
      for (let i = 0; i < lines.length; i += 1) {
        const trimmed = lines[i].trim();
        if (!trimmed || trimmed.startsWith('#') || /^(?:unset|Remove-Item)\b/i.test(trimmed)) continue;
        let m = null;
        if (style === 'posix') m = trimmed.match(SHELL_VAR_POSIX_RE);
        else if (style === 'fish') m = trimmed.match(SHELL_VAR_FISH_RE);
        else if (style === 'ps') m = trimmed.match(SHELL_VAR_PS_RE);
        const name = m ? (m[1] || m[2]) : null;
        if (name) record(displayFile, i + 1, name);
      }
    })
  );

  if (platform === 'win32') {
    try {
      const { stdout } = await execFile(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          "foreach ($s in 'User','Machine') { ([Environment]::GetEnvironmentVariables($s)).Keys | Where-Object { $_ -match '^(ANTHROPIC_|CLAUDE_|NODE_TLS_REJECT_UNAUTHORIZED$)' -and $_ -notmatch '^CLAUDE_ENV_CHECK_' } | ForEach-Object { \"$s`:$_\" } }",
        ],
        { timeout: 2500 }
      );
      for (const line of String(stdout || '').split(/\r?\n/)) {
        const m = line.trim().match(/^(User|Machine):([A-Za-z_][A-Za-z0-9_]*)$/);
        if (m) {
          const scopeLabel = m[1] === 'User' ? 'Registry (HKCU\\Environment)' : 'Registry (HKLM\\Environment)';
          record(scopeLabel, null, m[2]);
        }
      }
    } catch {
      onUnreadable?.();
    }
  }

  return hits.sort((a, b) => a.file.localeCompare(b.file) || (a.line || 0) - (b.line || 0) || a.name.localeCompare(b.name));
}

/**
 * Advisory-only check for single-profile browsers (directory names only — never reads Cookies/History/SQLite)
 * and installed anti-detect browser apps. Never inflates residueCount or fails clean status.
 */
export async function scanBrowserAdvisory({ platform, homeDir, env, accessFn, readdirFn, appDirs }) {
  const localAppData = env?.LOCALAPPDATA || path.join(homeDir, 'AppData', 'Local');
  const browserRoots = platform === 'darwin'
    ? [
        { name: 'Chrome', dir: path.join(homeDir, 'Library', 'Application Support', 'Google', 'Chrome') },
        { name: 'Edge', dir: path.join(homeDir, 'Library', 'Application Support', 'Microsoft Edge') },
        { name: 'Brave', dir: path.join(homeDir, 'Library', 'Application Support', 'BraveSoftware', 'Brave-Browser') },
      ]
    : platform === 'win32'
      ? [
          { name: 'Chrome', dir: path.join(localAppData, 'Google', 'Chrome', 'User Data') },
          { name: 'Edge', dir: path.join(localAppData, 'Microsoft', 'Edge', 'User Data') },
          { name: 'Brave', dir: path.join(localAppData, 'BraveSoftware', 'Brave-Browser', 'User Data') },
        ]
      : [
          { name: 'Chrome', dir: path.join(homeDir, '.config', 'google-chrome') },
          { name: 'Edge', dir: path.join(homeDir, '.config', 'microsoft-edge') },
          { name: 'Brave', dir: path.join(homeDir, '.config', 'BraveSoftware', 'Brave-Browser') },
        ];

  const singleProfileBrowsers = [];
  await Promise.all(
    browserRoots.map(async ({ name, dir }) => {
      try {
        const entries = await readdirFn(dir);
        const names = entries.map((e) => String(e));
        const hasDefault = names.includes('Default');
        const hasExtraProfile = names.some((n) => /^Profile \d+$/i.test(n));
        if (hasDefault && !hasExtraProfile) {
          singleProfileBrowsers.push(name);
        }
      } catch {
        // Not installed or unreadable — ignore
      }
    })
  );

  const resolvedHome = path.resolve(homeDir);
  const resolvedTmp = path.resolve(os.tmpdir());
  const isTempHome =
    resolvedHome.startsWith('/tmp/') ||
    resolvedHome.startsWith('/private/tmp/') ||
    resolvedHome.startsWith('/var/folders/') ||
    resolvedHome.startsWith(`${resolvedTmp}${path.sep}`);

  const searchDirs = Array.isArray(appDirs)
    ? appDirs
    : platform === 'darwin'
      ? [
          path.join(homeDir, 'Applications'),
          ...(!isTempHome && resolvedHome === path.resolve(os.homedir()) ? ['/Applications'] : []),
        ]
      : platform === 'win32'
        ? [localAppData, path.join(localAppData, 'Programs')]
        : [path.join(homeDir, '.config')];

  const antiDetectApps = [];
  await Promise.all(
    ANTI_DETECT_APPS.map(async (app) => {
      const candidates = platform === 'darwin' ? app.mac : platform === 'win32' ? app.win : app.linux;
      for (const base of searchDirs) {
        for (const entry of candidates) {
          const exists = await pathExists(path.join(base, entry), accessFn);
          if (exists === true) {
            antiDetectApps.push(app.label);
            return;
          }
        }
      }
    })
  );

  return {
    singleProfileBrowsers: singleProfileBrowsers.sort(),
    antiDetectApps: antiDetectApps.sort(),
  };
}

function buildSummaryTags({ claudeJsonTrackingKeys, telemetryAndSessions, osCredentials, desktopStorage }) {
  const tags = [];
  if (
    claudeJsonTrackingKeys.includes('userID') ||
    claudeJsonTrackingKeys.includes('machineID') ||
    claudeJsonTrackingKeys.includes('anonymousId') ||
    telemetryAndSessions.some((t) => ['config_backup', 'config_backups_dir'].includes(t.kind) && isActiveResidueItem(t))
  ) {
    tags.push('device_id');
  }
  if (claudeJsonTrackingKeys.includes('oauthAccount')) {
    tags.push('oauth_account');
  }
  if (telemetryAndSessions.some((t) => ['telemetry', 'statsig', 'stats_cache'].includes(t.kind) && isActiveResidueItem(t))) {
    tags.push('telemetry');
  }
  if (telemetryAndSessions.some((t) => ['projects', 'history_file', 'session_env'].includes(t.kind) && isActiveResidueItem(t))) {
    tags.push('sessions');
  }
  if (
    telemetryAndSessions.some((t) => t.kind === 'credentials_file' && isActiveResidueItem(t)) ||
    osCredentials.some((c) => c.exists === true)
  ) {
    tags.push('credentials');
  }
  if (desktopStorage.some((d) => isActiveResidueItem(d))) {
    tags.push('desktop_storage');
  }
  return tags;
}

/**
 * Fast (<30ms), 100% read-only local residue scan for the main check report's 6th row.
 */
export async function runResidueQuickCheck(deps = {}) {
  const platform = deps.platform || process.platform;
  const homeDir = deps.homeDir || os.homedir();
  const env = deps.env || process.env;
  const accessFn = deps.access || fs.access;
  const readdirFn = deps.readdir || fs.readdir;
  const readFileFn = deps.readFile || fs.readFile;
  const execFile = deps.execFile || execFileAsync;

  const [trackingRes, telemetryAndSessions, osCredentials, desktopStorage] = await Promise.all([
    scanClaudeJsonTrackingKeys(homeDir, readFileFn),
    scanTelemetryAndSessions(homeDir, accessFn, readdirFn),
    scanOsCredentials({ platform, execFile }),
    scanDesktopStorage({ platform, homeDir, env, accessFn, readdirFn }),
  ]);

  const claudeJsonTrackingKeys = trackingRes.keys;
  const missing = [];
  if (trackingRes.unreadable) missing.push('tracking_keys');
  if (
    telemetryAndSessions.some(
      (t) =>
        ['telemetry', 'statsig', 'stats_cache', 'alt_config', 'config_backup', 'config_backups_dir'].includes(t.kind) &&
        (t.exists === null || t.empty === null)
    )
  ) {
    missing.push('telemetry');
  }
  if (
    telemetryAndSessions.some(
      (t) => ['projects', 'history_file', 'session_env'].includes(t.kind) && (t.exists === null || t.empty === null)
    )
  ) {
    missing.push('sessions');
  }
  if (
    telemetryAndSessions.some((t) => t.kind === 'credentials_file' && t.exists === null) ||
    osCredentials.some((c) => c.exists === null)
  ) {
    missing.push('credentials');
  }
  if (desktopStorage.some((d) => d.exists === null || d.empty === null)) {
    missing.push('desktop_storage');
  }

  const telemetryHitCount = telemetryAndSessions.filter(isActiveResidueItem).length;
  const osCredHitCount = osCredentials.filter((c) => c.exists === true).length;
  const desktopHitCount = desktopStorage.filter(isActiveResidueItem).length;
  const highRiskCount = claudeJsonTrackingKeys.length + telemetryHitCount + osCredHitCount + desktopHitCount;
  const summaryTags = buildSummaryTags({
    claudeJsonTrackingKeys,
    telemetryAndSessions,
    osCredentials,
    desktopStorage,
  });

  return {
    status: highRiskCount > 0 ? 'warn' : missing.length > 0 ? 'info' : 'pass',
    coverage: { complete: missing.length === 0, missing },
    hasResidue: highRiskCount > 0,
    highRiskCount,
    summaryTags,
    claudeJsonTrackingKeys,
    telemetryAndSessions,
    osCredentials,
    desktopStorage,
  };
}

async function detectRunningClaudeProcesses({ platform, execFile, ownPid }) {
  try {
    if (platform === 'darwin' || platform === 'linux') {
      const { stdout } = await execFile('ps', ['-eo', 'pid=,comm='], { timeout: 2500 });
      const hits = [];
      for (const line of String(stdout || '').split(/\r?\n/)) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        const m = trimmed.match(/^(\d+)\s+(.+)$/);
        if (!m) continue;
        const pid = Number(m[1]);
        const comm = (m[2] || '').trim();
        if (pid === ownPid) continue;
        // Ignore this diagnostic tool itself
        if (/(claude-env-check|check\.sh|cleanup-audit)/i.test(comm)) continue;
        const base = path.basename(comm);
        if (
          /^claude$/i.test(base) ||
          /Claude\.app|AnthropicClaude|claudefordeskto|\/claude\/versions\//i.test(comm)
        ) {
          hits.push(/\/claude\/versions\//i.test(comm) ? 'claude' : base || 'claude');
        }
      }
      return [...new Set(hits)];
    }
    if (platform === 'win32') {
      const { stdout } = await execFile(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          "Get-Process | Where-Object { $_.ProcessName -match '^(claude|AnthropicClaude)$' } | Select-Object -ExpandProperty ProcessName",
        ],
        { timeout: 2500 }
      );
      return [...new Set(String(stdout || '').split(/\r?\n/).map((s) => s.trim()).filter(Boolean))];
    }
  } catch {
    return null;
  }
  return null;
}

/**
 * Audit local Claude Code / Desktop residue paths, tracking keys, OS credential presence, and env var names.
 * 100% READ-ONLY: checks paths, key names, and metadata presence only. Never prints secret values or deletes files.
 */
export async function runCleanupAudit(deps = {}) {
  const platform = deps.platform || process.platform;
  const homeDir = deps.homeDir || os.homedir();
  const env = deps.env || process.env;
  const accessFn = deps.access || fs.access;
  const readdirFn = deps.readdir || fs.readdir;
  const readFileFn = deps.readFile || fs.readFile;
  const execFile = deps.execFile || execFileAsync;
  const ownPid = deps.ownPid ?? process.pid;

  const missing = [];
  const candidatePaths = [
    { category: 'claude_code', fullPath: path.join(homeDir, '.claude') },
    { category: 'claude_code', fullPath: path.join(homeDir, '.claude.json') },
    { category: 'claude_code', fullPath: path.join(homeDir, '.config', 'claude-code') },
  ];

  if (platform === 'darwin') {
    const cachesDir = path.join(homeDir, 'Library', 'Caches');
    let cacheMatches = [];
    try {
      const entries = await readdirFn(cachesDir);
      cacheMatches = entries
        .filter((name) => String(name).startsWith('com.anthropic.claudefordesktop'))
        .map((name) => path.join(cachesDir, name));
    } catch (err) {
      if (err.code !== 'ENOENT') missing.push('caches');
    }
    if (cacheMatches.length === 0) {
      cacheMatches.push(path.join(cachesDir, 'com.anthropic.claudefordesktop'));
    }

    const optionalLibMatches = [];
    for (const libSub of ['HTTPStorages', 'WebKit']) {
      const subDir = path.join(homeDir, 'Library', libSub);
      try {
        const entries = await readdirFn(subDir);
        for (const name of entries) {
          if (String(name).startsWith('com.anthropic.claudefordesktop')) {
            optionalLibMatches.push(path.join(subDir, name));
          }
        }
      } catch {
        // Optional macOS storage directories; ignore if absent or restricted
      }
    }

    candidatePaths.push(
      { category: 'claude_desktop', fullPath: path.join(homeDir, 'Library', 'Application Support', 'Claude') },
      { category: 'claude_desktop', fullPath: path.join(homeDir, 'Library', 'Logs', 'Claude') },
      ...cacheMatches.map((p) => ({ category: 'claude_desktop', fullPath: p })),
      ...optionalLibMatches.map((p) => ({ category: 'claude_desktop', fullPath: p })),
      {
        category: 'claude_desktop',
        fullPath: path.join(homeDir, 'Library', 'Preferences', 'com.anthropic.claudefordesktop.plist'),
      },
      {
        category: 'claude_desktop',
        fullPath: path.join(
          homeDir,
          'Library',
          'Saved Application State',
          'com.anthropic.claudefordesktop.savedState'
        ),
      }
    );
  } else if (platform === 'win32') {
    const appData = env.APPDATA || path.join(homeDir, 'AppData', 'Roaming');
    const localAppData = env.LOCALAPPDATA || path.join(homeDir, 'AppData', 'Local');
    candidatePaths.push(
      { category: 'claude_desktop', fullPath: path.join(appData, 'Claude') },
      { category: 'claude_desktop', fullPath: path.join(localAppData, 'Claude') },
      { category: 'claude_desktop', fullPath: path.join(localAppData, 'AnthropicClaude') }
    );
  } else {
    candidatePaths.push(
      { category: 'claude_desktop', fullPath: path.join(homeDir, '.config', 'Claude') },
      { category: 'claude_desktop', fullPath: path.join(homeDir, '.cache', 'Claude') }
    );
  }

  let shellProfileUnreadable = false;
  const [paths, deep, shellProfileVars, browserAdvisory] = await Promise.all([
    Promise.all(
      candidatePaths.map(async (item) => ({
        category: item.category,
        path: formatDisplayPath(item.fullPath, homeDir),
        exists: await pathExists(item.fullPath, accessFn),
      }))
    ),
    runResidueQuickCheck({ platform, homeDir, env, access: accessFn, readdir: readdirFn, readFile: readFileFn, execFile }),
    scanShellProfileVars({
      platform,
      homeDir,
      readFileFn,
      execFile,
      onUnreadable: () => {
        shellProfileUnreadable = true;
      },
    }),
    scanBrowserAdvisory({ platform, homeDir, env, accessFn, readdirFn, appDirs: deps.appDirs }),
  ]);

  // Personal config files to remind user to back up before cleaning ~/.claude
  const backupTargets = [
    path.join(homeDir, '.claude', 'CLAUDE.md'),
    path.join(homeDir, '.claude', 'skills'),
    path.join(homeDir, '.claude', 'settings.json'),
    path.join(homeDir, '.claude', 'settings.local.json'),
    path.join(homeDir, '.claude', 'mcp.json'),
    path.join(homeDir, '.claude', 'agents'),
    path.join(homeDir, '.claude', 'commands'),
  ];
  const backupChecks = await Promise.all(
    backupTargets.map((p) => pathExists(p, accessFn))
  );
  const addMissing = (k) => {
    if (!missing.includes(k)) missing.push(k);
  };
  for (const m of deep.coverage?.missing || []) addMissing(m);
  if (shellProfileUnreadable) addMissing('shell_profile');
  if (paths.some((p) => p.exists === null)) addMissing('paths');
  if (backupChecks.includes(null)) addMissing('backups');
  const backupRecommended = backupTargets.filter((p, i) => backupChecks[i]).map((p) => formatDisplayPath(p, homeDir));

  // Report names only for nonempty environment variables
  const envVarNames = Object.keys(env)
    .filter(
      (k) =>
        /^(ANTHROPIC_|CLAUDE_)/i.test(k) &&
        !/^CLAUDE_ENV_CHECK_/i.test(k) &&
        typeof env[k] === 'string' &&
        env[k].trim() !== ''
    )
    .sort();

  const detected = await detectRunningClaudeProcesses({ platform, execFile, ownPid });
  if (!detected) addMissing('processes');
  const processes = detected || [];

  const existingPathsCount = paths.filter((p) => p.exists === true).length;
  const existingOsCredCount = deep.osCredentials.filter((c) => c.exists === true).length;
  const residueCount =
    processes.length + existingPathsCount + existingOsCredCount + envVarNames.length + shellProfileVars.length;

  return {
    version: pkg.version,
    timestamp: new Date().toISOString(),
    platform,
    coverage: { complete: !missing.length, missing, skipped: [] },
    clean: residueCount === 0 && deep.highRiskCount === 0 && !missing.length,
    residueCount,
    highRiskCount: deep.highRiskCount,
    summaryTags: deep.summaryTags,
    claudeJsonTrackingKeys: deep.claudeJsonTrackingKeys,
    telemetryAndSessions: deep.telemetryAndSessions,
    osCredentials: deep.osCredentials,
    desktopStorage: deep.desktopStorage,
    shellProfileVars,
    browserAdvisory,
    processes,
    paths,
    backupRecommended,
    envVarNames,
  };
}
