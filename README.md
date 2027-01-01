# claude-env-check

[English](./README.en.md) | 简体中文

[![npm version](https://img.shields.io/npm/v/claude-env-check)](https://www.npmjs.com/package/claude-env-check)
[![CI](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml/badge.svg)](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml)
[![License: SCNC-1.0](https://img.shields.io/badge/License-SCNC--1.0-red.svg)](./LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-brightgreen.svg)](#核心特性)

**claude-env-check**检查Claude网页版、桌面端和Claude Code可能使用的网络路径与本地配置。无需登录，不修改代理、防火墙或Claude配置。

> `v0.4.0`起默认采用零直连安全代理策略。通过`npx`运行时请确认已拉取`>= 0.4.0`版本，需要严格离线或禁止直连时可先运行`--offline`。

## 先选检测范围

| 模式 | 检测范围 |
| --- | --- |
| 默认`proxy` | 仅通过终端或系统显式代理探测出口地区、ASN与站点连通性；无显式代理时**自动跳过联网防裸连**（即使检测到TUN路由也不会擅自直发无代理请求，JSON输出`scored: false, score: null`，终端显示`-- / 100`）；代理失效或仅有PAC也不会回退直连。 |
| `--tun` | 显式授权经全默认路由TUN透明代理（完整默认路由或`0/1 + 128/1`成对分流，不接受仅`198.18.0.0/15`局部Fake-IP路由）探测出口、ASN与连通性，所有非IPv6请求强制固定IPv4并跳过直连对比/IPv6/本地DNS；`--watch --tun`同样生效。 |
| `--offline` | 只读本地配置、路由和网卡状态。不发探测请求，也不连接本地网关。不能与`--watch`、`--tun`或`--full`合用。 |
| `--full` | 额外允许绕过显式代理探测直连IPv4、IPv6裸连，使用本地DNS解析目标域名并查询递归解析器。**可能暴露真实公网IP和DNS出口。**为防自动化脚本或AI Agent误触发直连泄露，非交互终端（无TTY）下默认硬拦截并返回退出码2（仅CI等自动化显式设置`CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY=1`时放行）。 |
| `--agent` | AI Agent/自动化只读安全模式（也可设`CLAUDE_ENV_CHECK_AGENT=1`）。硬拦截`--full`与`--show-ip`（直接返回退出码2，优先级高于一切环境变量）、强制IP脱敏、从帮助与输出中移除所有`--full`引导，并在JSON附带`agentMode`与防旁路指引；配合[SKILL.md](./SKILL.md)使用。 |

默认模式会跳过直连、IPv6外网探测和目标域名的本地DNS检查。代理地址使用域名时，连接这个代理本身可能需要本地解析。实际流量还受系统路由、代理分流规则和上游服务影响。

## 快速开始

下载脚本、克隆仓库和使用npx都会产生独立的网络请求。需要完全离线时，请用已经保存在本地的文件。

**macOS和Linux**可直接运行[Bash单文件脚本](./check.sh)，在线检查需要curl。

```bash
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --offline
```

**Windows**可使用[PowerShell脚本](./check.ps1)，支持Windows PowerShell 5.1和PowerShell 7。在线检查建议保留系统的`curl.exe`。通过`CLAUDE_ENV_CHECK_ARGS`传参时，脚本读取后会自动清空该环境变量避免污染后续运行（如需保留可设`CLAUDE_ENV_CHECK_KEEP_ARGS=1`）。

```powershell
$script = Invoke-RestMethod https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1
& ([scriptblock]::Create($script)) --offline
```

如果你已开启系统代理或终端显式代理，直接运行默认命令即可检测真实出口、ASN与连通性；如果使用Clash / Surge / Mihomo等**全局TUN透明代理**且未设显式代理，请显式加`--tun`；如需额外排查IPv6裸连与Fake-IP/DNS泄露，可加`--full`：

```bash
# macOS / Linux（默认显式代理 / --tun 全局TUN模式 / --full 深度排查）
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --tun
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --full
```

```powershell
# Windows PowerShell（默认显式代理 / --tun 全局TUN模式 / --full 深度排查）
irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--tun"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--full"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

**Node.js 20及以上版本**可直接通过`npx`或源码运行，无需安装额外依赖：

```bash
npx -y claude-env-check@latest --offline
```

如需从源码离线运行：

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
node bin/claude-env-check.mjs --offline
```

从要检查的项目目录运行，才能包含该目录下的`.claude`配置。以下示例假设当前目录已有脚本。三端使用相同的常用参数。

```bash
bash check.sh
bash check.sh --full
bash check.sh --json --strict
bash check.sh --watch --interval 5 --count 6
bash check.sh --cleanup-check
```

## 核心特性

- **出口、全域名与时钟检查**会分别请求`claude.ai`和`api.anthropic.com`的`/cdn-cgi/trace`，仅在两边均返回有效IP与可识别地区时比较出口，同时零额外请求校验本机UTC时钟偏差（超过±120秒预警）。主域名可达时会继续抽检`assets-proxy.anthropic.com`、`console.anthropic.com`、`claude.com`等附属域（`--full`且主域全走Fake-IP时额外提示`checkout.stripe.com`是否绕过代理）。站点首页返回403能说明链路可达，429、451和5xx会标记异常。
- **代理和DNS检查**会比对系统代理、终端变量、8个Anthropic/Claude域名的`NO_PROXY`绕过、回环地址例外，以及仅开系统PAC而无终端代理/TUN时的CLI裸连风险（`pac_ignored_by_cli`）。分别记录两个主域名的Fake-IP结果，并在Fake-IP场景下提醒关闭浏览器自带安全DNS (DoH)。收到`198.18.0.0/15`地址无法证明TUN接管全部流量，也不能排除递归DNS异常。
- **Claude Code配置检查**按用户配置、用户本地配置、当前目录配置、当前目录本地配置的顺序检查`.claude/settings.json`和`.claude/settings.local.json`。检查代理冲突、TLS校验、认证变量和云平台开关。配置文件里的代理只参与比对。在线模式对回环网关只做TCP握手，端口可达无法验证网关上游。
- **账号与设备指纹残留检测（主检第6项 + `--cleanup-check` 深度清场审计）**全程100%只读，绝不输出任何密钥/UUID/邮箱或环境变量值，也不触发macOS钥匙串密码弹窗。三端均采用深度感知解析仅提取`~/.claude.json`顶层持久追踪主键名（忽略嵌套字段与转义字符），自动排查遥测/Statsig/历史会话/备份目录、明文凭据文件、macOS钥匙串/Windows凭据管理器元数据、Claude Desktop新旧Electron存储库、Shell RC/Windows注册表持久化变量名，以及仅凭目录名判断的浏览器单Profile与反检测浏览器提示。空目录仅作`[空目录]`参考提示，不计入有效残留也不触发扣分；目录不可读或钥匙串/凭据命令异常时输出`null`并标记`coverage.complete: false`。单面轻度残留保持0扣分中性提示；若宿主机命中≥5项且跨≥3类多维痕迹（`local_account_residue_heavy`）则扣10分提醒隔离风险，运行`--cleanup-check`可查看完整清单、建议备份项与对应平台的安全清场参考命令（仅展示，不自动删文件）。

## 如何读报告

先看`scored`、`coverage`与`scoreCap`，再结合分数和风险项判断。未联网检测时输出`scored: false`、`score: null`（无本地扣分时`grade: "unscored"`）；已联网时`score`是基于已观察结果的0–100经验分，`grade`是风险等级：命中常见中转/共享机房或商业VPN时扣35分并封顶60；默认模式跳过IPv6/DNS、配置了上游不可见的本地网关或存在其他未核验项时上限封顶85（仅`--full`全项核验干净才可达100）。两者都无法预测账号是否会被封禁。地区表和网络归属分类可能过时，服务可用性以官方公告为准。

下面摘自[模拟场景](./test/scenarios.json)中网页出口仅有第三方参考的结果。因存在未核验项，得分被封顶在85，且`--strict`会返回1。

```json
{
  "mode": "proxy",
  "score": 85,
  "grade": "low_risk",
  "scoreCap": { "value": 85, "reason": "unverified" },
  "coverage": {
    "complete": false,
    "missing": ["web_trace"],
    "skipped": ["direct", "ipv6", "local_dns"]
  },
  "checks": {
    "egress": {
      "active": { "evidence": "reference" },
      "webApiSplit": { "code": "unavailable" }
    }
  }
}
```

- `coverage.complete`表示本次模式所需的关键证据是否齐全。`missing`列出缺失证据，`skipped`列出主动跳过的项目。默认模式即使完整，也没有验证直连路径。
- `checks.egress.active.evidence`中的`verified`表示网页目标返回了有效Trace，`reference`表示仅有第三方参考，`unavailable`或空值表示没有可用出口证据。`webApiSplit.code`为`unavailable`时不能推断两个出口一致。
- `--watch`按轮探测网页Trace，并监测系统休眠唤醒（时间跳变后立即执行2次1秒间隔快速复检，JSON标记`wakeCheck: true`）。`ok`表示本轮正常，`drift`区分跨地区跳变（`driftKind: "country"`，终端红色`✖ JUMP`）与同区IP变更（`driftKind: "ip"`，黄色`▲ DRIFT`），`leak`表示观测到不支持地区。`proxy_down`、`timeout`、`http_error`和`unknown`分别表示代理不可用、超时、HTTP异常和无法判定。请求失败无法证明断网保护生效。`--watch --full`允许在没有显式代理时直连。

## CLI参数

| 参数 | 作用 |
| --- | --- |
| `--offline`、`--tun`、`--full` | 分别选择离线、显式授权经全默认路由TUN探测，或允许直连的完整模式，三者互斥；`--full`在非交互TTY下默认返回2拦截（自动化CI需显式设`CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY=1`） |
| `--agent` | AI Agent安全只读模式（或设`CLAUDE_ENV_CHECK_AGENT=1`）：硬拦截`--full`/`--show-ip`（退出码2）、强制脱敏并移除所有直连引导，详见[SKILL.md](./SKILL.md) |
| `--watch`、`--interval <秒>`、`--count <次数>` | 默认间隔3秒，范围1–60秒。次数范围0–10000，默认0表示持续到手动停止 |
| `--cleanup-check`、`--residue` | 只做本地残留审计，不能与`--watch`合用 |
| `--strict` | 常规体检发现高风险、失败项或关键证据不全时返回1。离线体检缺少网络证据。监测遇到`leak`或探测异常时返回1，仅漂移不会。残留审计发现残留或检查不完整时返回1 |
| `--json` | 常规体检和审计输出JSON对象，监测每轮输出一行JSON |
| `--timeout <毫秒>` | 探测超时范围500–60000，常规默认5000，监测默认4000。整轮耗时还取决于系统命令和探测数量 |
| `--show-ip`、`--mask-ip` | 显示完整探测IP或恢复默认遮罩 |
| `--en`、`--zh`、`--lang <zh\|en>` | 切换语言，默认简体中文 |
| `--no-color`、`--help`、`--version` | 关闭颜色、查看帮助或查看版本 |

## 数据与隐私

体检会读取设置文件全文并检查认证字段是否非空，不把Claude密钥作为探测凭据或写进报告。连接需要认证的代理时会使用其代理凭据。报告会隐藏URL中的账号密码和路径，仍可能含代理主机、端口、网络归属和时区。分享前请检查内容。

在线检查可能访问`ipwho.is`、`ipinfo.io`、`ipapi.co`、`api.ipquery.io`、`api.ipapi.is`或`cloudflare.com`查询归属、风险或参考出口。查询服务可能收到被查的出口IP。完整模式还可能访问`api6.ip.sb`和`api6.ipify.org`，查询`whoami.ds.akahelp.net`的TXT记录，并向归属服务查询递归解析器IP。输出遮罩只影响报告展示。

## 开发与验证

[检测策略](./docs/probe-policy.md)说明探测边界。[规则文件](./src/data/rules.json)保存地区、ASN、DNS和评分规则。修改规则或[src/i18n](./src/i18n)中的共享文案后，重新生成两个单文件脚本并验证。

```bash
npm run generate
npm run check:rules
npm test
```

[旧版报告截图](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-report.png)和[旧版演示](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-flow.gif)仅作界面参考。

---

## License

本项目采用 **Strong Copyleft + No Claude License, Version 1.0 (`SCNC-1.0` / `LicenseRef-SCNC-1.0`)** 许可（强著佐权源码可用协议，非 OSI 开源协议）。详见 [LICENSE](./LICENSE)。

免折腾本地隔离工作台参考：[YIClaude (https://yiclaude.cc)](https://yiclaude.cc)
