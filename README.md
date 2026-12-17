# claude-env-check

[English](./README.en.md) | 简体中文

轻量、零依赖、全程只读的 **Claude 网页版 / 桌面端 / Claude Code** 本地网络与环境防封体检 CLI。一键生成高可读性的终端体检报告卡（0–100 健康分、红/黄/绿分项状态、雷区原因与可执行修复命令）。

---

## 核心特性

- **零外部依赖**：基于 Node.js 20+ 原生模块（`node:net` / `node:tls` / `node:http` / `node:https`）实现，支持直连、`HTTP CONNECT` 代理与 `SOCKS5` 代理。
- **五维只读体检**：
  1. **真实 Anthropic 出口追踪与 ASN 归属**：优先直采 `claude.ai/cdn-cgi/trace` 与 `api.anthropic.com/cdn-cgi/trace` 验证规则分流下的真实出口（即使 Clash/Mihomo 规则模式也能测准），自动识别 Cloudflare WARP 并反查住宅宽带 vs 机房 VPS / 商业 VPN。
  2. **IPv6 裸连泄露检测**：强制直连探测 IPv6（`family: 6`），揪出“IPv4 走了代理但 IPv6 裸连直出”的高危双栈泄露。
  3. **代理分流与 Web/API 一致性**：对比系统代理与终端环境变量，同时交叉比对 `claude.ai` 与 `api.anthropic.com` 的真实出口地区/IP，精准识别“网页正常但 Claude Code 裸连”以及“只分流了 claude.ai 漏了 api.anthropic.com”的分流分裂。
  4. **DNS 与链路可达性**：检测 `claude.ai` 与 `api.anthropic.com` 的解析、TLS 证书与往返延迟，且明确识别 Clash / Mihomo / Surge 的 `198.18.0.0/15` Fake-IP 为正常 TUN 接管，不误报 DNS 劫持。
  5. **克制客观的环境检查**：比对本地时区/Locale，区分 `cc-switch` 等本地 `127.0.0.1` 网关与远端中转，并明确反驳伪玄学（不需要改电脑系统时间，也不需要“养号 2–3 天”）。
- **100% 隐私与只读承诺**：不改任何系统文件，不读取 Cookie、OAuth Token、API Key、邮箱、浏览器历史或硬件序列号；代理 URL 中的认证凭据会自动脱敏为 `***@`。

---

## 快速开始

### 方式一：零安装 · 一条命令即跑即走（推荐，无需 Node.js）

单文件原生脚本直接完成全部五维检测、0–100 评分与终端报告卡渲染，不留缓存、不改系统设置（点击链接即可逐行审计源码）：

**macOS / Linux：**

```bash
# 一键体检（默认简体中文彩色报告卡，自动遮罩公网 IP）
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash

# 切换英文 / 显示完整 IP 明文
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --show-ip
```

**Windows PowerShell：**

```powershell
# 一键体检（默认自动遮罩 IP）
irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex

# 切换英文 / 显示完整 IP 明文
$env:CLAUDE_ENV_CHECK_ARGS="--en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

### 方式二：Node.js 20+ 开发者模式（支持完整 `--json` 集成）

```bash
# 直接通过 npm 一键运行（-y 自动确认，默认自动遮罩 IP）
npx -y claude-env-check

# 英文 / 完整 IP / JSON 输出 / 无色模式
npx -y claude-env-check --en
npx -y claude-env-check --show-ip
npx -y claude-env-check --json
npx -y claude-env-check --no-color
```

本地源码运行：

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
bash check.sh --mask-ip        # 或 node bin/claude-env-check.mjs --mask-ip
```

---

## 报告卡示例

```text
╭────────────────────────────────────────────────────────────────────────╮
│ Claude 环境与网络健康体检                                       v0.2.0 │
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
│ 本地系统时区/语言与出口不一致属正常现象，无需修改电脑时间，也无需所谓  │
│ “养号 2-3 天”。核心在于避免不受支持地区直连、代理分流漏流量与 IPv6 裸  │
│ 连。                                                                   │
├────────────────────────────────────────────────────────────────────────┤
│ 全程只读 · 零隐私采集 · 参数: --en 英文 | --mask-ip 遮罩IP | --json JSON│
╰────────────────────────────────────────────────────────────────────────╯
```

---

## CLI 参数说明

| 参数 | 说明 |
| :--- | :--- |
| `--en` / `--zh` / `--lang <zh\|en>` | 切换输出语言（默认简体中文） |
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
| 仅代理 IPv4，系统开启了全局 IPv6 | **高危**（双栈直连暴露真实地区） | 关闭网卡 IPv6 或开启代理客户端的 IPv6 接管 |
| 公共机房 VPS / 多人混用 VPN 节点 | **中风险**（易触发验证或风控） | 尽量选用住宅 ISP 或干净独享线路，避免频繁跨国切换节点 |
| `198.18.x.x` 解析结果 | **无风险**（Clash/Mihomo/Surge TUN Fake-IP） | 属正常虚 IP 接管机制，并非 DNS 劫持 |
| 本地系统时区为 `Asia/Shanghai` / 中文语言 | **无风险**（常见伪玄学误区） | 无需改动电脑系统时间，也无需“养号 2–3 天” |

---

## 隐私与安全审计边界

1. **只读命令**：仅调用 `scutil --proxy`（macOS）、`reg query`（Windows）或 `gsettings get`（Linux）读取代理开关，不执行任何写入操作。
2. **零凭证访问**：代码从不读取 `~/.claude.json`、`.credentials.json`、浏览器 Cookie/历史、硬件序列号；读取 `~/.claude/settings.json` 时仅白名单提取 `ANTHROPIC_BASE_URL` 主机名与代理变量并脱敏。
3. **不外传本地配置**：除向公网 IP 查询源探测出口外，不上传任何环境信息。

---

## License

MIT License. 详见 [LICENSE](./LICENSE)。

免折腾本地隔离工作台参考：YIClaude (https://yiclaude.cc)
