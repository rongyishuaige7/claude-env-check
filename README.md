# claude-env-check

[English](./README.en.md) | 简体中文

[![npm version](https://img.shields.io/npm/v/claude-env-check)](https://www.npmjs.com/package/claude-env-check)
[![CI](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml/badge.svg)](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml)
[![License: SCNC-1.0](https://img.shields.io/badge/License-SCNC--1.0-red.svg)](./LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-brightgreen.svg)](#核心特性)

轻量、零依赖、全程只读的 **Claude 网页版 / 桌面端 / Claude Code** 本地网络与环境防封体检 CLI。一键生成高可读性的终端体检报告卡（0–100 健康分、红/黄/绿分项状态、雷区原因与可执行修复命令）。

![claude-env-check 终端体检报告](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-report.png)

![claude-env-check 体检与断网监控演示](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-flow.gif)

---

## 核心特性

- **零外部依赖**：基于 Node.js 20+ 原生模块（`node:net` / `node:tls` / `node:http` / `node:https`）实现，支持直连、`HTTP CONNECT` 代理与 `SOCKS5` 代理；同时提供 `check.sh` 与 `check.ps1` 单文件原生脚本，无需安装 Node.js 即可运行。
- **五维只读体检（v0.3.2）**：
  1. **真实 Anthropic 出口追踪与 ASN 细分**：优先直采 `claude.ai/cdn-cgi/trace` 与 `api.anthropic.com/cdn-cgi/trace` 验证规则分流下的真实出口，自动识别 Cloudflare WARP 并细分住宅宽带、消费级蜂窝网络、骨干转接网络（如 GTT/Cogent）、商业 VPN 与常见中转机房 VPS。
  2. **IPv6 裸连与本地网卡防回退**：强制直连探测 IPv6（`family: 6`），揪出“IPv4 走了代理但 IPv6 裸连直出”的双栈泄露；即使探测超时，也会布尔检测本地网卡是否仍启用全局 IPv6（如国内运营商前缀），防止切换网络或断开 TUN 时回退泄露。
  3. **TUN 路由验证、代理分流与 OAuth 回环检查**：交叉比对系统代理、终端环境变量（含大小写与 `HTTPS_PROXY` / `ALL_PROXY` 端口冲突）及 `claude.ai` vs `api.anthropic.com` 出口；通过本地路由表检测真实 TUN 虚拟网卡，并在绕过列表缺少 `localhost` / `127.0.0.1` 时提醒（避免 Claude Code OAuth 登录回调挂起）。
  4. **真实 DNS 解析出口泄露检测**：读取系统 DNS 并探测 `whoami.ds.akahelp.net` TXT 记录识别真实递归解析出口，自动区分“国内 DNS 真实泄露”与“Fake-IP（`198.18.0.0/15`）已接管的底层 DNS”，并检测 TLS 校验异常与往返延迟。
  5. **Claude Code 本地配置检查、本地网关探测与客观防封说明**：同时覆盖用户级与项目级 `.claude/settings.json` / `settings.local.json`，对指向回环网关（如 `cc-switch`）的 `ANTHROPIC_BASE_URL` 做只读 TCP 端口存活探测，提醒 `NODE_TLS_REJECT_UNAUTHORIZED=0`、同时存在 `ANTHROPIC_API_KEY` 与 `ANTHROPIC_AUTH_TOKEN` 冲突及云平台托管开关；明确反驳伪玄学（不需要改电脑时间或“养号”，且不要使用指纹浏览器或把 Cookie / Org ID 发给任何第三方站点）。
- **实时断网监测（`--watch`）**：持续监控断网保护（Kill Switch）状态、节点出口 IP 漂移与地区泄露，支持自定义轮询间隔与探测次数。
- **换号前只读残留审计（`--cleanup-check`）**：100% 只读检查运行中的 Claude 进程、Claude Code / Desktop 本地缓存目录、个人配置备份清单及残余环境变量名（绝不读取密钥值或修改文件），并给出钥匙串/凭据管理器与浏览器隔离手动清单。
- **100% 隐私与只读承诺**：不改任何系统文件，不读取 Cookie、OAuth Token、API Key、邮箱、浏览器历史或硬件序列号；代理 URL 凭据自动脱敏为 `***@`，公网 IP 默认遮罩。

---

## 快速开始

### 方式一：零安装 · 一条命令即跑即走（推荐，无需 Node.js）

单文件原生脚本直接完成全部五维检测、0–100 评分与终端报告卡渲染，不留缓存、不改系统设置（点击链接即可逐行审计源码）：

**macOS / Linux：**

```bash
# 一键体检（默认简体中文彩色报告卡，自动遮罩公网 IP）
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash

# 切换英文 / 显示完整 IP 明文 / 换号前只读残留审计 / 实时断网监控
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --show-ip
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --cleanup-check
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --watch --interval 5 --count 6
```

**Windows PowerShell：**

```powershell
# 一键体检（默认自动遮罩 IP）
irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex

# 切换英文 / 换号前只读残留审计 / 实时监控
$env:CLAUDE_ENV_CHECK_ARGS="--en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--cleanup-check"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--watch --interval 5 --count 6"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

### 方式二：Node.js 20+ 开发者模式（支持完整 `--json` 集成）

```bash
# 直接通过 npm 一键运行（-y 自动确认，默认自动遮罩 IP）
npx -y claude-env-check

# 实时断网保护监控 / 换号前只读残留审计 / JSON 输出
npx -y claude-env-check --watch
npx -y claude-env-check --cleanup-check
npx -y claude-env-check --json
npx -y claude-env-check --en --no-color
```

本地源码运行：

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
bash check.sh        # 或 node bin/claude-env-check.mjs
```

---

## 报告卡示例

```text
╭────────────────────────────────────────────────────────────────────────╮
│ Claude 环境与网络健康体检                                       v0.3.2 │
│ 仅本地只读检测 · 不读写凭证与历史记录                                  │
├────────────────────────────────────────────────────────────────────────┤
│ 健康评分:  45 / 100  ███████░░░░░░░░░  高风险（存在封号雷区）          │
│ 当前主出口: 45.76.*.* (JP) · 机房/VPS 节点 · 系统代理                  │
│ 代理状态: OS=已开启 (http://127.0.0.1:7890) | ENV=未设置               │
├────────────────────────────────────────────────────────────────────────┤
│ 分项体检结果                                                           │
│ ▲ 注意  出口地区与归属        JP · AS20473 机房/VPS 节点               │
│ ✖ 高危  IPv6 裸连泄露         240e:1234:*:* (CN)                       │
│ ✖ 高危  代理分流一致性        浏览器走了代理，但终端直连（分流分裂）   │
│ ● 正常  DNS 与链路可达        claude.ai:110ms · api:135ms (Fake-IP)    │
│ ○ 提示  本地环境一致性        Asia/Shanghai (zh-CN)                    │
├────────────────────────────────────────────────────────────────────────┤
│ 风险与建议                                                             │
│ ✖ 浏览器走了代理，但终端直连（分流分裂） (-25)                         │
│   系统代理已开启（出口 JP），但终端未设置 HTTP(S)_PROXY（直连出口 CN） │
│   。Claude 网页版正常，Claude Code 会直接裸连封号。                    │
│   ▸ export HTTPS_PROXY=http://127.0.0.1:<端口>                         │
│     HTTP_PROXY=http://127.0.0.1:<端口>                                 │
│ ✖ 检测到 IPv6 裸连泄露（高危） (-30)                                   │
│   直连 IPv6 出口落在 CN，而代理仅接管了 IPv4；双栈请求可能直接暴露真实 │
│   地区。                                                               │
│   ▸ macOS 排查命令: networksetup -setv6off "Wi-Fi"  (或在代理中开启    │
│     IPv6 接管)                                                         │
├────────────────────────────────────────────────────────────────────────┤
│ 客观说明                                                               │
│ 本地系统时区/语言与出口不一致属正常现象，无需改系统时间或              │
│ “养号 2-3 天”；反指纹浏览器反而更易触发风控，请用原版浏览器+独立      │
│ Profile，且勿向第三方网站提交 Cookie 或 Org ID。                       │
├────────────────────────────────────────────────────────────────────────┤
│ 只读·默认遮罩IP · --en | --watch 断网测试 | --cleanup-check 残留       │
╰────────────────────────────────────────────────────────────────────────╯
```

---

## CLI 参数说明

| 参数 | 说明 |
| :--- | :--- |
| `--en` / `--zh` / `--lang <zh\|en>` | 切换输出语言（默认简体中文） |
| `--watch` | 实时监测断网保护（Kill Switch）与出口 IP/地区漂移 |
| `--interval <sec>` | `--watch` 探测间隔秒数（全平台统一默认 `3` 秒、范围 `1–60`） |
| `--count <n>` | `--watch` 探测次数上限（默认 `0` 持续运行直到 Ctrl+C） |
| `--cleanup-check` / `--residue` | 换号前/清机本地残留只读审计（进程、路径、个人配置备份清单与环境变量名） |
| `--json` | 输出结构化 JSON，便于脚本集成 |
| `--no-color` | 关闭 ANSI 彩色转义符（也兼容 `NO_COLOR` 环境变量） |
| `--show-ip` | 显示完整公网 IP 明文（默认已自动遮罩为 `104.28.*.*`，兼容旧 `--mask-ip`） |
| `--offline` | 纯离线模式，仅检查本地代理配置与环境差异，不发外部请求 |
| `--strict` | 评分处于高风险或存在 `fail` 项时以退出码 `1` 退出 |
| `--timeout <ms>` | 单次网络探测超时时间（默认 `5000`，范围 `500–60000`） |

---

## 常见 Claude 封号雷区与认知误区对照表

| 现象 / 配置 | 真实风险 | 排查与应对方式 |
| :--- | :--- | :--- |
| 浏览器开了系统代理，终端没配 `HTTPS_PROXY` | **高危**（网页正常但 Claude Code 裸连直出） | 在 `~/.zshrc` / `~/.bashrc` 设置与系统代理一致的代理变量，或开启全流量 TUN |
| `NO_PROXY` 包含 `*` 或 `anthropic.com` | **高危**（强制让终端绕过代理） | 从 `NO_PROXY` 与 `~/.claude/settings.json` 移除对应规则 |
| 代理绕过列表缺少 `localhost` / `127.0.0.1` | **注意**（OAuth 本地回调或本地网关易卡死） | 将 `localhost,127.0.0.1,::1` 加入系统忽略列表与 `NO_PROXY` |
| 仅代理 IPv4，系统开启了全局 IPv6 | **高危**（双栈直连或掉线回退暴露真实地区） | 关闭网卡 IPv6 或开启代理客户端的 IPv6 接管 |
| 未使用 Fake-IP 且 DNS 解析出口落在非支持区 | **高危**（域名解析链路暴露真实地区） | 开启 TUN + Fake-IP（`198.18.0.0/15`）或经代理使用海外 DoH |
| 公共机房 VPS / 骨干转接 / 多人 VPN 节点 | **中风险**（易触发验证或风控） | 尽量选用住宅 ISP 或干净独享线路，避免频繁跨国切换节点 |
| 使用指纹浏览器 / 把 Cookie 或 Org ID 发给第三方 | **高危**（易破坏 TLS/Cookie 一致性或被盗用降权） | 使用原生浏览器的独立干净 Profile，切勿向第三方站点提交凭证 |
| `198.18.x.x` 解析结果 | **无风险**（Clash/Mihomo/Surge TUN Fake-IP） | 属正常虚 IP 接管机制，并非 DNS 劫持 |
| 本地系统时区为 `Asia/Shanghai` / 中文语言 | **无风险**（常见伪玄学误区） | 无需改动电脑系统时间，也无需“养号 2–3 天” |

---

## 隐私与安全审计边界

1. **只读命令**：仅调用 `scutil --proxy`（macOS）、`reg query`（Windows）或 `gsettings get`（Linux）读取代理开关，不执行任何写入操作。
2. **零凭证访问**：代码从不读取 `~/.claude.json`、`.credentials.json`、浏览器 Cookie/历史、硬件序列号；读取 `~/.claude/settings.json` 时仅白名单提取 `ANTHROPIC_BASE_URL` 主机名与代理变量并脱敏。
3. **全链路 HTTPS 且不外传本地配置**：所有外部出口与风险查询均使用 HTTPS，不发送明文 HTTP 请求，也不上传任何本地环境信息。

---

## License

本项目采用 **Strong Copyleft + No Claude License, Version 1.0 (`SCNC-1.0` / `LicenseRef-SCNC-1.0`)** 许可（强著佐权源码可用协议，非 OSI 开源协议）。详见 [LICENSE](./LICENSE)。

免折腾本地隔离工作台参考：[YIClaude (https://yiclaude.cc)](https://yiclaude.cc)
