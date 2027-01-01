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
    let driftKind = null;
    let fromCountry = null;
    if (regionStatus === 'unsupported') {
      state = 'leak';
    } else if (baseline && baseline.countryCode && countryCode && baseline.countryCode !== countryCode) {
      state = 'drift';
      driftKind = 'country';
      fromCountry = baseline.countryCode;
    } else if (baseline && baseline.rawIp && baseline.rawIp !== rawIp) {
      state = 'drift';
      driftKind = 'ip';
    }

    return {
      timestamp,
      clock,
      reachable: true,
      state,
      driftKind,
      fromCountry,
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
    const wakeTag = tick.wakeCheck ? ` ${styler.cyan('[wake]')}` : '';
    return `${styler.dim(tick.clock)}  ${styler.green('● OK     ')}  ${tick.ip} (${loc})  ${styler.dim(t.ok + msStr)}${wakeTag}`;
  }
  if (tick.state === 'drift') {
    if (tick.driftKind === 'country') {
      const jumpMsg = typeof t.jump === 'function' ? t.jump(tick.fromCountry, tick.countryCode) : t.drift;
      return `${styler.dim(tick.clock)}  ${styler.red('✖ JUMP   ')}  ${tick.ip} (${loc})  ${styler.red(jumpMsg)}`;
    }
    const ipMsg = t.driftIp || t.drift;
    return `${styler.dim(tick.clock)}  ${styler.yellow('▲ DRIFT  ')}  ${tick.ip} (${loc})  ${styler.yellow(ipMsg)}`;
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
    tun = false,
    agentMode = false,
    intervalSec = 3,
    count = 0,
    timeoutMs = 4000,
    maskIp: requestedMaskIp = true,
    lang = 'zh',
    noColor = Boolean(process.env.NO_COLOR),
    json = false,
  } = options;

  if (agentMode && full) throw new Error('--full is blocked in --agent mode');
  if (options.offline) throw new Error('--watch conflicts with --offline');
  if (tun && full) throw new Error('--tun conflicts with --full');
  const maskIp = agentMode ? true : requestedMaskIp;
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
      : tun && tunActive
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

  const getNowMs = deps.nowMs || (() => Date.now());
  let baseline = null;
  let wakeBurstRemaining = 0;
  const stats = {
    ticks: 0,
    ok: 0,
    drifts: 0,
    countryDrifts: 0,
    ipDrifts: 0,
    wakeEvents: 0,
    leaks: 0,
    errors: 0,
    proxy_down: 0,
    timeout: 0,
    http_error: 0,
    unknown: 0,
  };
  const MAX_CONTINUOUS_EVENTS = 500;
  const events = [];

  try {
    while (!stopped) {
      if (count > 0 && stats.ticks >= count) break;

      const isWakeCheck = wakeBurstRemaining > 0;
      if (wakeBurstRemaining > 0) wakeBurstRemaining -= 1;

      // Refresh OS proxy and TUN route between ticks. Default watch requires explicit proxy; --tun enables active full-default TUN; --full allows direct.
      if (!envPinnedProxy && stats.ticks > 0) {
        const refreshed = await detectProxyConfig(deps);
        activeProxyUrl = refreshed.system?.rawUrl || null;
        tunActive = Boolean(refreshed.tun?.active);
      }

      const tick = await probeWatchTick(
        { full, allowTunDirect: Boolean(tun && !full && !activeProxyUrl && tunActive), proxyUrl: activeProxyUrl, timeoutMs, maskIp, baseline },
        deps
      );
      if (isWakeCheck) tick.wakeCheck = true;

      if (!baseline && tick.reachable && tick.rawIp && tick.regionStatus !== 'unsupported') {
        baseline = { rawIp: tick.rawIp, countryCode: tick.countryCode };
      }

      stats.ticks += 1;
      if (tick.state === 'ok') stats.ok += 1;
      else if (tick.state === 'drift') {
        stats.drifts += 1;
        if (tick.driftKind === 'country') stats.countryDrifts += 1;
        else stats.ipDrifts += 1;
      } else if (tick.state === 'leak') stats.leaks += 1;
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
        ...(tick.driftKind ? { driftKind: tick.driftKind } : {}),
        ...(tick.fromCountry ? { fromCountry: tick.fromCountry } : {}),
        ...(isWakeCheck ? { wakeCheck: true } : {}),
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
        const alertBell = tick.state === 'leak' || (tick.state === 'drift' && tick.driftKind === 'country');
        if (alertBell && !noColor && process.stdout?.isTTY) {
          line += '\x07';
        }
        log(line);
      }

      if (count > 0 && stats.ticks >= count) break;
      if (!stopped) {
        const waitMs = wakeBurstRemaining > 0 ? 1000 : intervalSec * 1000;
        const beforeSleepMs = getNowMs();
        await sleep(waitMs);
        const elapsedMs = getNowMs() - beforeSleepMs;
        if (!stopped && elapsedMs > waitMs * 2.5 + 2000) {
          stats.wakeEvents += 1;
          wakeBurstRemaining = 2;
          if (!json) {
            const wakeNow = deps.now ? deps.now() : new Date();
            const pad2 = (n) => String(n).padStart(2, '0');
            const wClock = wakeNow instanceof Date
              ? `${pad2(wakeNow.getHours())}:${pad2(wakeNow.getMinutes())}:${pad2(wakeNow.getSeconds())}`
              : String(wakeNow).slice(11, 19);
            const wakeMsg = typeof t.wakeBurst === 'function'
              ? t.wakeBurst(Math.round(elapsedMs / 1000))
              : 'System wake detected; probing immediately';
            log(`${styler.dim(wClock)}  ${styler.yellow('⚡ WAKE  ')}  ${styler.yellow(wakeMsg)}`);
          }
        }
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
