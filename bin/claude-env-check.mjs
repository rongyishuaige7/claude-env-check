#!/usr/bin/env node
import { createRequire } from 'node:module';
import { runEnvCheck, runWatchMode, runCleanupAudit, renderCleanupReport } from '../src/index.mjs';
import { failsStrict } from '../src/scoring.mjs';
import { renderTerminalReport } from '../src/render/terminal.mjs';

const require = createRequire(import.meta.url);
const pkg = require('../package.json');

function printHelp(lang = 'zh') {
  if (lang === 'en') {
    console.log(`claude-env-check v${pkg.version}
Read-only environment & network health check for Claude Web, Desktop & Claude Code.

Usage:
  claude-env-check [options]

Options:
  --en             English output (default: Simplified Chinese)
  --zh             Simplified Chinese output
  --lang <zh|en>   Set output language
  --json           Output machine-readable JSON report
  --no-color       Disable ANSI colors
  --show-ip        Show full unmasked IP addresses (IPs are masked by default)
  --mask-ip        Mask IP addresses (default behavior, kept for compatibility)
  --tun            Allow IPv4 probes via active full-default TUN (skips IPv6/local DNS)
  --full           Allow direct IPv4/IPv6 and DNS (default: explicit proxy only)
  --offline        Run local-only checks without external network requests
  --strict         Exit 1 on high risk, failed or incomplete checks
  --timeout <ms>   Probe timeout in milliseconds (default: 5000)
  --watch          Continuously monitor egress and connectivity
  --interval <sec> Polling interval in seconds for --watch (1-60, default: 3)
  --count <n>      Stop --watch after N probes (default: 0 = unlimited)
  --cleanup-check  Audit local Claude Code/Desktop residue & env var names (read-only)
  -v, --version    Show version
  -h, --help       Show help`);
    return;
  }

  console.log(`claude-env-check v${pkg.version}
Claude 网页版 / 桌面端 / Claude Code 本地网络与环境防封体检工具（全程只读）

用法:
  claude-env-check [选项]

选项:
  --en             切换为英文报告（默认：简体中文）
  --zh             切换为简体中文报告
  --lang <zh|en>   指定输出语言
  --json           输出 JSON 格式体检数据
  --no-color       关闭终端 ANSI 彩色输出
  --show-ip        显示完整公网 IP 明文（默认已自动遮罩）
  --mask-ip        对输出中的 IP 进行部分遮罩（默认已开启）
  --tun            授权经活动默认 TUN 路由发起 IPv4 探测（仍跳过 IPv6/本地 DNS）
  --full           允许直连和本地DNS，可能暴露真实IP（默认仅显式代理）
  --offline        离线模式（仅检查本地代理配置与环境变量，不联网）
  --strict         高风险、检测失败或关键证据不足时返回1
  --timeout <ms>   单次探测超时毫秒数（默认: 5000）
  --watch          实时监测连接状态与出口漂移
  --interval <sec> --watch 检测间隔秒数（1-60，默认: 3）
  --count <n>      --watch 探测指定次数后自动退出（默认: 0 不限次数）
  --cleanup-check  换号前本地残留只读审计（仅检测路径与变量名，不输出变量值）
  -v, --version    显示版本号
  -h, --help       显示帮助信息`);
}

