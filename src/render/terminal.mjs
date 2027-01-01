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
  if (status === 'skip') return s.dim;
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
  const agentMode = Boolean(options.agentMode || report.agentMode);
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

  // Metadata refs needed for unscored network-skipped detection & compact summary
  const egress = report.checks.egress;
  const proxy = report.checks.proxy;
  const envCheck = report.checks.env;
  const envCc = envCheck?.claudeCode;
  const active = egress.active;

  // Suppress noisy "Incomplete checks: upstream route" ONLY when a healthy local gateway is the sole missing item
  // (JSON coverage.complete & --strict exit code remain 100% unchanged; gateway is surfaced in Proxy State + Notes)
  const rawMissing = Array.isArray(report.coverage?.missing) ? report.coverage.missing : [];
  const hasHealthyLocalGw = Boolean(
    envCc?.baseUrlKind === 'local_gateway' && envCc?.localGatewayReachable !== false
  );
  const onlyHealthyLocalGwUpstream = Boolean(
    rawMissing.length === 1 &&
      rawMissing[0] === 'upstream' &&
      hasHealthyLocalGw
  );
  const visibleMissing = onlyHealthyLocalGwUpstream ? [] : rawMissing;
  const visibleIncomplete = report.coverage?.complete === false && !onlyHealthyLocalGwUpstream;

  // Score Summary: never display a misleading numeric score when zero network checks ran
  const noNetworkProbe = Boolean(
    report.offline || egress.activeSource === 'unverified' || report.scored === false || report.score === null
  );
  const isUnscoredGrade = Boolean(
    report.grade === 'unscored' || (noNetworkProbe && report.grade === 'low_risk')
  );
  const unscoredBar = Boolean(report.scored === false || report.score === null || isUnscoredGrade);
  const barGrade = (isUnscoredGrade || (visibleIncomplete && report.grade === 'low_risk')) ? 'medium_risk' : report.grade;
  const gColor = isUnscoredGrade ? s.yellow : gradeColor(barGrade, s);
  const scoreStr = unscoredBar
    ? s.dim(s.bold(' -- / 100'))
    : gColor(s.bold(`${padLeft(String(report.score), 3)} / 100`));
  const barStr = unscoredBar
    ? s.gray('░'.repeat(16))
    : buildProgressBar(report.score, s, barGrade);
  const deductedCount = (report.findings || []).filter((f) => (f.deduction || 0) > 0).length;
  const incompleteLabel = report.offline
    ? (isUnscoredGrade ? t.coverage.offline_unscored : t.coverage.offline)
    : (isUnscoredGrade ? t.coverage.unscored : t.coverage.incomplete);
  let gradeLabel = t.grades[report.grade] || report.grade;
  const cap = report.scoreCap && typeof report.scoreCap.value === 'number' ? report.scoreCap : null;
  if (report.grade === 'low_risk' && cap?.reason === 'unverified') {
    gradeLabel =
      lang === 'en'
        ? `Low Risk (capped ${cap.value})`
        : `低风险（未全检封顶 ${cap.value}）`;
  } else if (report.grade === 'medium_risk' && (cap?.reason === 'relay_vps' || cap?.reason === 'vpn')) {
    gradeLabel =
      lang === 'en'
        ? `Medium Risk (capped ${cap.value})`
        : `中风险（高危出口封顶 ${cap.value}）`;
  } else if (report.grade === 'medium_risk' && deductedCount > 0) {
    gradeLabel =
      lang === 'en'
        ? `Medium Risk (${deductedCount} ${deductedCount === 1 ? 'issue' : 'issues'})`
        : `中风险（${deductedCount} 项扣分）`;
  } else if (report.grade === 'high_risk' && deductedCount > 0) {
    gradeLabel =
      lang === 'en'
        ? `High Risk (${deductedCount} ${deductedCount === 1 ? 'issue' : 'issues'})`
        : `高风险（${deductedCount} 项扣分）`;
  }
  const verdictLabel = isUnscoredGrade || (visibleIncomplete && report.grade === 'low_risk')
    ? incompleteLabel
    : gradeLabel;
  const verdictStr = gColor(s.bold(verdictLabel));
  pushLine(truncateToWidth(`${s.bold(t.scoreLabel)}: ${scoreStr}  ${barStr}  ${verdictStr}`, INNER_WIDTH));

  // Urgent TL;DR line only on high_risk (medium_risk already states exact deduction count in score bar)
  if (report.grade === 'high_risk') {
    pushLine(s.red(truncateToWidth(t.coverage.verdict_high, INNER_WIDTH)));
  }

  let activeDesc = t.labels.offlineTag;
  if (!report.offline) {
    if (active?.ok) {
      const asnStr = active.asn ? `${active.asn} ` : '';
      const asnType = t.asnTypes[active.asnProfile?.type || 'unknown'];
      const srcLabel = t.egressSources[egress.activeSource] || egress.activeSource;
      const locTag = active.colo ? `${active.countryCode || '?'}·${active.colo}` : (active.countryCode || '?');
      const reference = active.evidence === 'reference' ? t.coverage.reference + ' · ' : '';
      activeDesc = `${reference}${active.ip} (${locTag}) · ${asnStr}${asnType} · ${srcLabel}`;
    } else {
      activeDesc = egress.activeSource === 'unverified' ? t.coverage.skipped : t.labels.lookupFailed;
    }
  }
  pushLine(
    `${s.dim(t.labels.activePath + ':')} ${truncateToWidth(activeDesc, INNER_WIDTH - displayWidth(t.labels.activePath) - 2)}`
  );

  const compactUrl = (u) => (u ? String(u).replace(/^http:\/\//i, '') : '');
  const offShort = lang === 'en' ? 'OFF' : '关';
  const onShort = lang === 'en' ? 'ON' : '开';
  const sysTag = proxy.config.system.enabled
    ? (compactUrl(proxy.config.system.url) || 'PAC')
    : offShort;
  const envTag = proxy.config.env.enabled
    ? (compactUrl(proxy.config.env.primary) || onShort)
    : offShort;
  const tunOn = Boolean(egress.activeSource === 'tun_proxy' || proxy.tunActive);
  const tunPart = tunOn ? ` | TUN=${onShort}` : '';
  let gwPart = '';
  if (envCc?.baseUrlKind === 'local_gateway' && envCc?.activeBaseUrl) {
    const gwHost = compactUrl(envCc.activeBaseUrl);
    const gwState =
      envCc.localGatewayReachable === true
        ? (lang === 'en' ? ' (up)' : ' (监听中)')
        : envCc.localGatewayReachable === false
          ? (lang === 'en' ? ' (down)' : ' (未监听)')
          : '';
    gwPart = lang === 'en' ? ` · Local GW ${gwHost}${gwState}` : ` · 本地网关 ${gwHost}${gwState}`;
  }
  const proxyLine = `${t.labels.proxyMode}: OS=${sysTag} | ENV=${envTag}${tunPart}${gwPart}`;
  pushLine(s.dim(truncateToWidth(proxyLine, INNER_WIDTH)));

  // Actionable guidance when no proxy/TUN allowed probing, OR when unverified coverage cap actively lowered score
  if ((report.mode === 'proxy' || report.mode === 'tun') && !active?.ok) {
    const hintKey = report.mode === 'tun' && !tunOn
      ? 'hint_tun_missing'
      : tunOn
        ? (agentMode ? 'hint_agent_tun' : 'hint_tun')
        : (agentMode ? 'hint_agent_no_proxy' : 'hint_no_proxy');
    const hintText = t.coverage[hintKey] || t.coverage.proxy;
    const hintLines = wrapText(hintText, INNER_WIDTH - 2);
    for (let i = 0; i < hintLines.length; i++) {
      pushLine(s.cyan(`${i === 0 ? '▸ ' : '  '}${hintLines[i]}`));
    }
  } else if (cap?.reason === 'unverified' && !noNetworkProbe && !visibleIncomplete) {
    const capHintKey = onlyHealthyLocalGwUpstream
      ? (report.mode === 'proxy' || report.mode === 'tun'
          ? (agentMode ? 'cap_unverified_agent_proxy_upstream' : 'cap_unverified_proxy_upstream')
          : 'cap_unverified_upstream')
      : (report.mode === 'proxy' || report.mode === 'tun'
          ? (agentMode ? 'cap_unverified_agent_proxy' : 'cap_unverified_proxy')
          : 'cap_unverified_generic');
    const capHintLines = wrapText(t.coverage[capHintKey] || t.coverage.cap_unverified_generic, INNER_WIDTH - 2);
    for (let i = 0; i < capHintLines.length; i++) {
      pushLine(s.cyan(`${i === 0 ? '▸ ' : '  '}${capHintLines[i]}`));
    }
  } else if (onlyHealthyLocalGwUpstream && !noNetworkProbe && report.grade !== 'high_risk') {
    const detail = `${t.coverage.missing}: ${t.coverage.upstream}`;
    for (const line of wrapText(detail, INNER_WIDTH)) pushLine(s.dim(line));
  }
  if (visibleIncomplete) {
    if (noNetworkProbe) {
      const localNames = visibleMissing.filter((k) => k === 'settings' || k === 'residue').map((k) => t.coverage[k] || k);
      if (!isUnscoredGrade) {
        const base = report.offline ? t.coverage.offline : t.coverage.unscored;
        const text = localNames.length > 0
          ? `${base} · ${t.coverage.missing}: ${localNames.join(lang === 'en' ? ', ' : '、')}`
          : base;
        const wrapped = wrapText(text, INNER_WIDTH - 2);
        for (let i = 0; i < wrapped.length; i++) {
          pushLine(s.yellow(`${i === 0 ? `${statusGlyph('warn')} ` : '  '}${wrapped[i]}`));
        }
      } else if (localNames.length > 0) {
        const detail = `${t.coverage.missing}: ${localNames.join(lang === 'en' ? ', ' : '、')}`;
        for (const line of wrapText(detail, INNER_WIDTH)) pushLine(s.dim(line));
      }
    } else {
      const names = visibleMissing.map((key) => t.coverage[key] || key);
      if (report.grade !== 'low_risk') {
        const prefix = `${statusGlyph('warn')} `;
        const text = names.length > 0
          ? `${t.coverage.incomplete} · ${t.coverage.missing}: ${names.join(lang === 'en' ? ', ' : '、')}`
          : t.coverage.incomplete;
        const wrapped = wrapText(text, INNER_WIDTH - 2);
        for (let i = 0; i < wrapped.length; i++) {
          pushLine(s.yellow(`${i === 0 ? prefix : '  '}${wrapped[i]}`));
        }
      } else if (names.length > 0) {
        const detail = `${t.coverage.missing}: ${names.join(lang === 'en' ? ', ' : '、')}`;
        for (const line of wrapText(detail, INNER_WIDTH)) pushLine(s.dim(line));
      }
    }
  }

  lines.push(midBorder);

  // 6-item Check Breakdown
  pushLine(s.bold(t.sections.checks));

  // 1. Egress (show inline deduction when deducted)
  let egressVal = t.labels.offlineTag;
  if (!report.offline) {
    if (active?.ok) {
      const asnPart = active.asn ? `${active.asn} ` : '';
      const egressDed = (report.findings || [])
        .filter((f) => f.category === 'egress' && (f.deduction || 0) > 0)
        .reduce((sum, f) => sum + f.deduction, 0);
      const dedTag = egressDed > 0 ? ` (-${egressDed})` : '';
      egressVal = `${active.countryCode || '?'} · ${asnPart}${t.asnTypes[active.asnProfile?.type || 'unknown']}${dedTag}`;
    } else {
      egressVal = egress.activeSource === 'unverified' ? t.coverage.skipped : t.labels.lookupFailed;
    }
  }
  pushLine(formatRow({ status: egress.status, label: t.labels.egress, value: egressVal, s, t }));

  // 2. IPv6
  const ipv6 = report.checks.ipv6;
  let ipv6Status = ipv6.status;
  let ipv6Val = t.labels.offlineTag;
  if (!report.offline) {
    if (ipv6.skipped) {
      ipv6Status = 'skip';
      ipv6Val = agentMode ? t.labels.ipv6AgentSkipped : t.labels.ipv6ProxySkipped;
    } else if (ipv6.reachable) {
      ipv6Val = `${ipv6.ip} (${ipv6.countryCode || '?'})`;
    } else if (ipv6.code === 'ipv6_local_enabled') {
      ipv6Val = t.labels.ipv6LocalOn;
    } else {
      ipv6Val = ipv6.code === 'ipv6_unverified' ? t.coverage.missing : t.labels.unreachable;
    }
  }
  pushLine(formatRow({ status: ipv6Status, label: t.labels.ipv6, value: ipv6Val, s, t }));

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
        : proxy.status === 'info'
          ? 'info'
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
                  : proxy.code === 'pac_ignored_by_cli'
                    ? 'proxy_pac_ignored_by_cli'
                    : 'proxy_env_missing_tun_masked'
      ]?.title || proxy.code;
  } else if (proxy.loopbackMissing) {
    proxyWarnTitle = t.findings.proxy_missing_localhost_bypass.title;
  } else if (proxy.envConflicts?.length > 0) {
    proxyWarnTitle = t.findings.proxy_env_var_conflict.title;
  } else if (proxy.missingTunWarning) {
    proxyWarnTitle = t.findings.tun_not_active.title;
  }

  const proxySummary = effectiveProxyStatus === 'info'
    ? t.coverage.skipped
    : effectiveProxyStatus === 'pass'
      ? (proxy.code === 'unverified' ? t.coverage.skipped : proxyOkText)
      : proxyWarnTitle;
  pushLine(formatRow({ status: effectiveProxyStatus, label: t.labels.proxy, value: proxySummary, s, t }));

  // 4. Domains & DNS (surfaces healthy aux domain checks cleanly when space allows)
  const dns = report.checks.dns;
  let dnsVal = t.labels.offlineTag;
  if (!report.offline) {
    const primaryEps = (dns.endpoints || []).filter(
      (ep) => !ep.isAux && (ep.host === 'claude.ai' || ep.host === 'api.anthropic.com')
    );
    const auxEps = (dns.endpoints || []).filter((ep) => ep.isAux);
    const epTexts = primaryEps.map((ep) => {
      const shortHost = ep.host === 'api.anthropic.com' ? 'api' : 'claude.ai';
      if (ep.hasHijack) return `${shortHost}:hijack`;
      if (!ep.reachable) return `${shortHost}:err`;
      return `${shortHost} ${ep.timingMs ?? '?'}ms`;
    });
    dnsVal = epTexts.join(' · ') || t.coverage.skipped;
    if (dns.leakStatus === 'leak_unsupported') dnsVal += ` ${t.labels.dnsLeakTag}`;
    else if (dns.auxIssues?.length > 0) dnsVal += ` ${t.labels.auxSplitTag}`;
    else if (dns.leakStatus === 'domestic_resolver' || dns.leakStatus === 'leak_mismatch') dnsVal += ` ${t.labels.domesticDnsTag}`;
    else if (dns.hasFakeIp) dnsVal += ' (Fake-IP)';
    else if (
      primaryEps.length > 0 &&
      primaryEps.every((ep) => ep.reachable && !ep.hasHijack) &&
      auxEps.length > 0 &&
      auxEps.every((ep) => ep.reachable && !ep.hasHijack)
    ) {
      const candidate = `${dnsVal} · ${t.labels.auxOkTag}`;
      if (displayWidth(candidate) <= 40) dnsVal = candidate;
    }
  }
  pushLine(formatRow({ status: dns.status, label: t.labels.dns, value: dnsVal, s, t }));

  // 5. Local Env & Clock (healthy local gateway stays PASS; UTC clock OK surfaced when probed)
  let envVisualStatus = envCheck.status;
  if (envVisualStatus !== 'warn' && envVisualStatus !== 'fail') {
    const hasEnvNotice = Boolean(
      envCheck.timezoneMismatch ||
        envCc?.baseUrlKind === 'remote_gateway' ||
        (envCc?.cloudProviderOverride && envCc.cloudProviderOverride.length > 0)
    );
    envVisualStatus = hasEnvNotice ? 'info' : 'pass';
  }
  let envVal = `${envCheck.localTimezone} (${envCheck.localLocale})`;
  if (envCheck.clockSkewWarning && typeof envCheck.clockSkewSec === 'number') {
    const sign = envCheck.clockSkewSec >= 0 ? '+' : '-';
    const absSec = Math.abs(envCheck.clockSkewSec);
    envVal =
      lang === 'en'
        ? `${envCheck.localTimezone} (clock ${sign}${absSec}s)`
        : `${envCheck.localTimezone} (时钟偏差 ${sign}${absSec}秒)`;
  } else if (typeof envCheck.clockSkewSec === 'number') {
    envVal = `${envCheck.localTimezone} · ${t.labels.clockOk}`;
  }
  pushLine(formatRow({ status: envVisualStatus, label: t.labels.env, value: envVal, s, t }));

  // 6. Account & device fingerprint residue:
  // Multi-surface unisolated host residue (-10) renders as WARN; light traces stay calm INFO
  const residueCheck = report.checks.residue;
  if (residueCheck) {
    const heavyResidue = (report.findings || []).some(
      (f) => f.id === 'local_account_residue_heavy' && (f.deduction || 0) > 0
    );
    const residueUnverified = !residueCheck.hasResidue && residueCheck.coverage?.complete === false;
    const residueVisualStatus = residueUnverified ? 'warn' : !residueCheck.hasResidue ? 'pass' : heavyResidue ? 'warn' : 'info';
    const residueVal = residueUnverified
      ? t.labels.residueUnverified
      : !residueCheck.hasResidue
        ? t.labels.residueClean
        : heavyResidue
          ? t.labels.residueHeavy(residueCheck.highRiskCount)
          : t.labels.residueActive(residueCheck.highRiskCount);
    pushLine(
      formatRow({
        status: residueVisualStatus,
        label: t.labels.residue,
        value: residueVal,
        s,
        t,
      })
    );
  }

  // Findings split into Actionable (deducted / fail) vs Advisory (0-deduction notes) with breathing space
  if (report.findings.length > 0) {
    lines.push(midBorder);

    const sevRank = { fail: 0, warn: 1, info: 2, pass: 3 };
    const sortedFindings = [...report.findings].sort((a, b) => {
      const ra = sevRank[a.severity] ?? 9;
      const rb = sevRank[b.severity] ?? 9;
      if (ra !== rb) return ra - rb;
      return (b.deduction || 0) - (a.deduction || 0);
    });

    const actionableFindings = sortedFindings.filter((f) => (f.deduction || 0) > 0 || f.severity === 'fail');
    const advisoryFindings = sortedFindings.filter((f) => !((f.deduction || 0) > 0 || f.severity === 'fail'));

    const renderFindingList = (list, forceInfoGlyph) => {
      for (const f of list) {
        const copy = t.findings[f.id];
        if (!copy) continue;

        const visualSev = forceInfoGlyph ? 'info' : f.severity;
        const colFn = statusColor(visualSev, s);
        const glyph = colFn(statusGlyph(visualSev));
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
    };

    if (actionableFindings.length > 0) {
      pushLine(s.bold(t.sections.actionableFindings));
      renderFindingList(actionableFindings, false);
    }
    if (actionableFindings.length > 0 && advisoryFindings.length > 0) {
      pushLine('');
    }
    if (advisoryFindings.length > 0) {
      pushLine(s.bold(t.sections.advisoryFindings));
      renderFindingList(advisoryFindings, true);
    }
  }

  // Context-gated Reality Check: show only when timezone differs or a fail-level risk exists
  const hasFail = report.findings.some((f) => f.severity === 'fail');
  if (report.checks.env.timezoneMismatch || hasFail) {
    lines.push(midBorder);
    pushLine(s.bold(t.sections.mythNote));
    for (const wLine of wrapText(t.antiMythSummary, INNER_WIDTH)) {
      pushLine(s.dim(wLine));
    }
  }

  // Footer
  lines.push(midBorder);
  pushLine(s.dim(truncateToWidth(agentMode ? t.agentFooter : t.footer, INNER_WIDTH)));
  lines.push(botBorder);

  return lines.join('\n');
}
