import { getMessages } from '../i18n/index.mjs';
import { createStyler } from './ansi.mjs';
import { displayWidth, padRight, truncateToWidth, wrapText } from './display-width.mjs';

const BOX_WIDTH = 74;
const INNER_WIDTH = BOX_WIDTH - 4;

/**
 * Render the `--cleanup-check` read-only residue audit card (74-col aligned Unicode box).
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
    lines.push(`${s.gray('│')} ${padRight(content, INNER_WIDTH)} ${s.gray('│')}`);
  };

  lines.push(topBorder);
  const titleLeft = s.bold(s.white(t.title));
  const verRight = s.dim(`v${audit.version}`);
  const gap = Math.max(1, INNER_WIDTH - displayWidth(titleLeft) - displayWidth(verRight));
  pushLine(`${titleLeft}${' '.repeat(gap)}${verRight}`);
  pushLine(s.dim(truncateToWidth(t.subtitle, INNER_WIDTH)));
  lines.push(midBorder);

  const incomplete = lang === 'en' ? 'Incomplete checks' : '检查不完整';
  if (audit.coverage?.complete === false) {
    pushLine(s.yellow(incomplete + ' · ' + audit.coverage.missing.join(', ')));
  } else if (audit.clean) {
    pushLine(`${s.green('●')} ${s.bold(s.green(t.statusClean))}`);
  } else {
    pushLine(`${s.yellow('▲')} ${s.bold(s.yellow(t.statusResidue(audit.residueCount)))}`);
  }

  lines.push(midBorder);
  pushLine(s.bold(t.sections.processes));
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

  lines.push(midBorder);
  pushLine(s.bold(t.sections.paths));
  for (const item of audit.paths) {
    const tag = item.exists === null ? s.yellow('[?]') : item.exists ? s.yellow(`[${t.existsTag}]`) : s.green(`[${t.cleanTag}]`);
    const row = `${tag} ${item.path}`;
    pushLine(truncateToWidth(row, INNER_WIDTH));
  }

  if (audit.backupRecommended.length > 0) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.backup));
    for (const p of audit.backupRecommended) {
      pushLine(`${s.cyan('○')} ${truncateToWidth(p, INNER_WIDTH - 2)}`);
    }
  }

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