function parseArgs(argv) {
  const opts = {
    lang: 'zh',
    json: false,
    noColor: Boolean(process.env.NO_COLOR),
    maskIp: true,
    offline: false,
    tun: false,
    full: false,
    strict: false,
    timeoutMs: 5000,
    timeoutExplicit: false,
    watch: false,
    intervalSec: 3,
    count: 0,
    cleanupCheck: false,
    help: false,
    version: false,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--en') opts.lang = 'en';
    else if (arg === '--zh') opts.lang = 'zh';
    else if (arg === '--lang') {
      const next = argv[++i];
      if (next !== 'zh' && next !== 'en') {
        throw new Error(`Invalid --lang value: ${next || '(missing)'}`);
      }
      opts.lang = next;
    } else if (arg === '--json') opts.json = true;
    else if (arg === '--no-color') opts.noColor = true;
    else if (arg === '--mask-ip') opts.maskIp = true;
    else if (arg === '--show-ip' || arg === '--full-ip') opts.maskIp = false;
    else if (arg === '--tun') opts.tun = true;
    else if (arg === '--full') opts.full = true;
    else if (arg === '--offline') opts.offline = true;
    else if (arg === '--strict') opts.strict = true;
    else if (arg === '--watch') opts.watch = true;
    else if (arg === '--cleanup-check' || arg === '--residue') opts.cleanupCheck = true;
    else if (arg === '--interval') {
      const raw = argv[++i];
      const sec = Number(raw);
      if (!Number.isInteger(sec) || sec < 1 || sec > 60) {
        throw new Error(`Invalid --interval value (must be integer 1-60 sec): ${raw}`);
      }
      opts.intervalSec = sec;
    } else if (arg === '--count') {
      const raw = argv[++i];
      const n = Number(raw);
      if (!Number.isInteger(n) || n < 0 || n > 10000) {
        throw new Error(`Invalid --count value (must be 0-10000): ${raw}`);
      }
      opts.count = n;
    } else if (arg === '--timeout') {
      const raw = argv[++i];
      const ms = Number(raw);
      if (!Number.isFinite(ms) || ms < 500 || ms > 60000) {
        throw new Error(`Invalid --timeout value (must be 500-60000 ms): ${raw}`);
      }
      opts.timeoutMs = ms;
      opts.timeoutExplicit = true;
    } else if (arg === '-h' || arg === '--help') opts.help = true;
    else if (arg === '-v' || arg === '--version') opts.version = true;
    else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }

  if (opts.offline && (opts.watch || opts.full || opts.tun)) {
    throw new Error('--offline conflicts with --watch, --full, and --tun');
  }
  if (opts.tun && opts.full) {
    throw new Error('--tun conflicts with --full');
  }
  if (opts.watch && opts.cleanupCheck) {
    throw new Error('--watch and --cleanup-check cannot be combined');
  }

  return opts;
}

async function main() {
  const major = Number(process.versions.node.split('.')[0]);
  if (!Number.isFinite(major) || major < 20) {
    console.error(`Node.js >= 20 is required (current: ${process.version}).`);
    process.exit(1);
  }

  let opts;
  try {
    opts = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`Argument error: ${err.message}`);
    process.exit(1);
  }

  if (opts.version) {
    console.log(pkg.version);
    return;
  }

  if (opts.help) {
    printHelp(opts.lang);
    return;
  }

  if (opts.cleanupCheck) {
    const audit = await runCleanupAudit();
    if (opts.json) {
      console.log(JSON.stringify(audit, null, 2));
    } else {
      console.log(
        renderCleanupReport(audit, {
          lang: opts.lang,
          noColor: opts.noColor,
        })
      );
    }
    if (opts.strict && !audit.clean) {
      process.exitCode = 1;
    }
    return;
  }

  if (opts.full && !opts.json) {
    console.error(opts.lang === 'en' ? 'Direct probes may expose your real IP.' : '完整模式可能暴露真实IP。');
  } else if (opts.tun && !opts.json) {
    console.error(
      opts.lang === 'en'
        ? 'TUN mode sends IPv4 probes without an explicit proxy; ensure TUN remains active.'
        : 'TUN 模式将经系统默认 TUN 路由发起 IPv4 探测（无显式代理），请确认 TUN 保持开启。'
    );
  }
  if (opts.watch) {

    const res = await runWatchMode({
      full: opts.full,
      tun: opts.tun,
      intervalSec: opts.intervalSec,
      count: opts.count,
      timeoutMs: opts.timeoutExplicit ? opts.timeoutMs : Math.min(opts.timeoutMs, 4000),
      maskIp: opts.maskIp,
      lang: opts.lang,
      noColor: opts.noColor,
      json: opts.json,
    });
    if (opts.strict && (res.stats.leaks > 0 || res.stats.errors > 0)) {
      process.exitCode = 1;
    }
    return;
  }

  const showProgress = !opts.json && !opts.offline && Boolean(process.stderr.isTTY);
  if (showProgress) {
    const msg = opts.lang === 'en'
      ? 'Checking egress, proxies & Anthropic connectivity...'
      : '正在检测出口、代理与 Anthropic 连通性...';
    process.stderr.write(opts.noColor ? msg : `\x1b[2m${msg}\x1b[0m`);
  }
  let report;
  try {
    report = await runEnvCheck({
      full: opts.full,
      tun: opts.tun,
      offline: opts.offline,
      maskIp: opts.maskIp,
      timeoutMs: opts.timeoutMs,
    });
  } finally {
    if (showProgress) {
      process.stderr.write(opts.noColor ? `\r${' '.repeat(60)}\r` : '\r\x1b[K');
    }
  }

  if (opts.json) {
    console.log(JSON.stringify(report, null, 2));
  } else {
    console.log(
      renderTerminalReport(report, {
        lang: opts.lang,
        noColor: opts.noColor,
      })
    );
  }

  if (opts.strict && failsStrict(report)) process.exitCode = 1;
}

main().catch((err) => {
  console.error(`Fatal error: ${err?.message || err}`);
  process.exit(1);
});
