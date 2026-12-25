import { getMessages } from '../i18n/index.mjs';
import { createStyler } from './ansi.mjs';
import {
  displayWidth,
  padLeft,
  padRight,
  truncateToWidth,
  wrapText,
} from './display-width.mjs';

const BOX_WIDTH = 74;
const INNER_WIDTH = BOX_WIDTH - 4; // `│ ` + content + ` │`

function statusColor(status, s) {
  if (status === 'pass') return s.green;
  if (status === 'warn') return s.yellow;
  if (status === 'fail') return s.red;
  return s.cyan;
}

function statusGlyph(status) {
  if (status === 'pass') return '●';
  if (status === 'warn') return '▲';
  if (status === 'fail') return '✖';
  return '○';
}

function gradeColor(grade, s) {
  if (grade === 'low_risk') return s.green;
  if (grade === 'medium_risk') return s.yellow;
  return s.red;
}

function buildProgressBar(score, s, grade) {
  const total = 16;
  const filled = Math.round((score / 100) * total);
  const empty = Math.max(0, total - filled);
  const colorFn = gradeColor(grade, s);
  return `${colorFn('█'.repeat(filled))}${s.gray('░'.repeat(empty))}`;
}

function formatRow({ status, label, value, s, t }) {
  const colFn = statusColor(status, s);
  const glyph = colFn(statusGlyph(status));
  const badge = colFn(padRight(t.statusBadge[status] || status.toUpperCase(), 4));
  const labelText = padRight(label, 20);
  const prefix = `${glyph} ${badge}  ${labelText}  `;
  const maxValueW = INNER_WIDTH - displayWidth(prefix);
  const safeValue = truncateToWidth(value, maxValueW);
  return `${prefix}${safeValue}`;
}

/**
 * Render the report card for terminal output (74-col aligned Unicode box).
 * @param {any} report
 * @param {{ lang?: 'zh' | 'en', noColor?: boolean }} [options]
 */
