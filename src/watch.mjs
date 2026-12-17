import { detectProxyConfig } from './checks/proxy-split.mjs';
import { classifyRegion } from './data/anthropic-regions.mjs';
import { requestUrl } from './net/http-client.mjs';
import { maskIp as maskIpAddr } from './net/redact.mjs';
import { createStyler } from './render/ansi.mjs';
import { getMessages } from './i18n/index.mjs';

function parseTraceBody(body) {
  const fields = {};
  for (const line of String(body || '').split(/\r?\n/)) {
    const idx = line.indexOf('=');
    if (idx > 0) {
      fields[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
    }
  }
  return fields;
}

/**
 * Execute a single live probe tick against `https://claude.ai/cdn-cgi/trace`.
 * Classifies outcome against an optional baseline `{ ip, countryCode }`.
 */
export async function probeWatchTick(
  { proxyUrl = null, timeoutMs = 4000, maskIp = true, baseline = null } = {},
  deps = {}
) {
  const httpClient = deps.httpClient || requestUrl;
  const now = deps.now ? deps.now() : new Date();
  const isDateObj = now instanceof Date;
  const timestamp = isDateObj ? now.toISOString() : String(now);
  const pad2 = (n) => String(n).padStart(2, '0');
  const clock = isDateObj
    ? `${pad2(now.getHours())}:${pad2(now.getMinutes())}:${pad2(now.getSeconds())}`
    : timestamp.slice(11, 19);

  try {
    const res = await httpClient('https://claude.ai/cdn-cgi/trace', {
      method: 'GET',
      proxyUrl,
      timeoutMs,
    });
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw new Error(`HTTP ${res.statusCode}`);
    }
    const fields = parseTraceBody(res.body);
    if (!fields.ip) {
      throw new Error('Missing ip in trace response');
    }

    const rawIp = fields.ip;
    const countryCode = fields.loc ? fields.loc.toUpperCase() : null;
    const colo = fields.colo || null;
    const regionStatus = classifyRegion(countryCode);
    const displayIp = maskIp ? maskIpAddr(rawIp) : rawIp;

    let state = 'ok';
    if (regionStatus === 'unsupported') {
      state = 'leak';
    } else if (
      baseline &&
      ((baseline.countryCode && countryCode && baseline.countryCode !== countryCode) ||
        (baseline.rawIp && baseline.rawIp !== rawIp))
    ) {
      state = 'drift';
    }

    return {
      timestamp,
      clock,
      reachable: true,
      state,
      rawIp,
      ip: displayIp,
      countryCode,
      colo,
      regionStatus,
      timingMs: res.timingMs ?? null,
    };
  } catch (err) {
    return {
      timestamp,
      clock,
      reachable: false,
      state: baseline ? 'blocked' : 'error',
      rawIp: null,
      ip: null,
      countryCode: null,
      colo: null,
      regionStatus: 'unknown',
      timingMs: null,
      error: err?.message || String(err),
    };
  }
}

function formatWatchLine(tick, { lang, styler }) {
  const t = getMessages(lang).watch;
  const loc = tick.colo ? `${tick.countryCode || '?'}·${tick.colo}` : (tick.countryCode || '?');

  if (tick.state === 'ok') {
    const msStr = tick.timingMs !== null ? ` (${tick.timingMs}ms)` : '';
    return `${styler.dim(tick.clock)}  ${styler.green('● OK     ')}  ${tick.ip} (${loc})  ${styler.dim(t.ok + msStr)}`;
  }
  if (tick.state === 'drift') {
    return `${styler.dim(tick.clock)}  ${styler.yellow('▲ DRIFT  ')}  ${tick.ip} (${loc})  ${styler.yellow(t.drift)}`;
  }
  if (tick.state === 'leak') {
    return `${styler.dim(tick.clock)}  ${styler.red('✖ LEAK   ')}  ${tick.ip} (${loc})  ${styler.red(t.leak)}`;
  }
  if (tick.state === 'blocked') {
    return `${styler.dim(tick.clock)}  ${styler.cyan('■ BLOCKED')}  ---  ${styler.cyan(t.blocked)}`;
  }
  return `${styler.dim(tick.clock)}  ${styler.yellow('▲ ERROR  ')}  ---  ${styler.dim(`${t.error} (${tick.error || 'err'})`)}`;
}

