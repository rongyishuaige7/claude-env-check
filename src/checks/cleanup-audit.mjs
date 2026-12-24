import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { execFile as execFileCb } from 'node:child_process';
import { createRequire } from 'node:module';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFileCb);
const require = createRequire(import.meta.url);
const pkg = require('../../package.json');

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
 * Audit local Claude Code / Desktop residue paths and ANTHROPIC_* / CLAUDE_* env var names.
 * 100% READ-ONLY: checks paths and nonempty environment variables. No file contents are read.
 */
export async function runCleanupAudit(deps = {}) {
  const platform = deps.platform || process.platform;
  const homeDir = deps.homeDir || os.homedir();
  const env = deps.env || process.env;
  const accessFn = deps.access || fs.access;
  const readdirFn = deps.readdir || fs.readdir;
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

  const paths = await Promise.all(
    candidatePaths.map(async (item) => ({
      category: item.category,
      path: formatDisplayPath(item.fullPath, homeDir),
      exists: await pathExists(item.fullPath, accessFn),
    }))
  );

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
    backupTargets.map(p => pathExists(p, accessFn))
  );
  if (paths.some(p => p.exists === null)) missing.push('paths');
  if (backupChecks.includes(null)) missing.push('backups');
  const backupRecommended = backupTargets.filter((p, i) => backupChecks[i]).map(p => formatDisplayPath(p, homeDir));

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

  const existingPathsCount = paths.filter((p) => p.exists).length;
  const residueCount = processes.length + existingPathsCount + envVarNames.length;

  return {
    version: pkg.version,
    timestamp: new Date().toISOString(),
    platform,
    coverage: { complete: !missing.length, missing, skipped: [] },
    clean: residueCount === 0 && !missing.length,
    residueCount,
    processes,
    paths,
    backupRecommended,
    envVarNames,
  };
}