export function renderTerminalReport(report, options = {}) {
  const lang = options.lang === 'en' ? 'en' : 'zh';
  const noColor = Boolean(options.noColor || process.env.NO_COLOR);
  const s = createStyler(!noColor);
  const t = getMessages(lang);

  const lines = [];
  const topBorder = s.gray(`╭${'─'.repeat(BOX_WIDTH - 2)}╮`);
  const midBorder = s.gray(`├${'─'.repeat(BOX_WIDTH - 2)}┤`);
  const botBorder = s.gray(`╰${'─'.repeat(BOX_WIDTH - 2)}╯`);

  const pushLine = (content = '') => {
    const padded = padRight(content, INNER_WIDTH);
    lines.push(`${s.gray('│')} ${padded} ${s.gray('│')}`);
  };

  // Header
  lines.push(topBorder);
  const titleLeft = s.bold(s.white(t.title));
  const verRight = s.dim(`v${report.version}`);
  const headerGap = Math.max(1, INNER_WIDTH - displayWidth(titleLeft) - displayWidth(verRight));
  pushLine(`${titleLeft}${' '.repeat(headerGap)}${verRight}`);
  pushLine(s.dim(truncateToWidth(t.subtitle, INNER_WIDTH)));
  lines.push(midBorder);

  // Score Summary
  const gColor = gradeColor(report.grade, s);
  const scoreStr = gColor(s.bold(`${padLeft(String(report.score), 3)} / 100`));
  const barStr = buildProgressBar(report.score, s, report.grade);
  const verdictStr = gColor(s.bold(t.grades[report.grade] || report.grade));
  const incomplete = report.coverage?.complete === false;
  const label = report.offline ? t.coverage.offline : t.coverage.incomplete;
  if (incomplete && report.grade === 'low_risk') {
    pushLine(s.yellow(label + ' · ' + report.score + ' / 100'));
  } else {
    pushLine(truncateToWidth(`${s.bold(t.scoreLabel)}: ${scoreStr}  ${barStr}  ${verdictStr}`, INNER_WIDTH));
    if (incomplete) pushLine(s.yellow(label));
  }
  if (incomplete && !report.offline) {
    const names = report.coverage.missing.map(key => t.coverage[key] || key);
    const detail = t.coverage.missing + ' · ' + names.join(lang === 'en' ? ', ' : '、');
    for (const line of wrapText(detail, INNER_WIDTH)) pushLine(s.yellow(line));
  }
  if (report.mode === 'proxy') pushLine(s.dim(t.coverage.proxy));
  // Metadata summary lines
  const egress = report.checks.egress;
  const proxy = report.checks.proxy;
  const active = egress.active;

  let activeDesc = t.labels.offlineTag;
  if (!report.offline) {
    if (active?.ok) {
      const asnType = t.asnTypes[active.asnProfile?.type || 'unknown'];
      const srcLabel = t.egressSources[egress.activeSource] || egress.activeSource;
      const locTag = active.colo ? `${active.countryCode || '?'}·${active.colo}` : (active.countryCode || '?');
      const reference = active.evidence === 'reference' ? t.coverage.reference + ' · ' : '';
      activeDesc = `${reference}${active.ip} (${locTag}) · ${asnType} · ${srcLabel}`;
    } else {
      activeDesc = egress.activeSource === 'unverified' ? t.coverage.skipped : t.labels.lookupFailed;
    }
  }
  pushLine(
    `${s.dim(t.labels.activePath + ':')} ${truncateToWidth(activeDesc, INNER_WIDTH - displayWidth(t.labels.activePath) - 2)}`
  );

  const sysTag = proxy.config.system.enabled
    ? `${t.labels.on} (${proxy.config.system.url || 'PAC'})`
    : t.labels.off;
  const envTag = proxy.config.env.enabled
    ? `${t.labels.on} (${proxy.config.env.primary})`
    : t.labels.off;
  const tunSuffix =
    egress.activeSource === 'tun_proxy' || proxy.tunActive ? ` (${t.egressSources.tun_proxy})` : '';
  const proxyLine = `${t.labels.proxyMode}: OS=${sysTag} | ENV=${envTag}${tunSuffix}`;
  pushLine(s.dim(truncateToWidth(proxyLine, INNER_WIDTH)));

  lines.push(midBorder);

  // 5-item Check Breakdown
  pushLine(s.bold(t.sections.checks));

  // 1. Egress
  let egressVal = t.labels.offlineTag;
  if (!report.offline) {
    if (active?.ok) {
      const asnPart = active.asn ? `${active.asn} ` : '';
      egressVal = `${active.countryCode || '?'} · ${asnPart}${t.asnTypes[active.asnProfile?.type || 'unknown']}`;
    } else {
      egressVal = egress.activeSource === 'unverified' ? t.coverage.skipped : t.labels.lookupFailed;
    }
  }
  pushLine(formatRow({ status: egress.status, label: t.labels.egress, value: egressVal, s, t }));

  // 2. IPv6
  const ipv6 = report.checks.ipv6;
  let ipv6Val = t.labels.offlineTag;
  if (!report.offline) {
    if (ipv6.skipped) ipv6Val = t.coverage.skipped;
    else if (ipv6.reachable) {
      ipv6Val = `${ipv6.ip} (${ipv6.countryCode || '?'})`;
    } else if (ipv6.code === 'ipv6_local_enabled') {
      ipv6Val = t.labels.ipv6LocalOn;
    } else {
      ipv6Val = ipv6.code === 'ipv6_unverified' ? t.coverage.missing : t.labels.unreachable;
    }
  }
  pushLine(formatRow({ status: ipv6.status, label: t.labels.ipv6, value: ipv6Val, s, t }));

  // 3. Proxy split (includes Web vs API split, TUN, localhost bypass, env conflicts)
  const webApiSplit = egress.webApiSplit;
  const hasProxySubWarn = Boolean(
    proxy.missingTunWarning || proxy.loopbackMissing || (proxy.envConflicts && proxy.envConflicts.length > 0)
  );
  const effectiveProxyStatus =
    webApiSplit?.status === 'fail' || proxy.status === 'fail'
      ? 'fail'
      : webApiSplit?.status === 'warn' || proxy.status === 'warn' || hasProxySubWarn
        ? 'warn'
        : 'pass';
  const proxyOkText =
    egress.activeSource === 'tun_proxy' || proxy.tunActive ? t.labels.tunActive : `${t.labels.proxyMode} OK`;

  let proxyWarnTitle = null;
  if (egress.systemProxyFailed) proxyWarnTitle = t.findings.proxy_system_unreachable.title;
  else if (webApiSplit?.code === 'region_split') {
    proxyWarnTitle = t.findings.anthropic_web_api_region_split.title;
  } else if (webApiSplit?.code === 'ip_split') {
    proxyWarnTitle = t.findings.anthropic_web_api_ip_split.title;
  } else if (proxy.status === 'fail' || proxy.status === 'warn') {
    proxyWarnTitle =
      t.findings[
        proxy.code === 'no_proxy_bypass'
          ? 'no_proxy_bypass'
          : proxy.code === 'system_on_env_empty_split'
            ? 'proxy_split_system_vs_terminal'
            : proxy.code === 'env_proxy_unreachable'
              ? 'proxy_env_unreachable'
              : proxy.code === 'system_env_region_mismatch'
                ? 'proxy_system_env_mismatch'
                : proxy.code === 'env_on_system_off_direct_unsupported'
                  ? 'proxy_env_only_browser_risk'
                  : 'proxy_env_missing_tun_masked'
      ]?.title || proxy.code;
  } else if (proxy.loopbackMissing) {
    proxyWarnTitle = t.findings.proxy_missing_localhost_bypass.title;
  } else if (proxy.envConflicts?.length > 0) {
    proxyWarnTitle = t.findings.proxy_env_var_conflict.title;
  } else if (proxy.missingTunWarning) {
    proxyWarnTitle = t.findings.tun_not_active.title;
  }

  const proxySummary = effectiveProxyStatus === 'pass'
    ? (proxy.code === 'unverified' ? t.coverage.skipped : proxyOkText) : proxyWarnTitle;
  pushLine(formatRow({ status: effectiveProxyStatus, label: t.labels.proxy, value: proxySummary, s, t }));

  // 4. DNS & Connectivity
  const dns = report.checks.dns;
  let dnsVal = t.labels.offlineTag;
  if (!report.offline) {
    const epTexts = (dns.endpoints || []).map((ep) => {
      const shortHost = ep.host === 'api.anthropic.com' ? 'api' : 'claude.ai';
      if (ep.hasHijack) return `${shortHost}:hijack`;
      if (!ep.reachable) return `${shortHost}:err`;
      return `${shortHost}:${ep.timingMs ?? '?'}ms`;
    });
    dnsVal = epTexts.join(' · ') || t.coverage.skipped;
    if (dns.hasFakeIp) dnsVal += ' (Fake-IP)';
    if (dns.leakStatus === 'leak_unsupported') dnsVal += ` ${t.labels.dnsLeakTag}`;
  }
  pushLine(formatRow({ status: dns.status, label: t.labels.dns, value: dnsVal, s, t }));

  // 5. Env consistency
  const envCheck = report.checks.env;
  const envVal = `${envCheck.localTimezone} (${envCheck.localLocale})`;
  pushLine(formatRow({ status: envCheck.status, label: t.labels.env, value: envVal, s, t }));

  // Findings & Fixes
  if (report.findings.length > 0) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.findings));

    for (const f of report.findings) {
      const copy = t.findings[f.id];
      if (!copy) continue;

      const colFn = statusColor(f.severity, s);
      const glyph = colFn(statusGlyph(f.severity));
      const dedStr = f.deduction > 0 ? s.dim(` (-${f.deduction})`) : '';
      const titleLine = `${glyph} ${s.bold(copy.title)}${dedStr}`;
      pushLine(truncateToWidth(titleLine, INNER_WIDTH));

      const detailStr = typeof copy.detail === 'function' ? copy.detail(f.meta || {}, report.platform) : copy.detail;
      if (detailStr) {
        for (const wLine of wrapText(detailStr, INNER_WIDTH - 2)) {
          pushLine(`  ${s.dim(wLine)}`);
        }
      }
      const fixStr = typeof copy.fix === 'function' ? copy.fix(f.meta || {}, report.platform) : copy.fix;
      if (fixStr) {
        const wrappedFix = wrapText(fixStr, INNER_WIDTH - 4);
        wrappedFix.forEach((fLine, idx) => {
          const prefix = idx === 0 ? '  ▸ ' : '    ';
          pushLine(s.cyan(`${prefix}${fLine}`));
        });
      }
    }
  }

  // Anti-myth objective reminder only when timezone differs or any warn/fail exists
  const hasWarnOrFail = report.findings.some((f) => f.severity === 'warn' || f.severity === 'fail');
  if (report.checks.env.timezoneMismatch || hasWarnOrFail) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.mythNote));
    for (const wLine of wrapText(t.antiMythSummary, INNER_WIDTH)) {
      pushLine(s.dim(wLine));
    }
  }

  // Footer
  lines.push(midBorder);
  pushLine(s.dim(truncateToWidth(t.footer, INNER_WIDTH)));
  lines.push(botBorder);

  return lines.join('\n');
}
