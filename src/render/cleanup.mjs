import { getMessages } from '../i18n/index.mjs';
import { createStyler } from './ansi.mjs';
import { displayWidth, padRight, truncateToWidth, wrapText } from './display-width.mjs';

const BOX_WIDTH = 74;
const INNER_WIDTH = BOX_WIDTH - 4;

/**
 * Render the `--cleanup-check` read-only deep residue audit card (74-col aligned Unicode box).
 */
export function renderCleanupReport(audit, options = {}) {
  const lang = options.lang === 'en' ? 'en' : 'zh';
  const noColor = Boolean(options.noColor || process.env.NO_COLOR);
  const s = createStyler(!noColor);
  const t = getMessages(lang).cleanup;

  const lines = [];
  const topBorder = s.gray(`╭${'─'.repeat(BOX_WIDTH - 2)}╮`);
  const midBorder = s.gray(`├${'─'.repeat(BOX_WIDTH - 2)}┤`);
  const botBorder = s.gray(`╰${'─'.repeat(BOX_WIDTH - 2)}╯`);

  const pushLine = (content = '') => {
    lines.push(`${s.gray('│')} ${padRight(truncateToWidth(content, INNER_WIDTH), INNER_WIDTH)} ${s.gray('│')}`);
  };

  lines.push(topBorder);
  const titleLeft = s.bold(s.white(t.title));
  const verRight = s.dim(`v${audit.version}`);
  const gap = Math.max(1, INNER_WIDTH - displayWidth(titleLeft) - displayWidth(verRight));
  pushLine(`${titleLeft}${' '.repeat(gap)}${verRight}`);
  pushLine(s.dim(truncateToWidth(t.subtitle, INNER_WIDTH)));
  lines.push(midBorder);

  const incomplete = lang === 'en' ? 'Incomplete checks' : '检查不完整';
  const totalCount = audit.residueCount || audit.highRiskCount || 0;
  if (audit.coverage?.complete === false) {
    pushLine(s.yellow(incomplete + ' · ' + audit.coverage.missing.join(', ')));
  } else if (audit.clean) {
    pushLine(`${s.green('●')} ${s.bold(s.green(t.statusClean))}`);
  } else {
    pushLine(`${s.yellow('▲')} ${s.bold(s.yellow(t.statusResidue(totalCount)))}`);
  }

  // 1. Live Processes & ~/.claude.json Persistent Tracking Keys (merged for compact scan)
  lines.push(midBorder);
  pushLine(s.bold(t.sections.liveAndKeys));
  if (audit.coverage?.missing.includes('processes')) {
    pushLine(s.yellow(incomplete));
  } else if (audit.processes.length === 0) {
    pushLine(`${s.green('●')} ${t.noProcess}`);
  } else {
    const procMsg = `${t.foundProcess(audit.processes.length)}: ${audit.processes.join(', ')}`;
    const wrappedProc = wrapText(procMsg, INNER_WIDTH - 2);
    wrappedProc.forEach((wLine, idx) => {
      const prefix = idx === 0 ? `${s.yellow('▲')} ` : '  ';
      pushLine(`${prefix}${wLine}`);
    });
  }
  if (audit.coverage?.missing?.includes('tracking_keys')) {
    pushLine(`${s.yellow('▲')} ${s.yellow(incomplete)} (~/.claude.json)`);
  } else if (Array.isArray(audit.claudeJsonTrackingKeys)) {
    if (audit.claudeJsonTrackingKeys.length === 0) {
      pushLine(`${s.green('●')} ${t.noTrackingKeys}`);
    } else {
      const msg = t.foundTrackingKeys(audit.claudeJsonTrackingKeys);
      wrapText(msg, INNER_WIDTH - 2).forEach((wLine, idx) => {
        pushLine(`${idx === 0 ? `${s.yellow('▲')} ` : '  '}${wLine}`);
      });
    }
  }

  // 2. Telemetry, Statsig, plaintext credentials & historical sessions (show hits & empty dirs; collapse clean rows)
  if (Array.isArray(audit.telemetryAndSessions) && audit.telemetryAndSessions.length > 0) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.telemetry));
    const hitItems = audit.telemetryAndSessions.filter((i) => i.exists !== false);
    const cleanCount = audit.telemetryAndSessions.length - hitItems.length;
    for (const item of hitItems) {
      const isUnknown = item.exists === null || item.empty === null;
      const isEmptyDir = item.exists === true && item.empty === true;
      const tag = isUnknown
        ? s.yellow('[?]')
        : isEmptyDir
          ? s.cyan(`[${t.emptyTag}]`)
          : s.yellow(`[${t.existsTag}]`);
      const countSuffix =
        item.exists && !isEmptyDir && typeof item.projectCount === 'number'
          ? (lang === 'en' ? ` (${item.projectCount} projects)` : `（${item.projectCount} 个历史项目）`)
          : '';
      pushLine(truncateToWidth(`${tag} ${item.path}${countSuffix}`, INNER_WIDTH));
    }
    if (cleanCount > 0) {
      const cleanLine = hitItems.length === 0 ? t.allTelemetryClean(cleanCount) : t.restTelemetryClean(cleanCount);
      pushLine(`${s.green('●')} ${s.dim(cleanLine)}`);
    }
  }

  // 3. OS credential store & Desktop Electron storage (show hits & unverified; collapse clean rows)
  const osCreds = Array.isArray(audit.osCredentials) ? audit.osCredentials : [];
  const desktopArr = Array.isArray(audit.desktopStorage) ? audit.desktopStorage : [];
  const desktopHits = desktopArr.filter((d) => d.exists === true && d.empty !== true && d.empty !== null);
  const desktopEmpty = desktopArr.filter((d) => d.exists === true && d.empty === true);
  const desktopUnknown = desktopArr.filter((d) => d.exists === null || d.empty === null);
  if (osCreds.length > 0 || Array.isArray(audit.desktopStorage)) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.credentials));
    if (osCreds.length > 0) {
      const hitCreds = osCreds.filter((c) => c.exists === true);
      const unknownCreds = osCreds.filter((c) => c.exists === null);
      const cleanCreds = osCreds.length - hitCreds.length - unknownCreds.length;
      for (const cred of [...hitCreds, ...unknownCreds]) {
        const tag = cred.exists === null ? s.yellow('[?]') : s.yellow(`[${t.existsTag}]`);
        const storeLabel = cred.store === 'macos_keychain'
          ? (lang === 'en' ? 'macOS Keychain' : 'macOS 钥匙串')
          : (lang === 'en' ? 'Windows Credential Manager' : 'Windows 凭据管理器');
        pushLine(truncateToWidth(`${tag} ${storeLabel}: ${cred.item}`, INNER_WIDTH));
      }
      if (hitCreds.length === 0 && unknownCreds.length === 0) {
        pushLine(`${s.green('●')} ${t.noOsCreds}`);
      } else if (cleanCreds > 0) {
        pushLine(`${s.green('●')} ${s.dim(t.restCredsClean(cleanCreds))}`);
      }
    }
    if (desktopUnknown.length > 0) {
      pushLine(`${s.yellow('[?]')} ${s.yellow(incomplete)} (${desktopUnknown.map((d) => d.name).slice(0, 3).join(', ')})`);
    }
    if (desktopHits.length > 0) {
      const msg = t.desktopStorageHit(desktopHits.map((d) => d.name));
      wrapText(msg, INNER_WIDTH - 2).forEach((wLine, idx) => {
        pushLine(`${idx === 0 ? `${s.yellow('▲')} ` : '  '}${wLine}`);
      });
    } else if (desktopEmpty.length > 0) {
      pushLine(`${s.cyan(`[${t.emptyTag}]`)} ${s.dim(desktopEmpty.map((d) => d.name).join(', '))}`);
    } else if (desktopUnknown.length === 0 && Array.isArray(audit.desktopStorage)) {
      pushLine(`${s.green('●')} ${t.noDesktopStorage}`);
    }
  }

  // 4. Top-level config & cache paths (show hits; collapse clean rows + inline backup recommendation)
  lines.push(midBorder);
  pushLine(s.bold(t.sections.paths));
  const hitPaths = audit.paths.filter((p) => p.exists !== false);
  const cleanPathCount = audit.paths.length - hitPaths.length;
  for (const item of hitPaths) {
    const tag = item.exists === null ? s.yellow('[?]') : s.yellow(`[${t.existsTag}]`);
    pushLine(truncateToWidth(`${tag} ${item.path}`, INNER_WIDTH));
  }
  if (cleanPathCount > 0) {
    const pCleanLine = hitPaths.length === 0 ? t.allPathsClean(cleanPathCount) : t.restPathsClean(cleanPathCount);
    pushLine(`${s.green('●')} ${s.dim(pCleanLine)}`);
  }
  if (audit.backupRecommended.length > 0) {
    wrapText(t.backupInline(audit.backupRecommended), INNER_WIDTH - 2).forEach((wLine, idx) => {
      pushLine(`${idx === 0 ? `${s.cyan('○')} ` : '  '}${s.cyan(wLine)}`);
    });
  }

  // 5. Env var names & persistent shell RC / Registry var names (merged section)
  lines.push(midBorder);
  pushLine(s.bold(t.sections.envVars));
  if (audit.envVarNames.length === 0) {
    pushLine(`${s.green('●')} ${t.noEnvVars}`);
  } else {
    const envJoined = audit.envVarNames.join(', ');
    const wrappedEnv = wrapText(envJoined, INNER_WIDTH - 2);
    wrappedEnv.forEach((wLine, idx) => {
      const prefix = idx === 0 ? `${s.yellow('▲')} ` : '  ';
      pushLine(`${prefix}${wLine}`);
    });
  }
  if (audit.coverage?.missing?.includes('shell_profile')) {
    pushLine(`${s.yellow('▲')} ${s.yellow(incomplete)} (shell_profile)`);
  }
  if (Array.isArray(audit.shellProfileVars) && audit.shellProfileVars.length > 0) {
    for (const item of audit.shellProfileVars) {
      const loc = item.line ? `${item.file}:${item.line}` : item.file;
      const lineText = `${loc}  ${item.name}`;
      wrapText(lineText, INNER_WIDTH - 2).forEach((wLine, idx) => {
        pushLine(`${idx === 0 ? `${s.yellow('▲')} ` : '  '}${wLine}`);
      });
    }
  }

  // 7c. Browser profile isolation & anti-detect advisory (read-only dir names only)
  const bAdv = audit.browserAdvisory;
  const hasSingleProfile = Array.isArray(bAdv?.singleProfileBrowsers) && bAdv.singleProfileBrowsers.length > 0;
  const hasAntiDetect = Array.isArray(bAdv?.antiDetectApps) && bAdv.antiDetectApps.length > 0;
  if (hasSingleProfile || hasAntiDetect) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.browserAdvisory));
    if (hasAntiDetect) {
      wrapText(t.antiDetectHint(bAdv.antiDetectApps), INNER_WIDTH - 2).forEach((wLine, idx) => {
        pushLine(`${idx === 0 ? `${s.yellow('▲')} ` : '  '}${wLine}`);
      });
    }
    if (hasSingleProfile) {
      wrapText(t.singleProfileHint(bAdv.singleProfileBrowsers), INNER_WIDTH - 2).forEach((wLine, idx) => {
        pushLine(`${idx === 0 ? `${s.cyan('○')} ` : '  '}${wLine}`);
      });
    }
  }

  // 8. Platform-specific reference commands (only when residue exists)
  if (!audit.clean && audit.coverage?.complete !== false) {
    const cmds = audit.platform === 'win32'
      ? t.refCommandsWin
      : audit.platform === 'darwin'
        ? t.refCommandsDarwin
        : t.refCommandsLinux;
    if (Array.isArray(cmds) && cmds.length > 0) {
      lines.push(midBorder);
      pushLine(s.bold(t.sections.commands));
      for (const cmd of cmds) {
        wrapText(cmd, INNER_WIDTH - 2).forEach((wLine, idx) => {
          pushLine(s.dim(`${idx === 0 ? '› ' : '  '}${wLine}`));
        });
      }
    }
  }

  // 9. Manual checklist
  lines.push(midBorder);
  pushLine(s.bold(t.sections.manual));
  for (const step of t.manualSteps) {
    const wrapped = wrapText(step, INNER_WIDTH - 2);
    wrapped.forEach((wLine, idx) => {
      const prefix = idx === 0 ? '• ' : '  ';
      pushLine(s.dim(`${prefix}${wLine}`));
    });
  }

  lines.push(midBorder);
  pushLine(s.dim(truncateToWidth(t.footer, INNER_WIDTH)));
  lines.push(botBorder);

  return lines.join('\n');
}