/**
 * Run continuous read-only Kill Switch & egress drift monitoring loop.
 * Stops cleanly after `count` ticks (when > 0) or upon SIGINT / SIGTERM.
 */
export async function runWatchMode(options = {}, deps = {}) {
  const {
    intervalSec = 3,
    count = 0,
    timeoutMs = 4000,
    maskIp = true,
    lang = 'zh',
    noColor = Boolean(process.env.NO_COLOR),
    json = false,
  } = options;

  const log = deps.log || ((line) => console.log(line));
  const sleep = deps.sleep || ((ms) => new Promise((resolve) => setTimeout(resolve, ms)));
  const styler = createStyler(!noColor);
  const t = getMessages(lang).watch;

  const proxyConfig = await detectProxyConfig(deps);
  const proxyUrl = proxyConfig.env?.rawPrimary || proxyConfig.system?.rawUrl || null;
  const modeLabel = proxyConfig.env?.enabled
    ? 'ENV Proxy'
    : proxyConfig.system?.enabled
      ? 'System Proxy'
      : proxyConfig.tun?.active
        ? `TUN (${proxyConfig.tun.iface})`
        : 'Direct / TUN';

  if (!json) {
    log(styler.bold(t.banner));
    log(styler.dim(t.proxyHint(modeLabel)));
  }

  let stopped = false;
  const onSignal = () => {
    stopped = true;
  };
  const registerSignals = deps.registerSignals !== false;
  if (registerSignals) {
    process.on('SIGINT', onSignal);
    process.on('SIGTERM', onSignal);
  }

  let baseline = null;
  const stats = { ticks: 0, ok: 0, drifts: 0, leaks: 0, blocked: 0, errors: 0 };
  const events = [];

  try {
    while (!stopped) {
      if (count > 0 && stats.ticks >= count) break;

      const tick = await probeWatchTick(
        { proxyUrl, timeoutMs, maskIp, baseline },
        deps
      );

      if (!baseline && tick.reachable && tick.rawIp && tick.regionStatus !== 'unsupported') {
        baseline = { rawIp: tick.rawIp, countryCode: tick.countryCode };
      }

      stats.ticks += 1;
      if (tick.state === 'ok') stats.ok += 1;
      else if (tick.state === 'drift') stats.drifts += 1;
      else if (tick.state === 'leak') stats.leaks += 1;
      else if (tick.state === 'blocked') stats.blocked += 1;
      else stats.errors += 1;

      const publicTick = {
        timestamp: tick.timestamp,
        state: tick.state,
        reachable: tick.reachable,
        ip: tick.ip,
        countryCode: tick.countryCode,
        colo: tick.colo,
        regionStatus: tick.regionStatus,
        timingMs: tick.timingMs,
        ...(tick.error ? { error: tick.error } : {}),
      };
      events.push(publicTick);

      if (json) {
        log(JSON.stringify(publicTick));
      } else {
        let line = formatWatchLine(tick, { lang, styler });
        if (tick.state === 'leak' && !noColor && process.stdout?.isTTY) {
          line += '\x07';
        }
        log(line);
      }

      if (count > 0 && stats.ticks >= count) break;
      if (!stopped) {
        await sleep(intervalSec * 1000);
      }
    }
  } finally {
    if (registerSignals) {
      process.off('SIGINT', onSignal);
      process.off('SIGTERM', onSignal);
    }
  }

  if (!json) {
    log(styler.dim(t.summary(stats)));
  }

  return { stats, events };
}
