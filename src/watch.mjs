import { detectProxyConfig } from './checks/proxy-split.mjs';
import { classifyRegion } from './data/anthropic-regions.mjs';
import { requestUrl } from './net/http-client.mjs';
import { maskIp as maskIpAddr } from './net/redact.mjs';
import { createStyler } from './render/ansi.mjs';
import { getMessages } from './i18n/index.mjs';

import { parseCloudflareTrace } from './checks/egress-ip.mjs';

export async function probeWatchTick(
  { full = false, allowTunDirect = false, proxyUrl = null, timeoutMs = 4000, maskIp = true, baseline = null } = {},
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

  let failure = 'unknown';
  try {
    if (!proxyUrl && !full && !allowTunDirect) {
      failure = 'proxy_down';
      throw new Error('No explicit proxy');
    }
    const res = await httpClient('https://claude.ai/cdn-cgi/trace', {
      method: 'GET',
      proxyUrl,
      family: proxyUrl ? undefined : 4,
      timeoutMs,
    });
    if (res.statusCode < 200 || res.statusCode >= 300) {
      failure = 'http_error';
      throw new Error('HTTP ' + res.statusCode);
    }
    const trace = parseCloudflareTrace(res.body);
    const regionStatus = classifyRegion(trace?.countryCode);
    if (regionStatus === 'unknown') throw new Error('Invalid trace');
    const { ip: rawIp, countryCode, colo } = trace;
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
    const message = [err?.code, err?.message].join(' ');
    if (/timeout|timedout/i.test(message)) failure = 'timeout';
    else if (proxyUrl && /ECONNREFUSED|proxy CONNECT failed|SOCKS5.*failed/i.test(message)) failure = 'proxy_down';
    return {
      timestamp,
      clock,
      reachable: false,
      state: failure,
      rawIp: null,
      ip: null,
      countryCode: null,
      colo: null,
      regionStatus: 'unknown',
      timingMs: null,
      error: failure === 'http_error' && /^HTTP \d{3}$/.test(err.message) ? err.message : failure,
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
  const detail = tick.state === 'http_error' ? ' ' + tick.error : '';
  return [styler.dim(tick.clock), styler.yellow(tick.state.toUpperCase()), t[tick.state] + detail].join('  ');
}

/**
 * Monitor Web egress changes and request failures without inferring firewall behavior.
 * Stops cleanly after `count` ticks (when > 0) or upon SIGINT / SIGTERM.
 */
export async function runWatchMode(options = {}, deps = {}) {
  const {
    full = false,
    intervalSec = 3,
    count = 0,
    timeoutMs = 4000,
    maskIp = true,
    lang = 'zh',
    noColor = Boolean(process.env.NO_COLOR),
    json = false,
  } = options;

  if (options.offline) throw new Error('--watch conflicts with --offline');
  const log = deps.log || ((line) => console.log(line));
  const styler = createStyler(!noColor);
  const t = getMessages(lang).watch;

  const initialProxyConfig = await detectProxyConfig(deps);
  const envPinnedProxy = initialProxyConfig.env?.rawPrimary || null;
  let activeProxyUrl = envPinnedProxy || initialProxyConfig.system?.rawUrl || null;
  let tunActive = Boolean(initialProxyConfig.tun?.active);
  const modeLabel = initialProxyConfig.env?.enabled
    ? 'ENV Proxy'
    : activeProxyUrl
      ? 'System Proxy'
      : tunActive
        ? `TUN (${initialProxyConfig.tun.iface})`
        : !full
          ? t.proxy_down
          : 'Direct / TUN';

  if (!json) {
    log(styler.bold(t.banner));
    log(styler.dim(t.proxyHint(modeLabel)));
  }

  let stopped = false;
  let cancelSleep = null;
  const sleep =
    deps.sleep ||
    ((ms) =>
      new Promise((resolve) => {
        if (stopped) {
          resolve();
          return;
        }
        const timer = setTimeout(() => {
          cancelSleep = null;
          resolve();
        }, ms);
        cancelSleep = () => {
          clearTimeout(timer);
          cancelSleep = null;
          resolve();
        };
      }));
  const onSignal = () => {
    stopped = true;
    if (cancelSleep) cancelSleep();
  };
  const registerSignals = deps.registerSignals !== false;
  if (registerSignals) {
    process.on('SIGINT', onSignal);
    process.on('SIGTERM', onSignal);
  }

  let baseline = null;
  const stats = { ticks: 0, ok: 0, drifts: 0, leaks: 0, errors: 0, proxy_down: 0, timeout: 0, http_error: 0, unknown: 0 };
  const MAX_CONTINUOUS_EVENTS = 500;
  const events = [];

  try {
    while (!stopped) {
      if (count > 0 && stats.ticks >= count) break;

      // Refresh OS proxy and TUN route between ticks. Without explicit proxy or active TUN, only --full probes direct.
      if (!envPinnedProxy && stats.ticks > 0) {
        const refreshed = await detectProxyConfig(deps);
        activeProxyUrl = refreshed.system?.rawUrl || null;
        tunActive = Boolean(refreshed.tun?.active);
      }

      const tick = await probeWatchTick(
        { full, allowTunDirect: !activeProxyUrl && tunActive, proxyUrl: activeProxyUrl, timeoutMs, maskIp, baseline },
        deps
      );

      if (!baseline && tick.reachable && tick.rawIp && tick.regionStatus !== 'unsupported') {
        baseline = { rawIp: tick.rawIp, countryCode: tick.countryCode };
      }

      stats.ticks += 1;
      if (tick.state === 'ok') stats.ok += 1;
      else if (tick.state === 'drift') stats.drifts += 1;
      else if (tick.state === 'leak') stats.leaks += 1;
      else {
        stats.errors += 1;
        stats[tick.state] += 1;
      }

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
      if (count > 0 || events.length < MAX_CONTINUOUS_EVENTS) {
        events.push(publicTick);
      } else {
        events.shift();
        events.push(publicTick);
      }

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
