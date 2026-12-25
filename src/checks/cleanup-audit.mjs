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
  'Local Storage',
  'IndexedDB',
  'Session Storage',
  'Network Persistent State',
  'config.json',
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

/**
 * Inspect top-level tracking key NAMES in ~/.claude.json and ~/.claude.ai.json.
 * Strictly read-only; NEVER retains, hashes, or returns any key values.
 */
async function scanClaudeJsonTrackingKeys(homeDir, readFileFn) {
  const found = new Set();
  for (const name of ['.claude.json', '.claude.ai.json']) {
    const filePath = path.join(homeDir, name);
    let raw;
    try {
      raw = await readFileFn(filePath, 'utf8');
    } catch {
      continue;
    }
    if (!raw || !raw.trim()) continue;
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
      // Fallback to top-level key-name pattern if JSON is truncated/corrupted
    }
    for (const key of CLAUDE_JSON_TRACKING_KEYS) {
      if (new RegExp(`"${key}"\\s*:`).test(raw)) {
        found.add(key);
      }
    }
  }
  return CLAUDE_JSON_TRACKING_KEYS.filter((k) => found.has(k));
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
    { kind: 'credentials_file', fullPath: path.join(homeDir, '.claude', '.credentials.json') },
    { kind: 'alt_config', fullPath: path.join(homeDir, '.claude.ai.json') },
  ];

  return Promise.all(
    items.map(async (item) => {
      const exists = await pathExists(item.fullPath, accessFn);
      let projectCount = null;
      if (item.kind === 'projects' && exists === true) {
        try {
          const entries = await readdirFn(item.fullPath);
          projectCount = entries.filter((e) => !String(e).startsWith('.')).length;
        } catch {
          projectCount = null;
        }
      }
      return {
        kind: item.kind,
        path: formatDisplayPath(item.fullPath, homeDir),
        exists,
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
            timeout: 2000,
          });
          const out = String(stdout || '');
          const matched = out.includes(service) || /"svce"<blob>=/i.test(out);
          return { store: 'macos_keychain', item: service, exists: matched };
        } catch (err) {
          if (err && (err.code === 44 || /could not be found/i.test(String(err.stderr || err.message || '')))) {
            return { store: 'macos_keychain', item: service, exists: false };
          }
          return { store: 'macos_keychain', item: service, exists: false };
        }
      })
    );
  }
  if (platform === 'win32') {
    try {
      // `cmdkey /list` prints target names only (never passwords).
      const { stdout } = await execFile('cmdkey', ['/list'], { timeout: 2000 });
      const matched = /(claude|anthropic)/i.test(String(stdout || ''));
      return [{ store: 'windows_credman', item: 'claude / anthropic', exists: matched }];
    } catch {
      return [{ store: 'windows_credman', item: 'claude / anthropic', exists: false }];
    }
  }
  return [];
}

/**
 * Check concrete Electron storage artifacts inside Claude Desktop's user data directory.
 */
async function scanDesktopStorage({ platform, homeDir, env, accessFn }) {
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
      const fullPath = path.join(baseDir, name);
      const exists = await pathExists(fullPath, accessFn);
      return {
        name,
        path: formatDisplayPath(fullPath, homeDir),
        exists,
      };
    })
  );
}

function buildSummaryTags({ claudeJsonTrackingKeys, telemetryAndSessions, osCredentials, desktopStorage }) {
  const tags = [];
  if (claudeJsonTrackingKeys.includes('userID') || claudeJsonTrackingKeys.includes('machineID') || claudeJsonTrackingKeys.includes('anonymousId')) {
    tags.push('device_id');
  }
  if (claudeJsonTrackingKeys.includes('oauthAccount')) {
    tags.push('oauth_account');
  }
  if (telemetryAndSessions.some((t) => ['telemetry', 'statsig', 'stats_cache'].includes(t.kind) && t.exists === true)) {
    tags.push('telemetry');
  }
  if (telemetryAndSessions.some((t) => t.kind === 'projects' && t.exists === true)) {
    tags.push('sessions');
  }
  if (
    telemetryAndSessions.some((t) => t.kind === 'credentials_file' && t.exists === true) ||
    osCredentials.some((c) => c.exists === true)
  ) {
    tags.push('credentials');
  }
  if (desktopStorage.some((d) => d.exists === true)) {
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

  const [claudeJsonTrackingKeys, telemetryAndSessions, osCredentials, desktopStorage] = await Promise.all([
    scanClaudeJsonTrackingKeys(homeDir, readFileFn),
    scanTelemetryAndSessions(homeDir, accessFn, readdirFn),
    scanOsCredentials({ platform, execFile }),
    scanDesktopStorage({ platform, homeDir, env, accessFn }),
  ]);

  const telemetryHitCount = telemetryAndSessions.filter((t) => t.exists === true).length;
  const osCredHitCount = osCredentials.filter((c) => c.exists === true).length;
  const desktopHitCount = desktopStorage.filter((d) => d.exists === true).length;
  const highRiskCount = claudeJsonTrackingKeys.length + telemetryHitCount + osCredHitCount + desktopHitCount;
  const summaryTags = buildSummaryTags({
    claudeJsonTrackingKeys,
    telemetryAndSessions,
    osCredentials,
    desktopStorage,
  });

  return {
    status: highRiskCount > 0 ? 'warn' : 'pass',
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

    candidatePaths.push(
      { category: 'claude_desktop', fullPath: path.join(homeDir, 'Library', 'Application Support', 'Claude') },
      ...cacheMatches.map((p) => ({ category: 'claude_desktop', fullPath: p })),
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

  const [paths, deep] = await Promise.all([
    Promise.all(
      candidatePaths.map(async (item) => ({
        category: item.category,
        path: formatDisplayPath(item.fullPath, homeDir),
        exists: await pathExists(item.fullPath, accessFn),
      }))
    ),
    runResidueQuickCheck({ platform, homeDir, env, access: accessFn, readdir: readdirFn, readFile: readFileFn, execFile }),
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
  if (paths.some((p) => p.exists === null)) missing.push('paths');
  if (backupChecks.includes(null)) missing.push('backups');
  const backupRecommended = backupTargets.filter((p, i) => backupChecks[i]).map((p) => formatDisplayPath(p, homeDir));

  // Report names only for nonempty environment variables
  const envVarNames = Object.keys(env)
    .filter(
      (k) =>
        /^(ANTHROPIC_|CLAUDE_)/i.test(k) &&
        k !== 'CLAUDE_ENV_CHECK_ARGS' &&
        typeof env[k] === 'string' &&
        env[k].trim() !== ''
    )
    .sort();

  const detected = await detectRunningClaudeProcesses({ platform, execFile, ownPid });
  if (!detected) missing.push('processes');
  const processes = detected || [];

  const existingPathsCount = paths.filter((p) => p.exists === true).length;
  const existingOsCredCount = deep.osCredentials.filter((c) => c.exists === true).length;
  const residueCount = processes.length + existingPathsCount + existingOsCredCount + envVarNames.length;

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
    processes,
    paths,
    backupRecommended,
    envVarNames,
  };
}
