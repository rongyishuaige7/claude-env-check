# claude-env-check

English | [简体中文](./README.md)

[![npm version](https://img.shields.io/npm/v/claude-env-check)](https://www.npmjs.com/package/claude-env-check)
[![CI](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml/badge.svg)](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml)
[![License: SCNC-1.0](https://img.shields.io/badge/License-SCNC--1.0-red.svg)](./LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-brightgreen.svg)](#features)

A lightweight, zero-dependency, 100% read-only CLI to audit **Claude Web, Claude Desktop, and Claude Code** network, proxy, IPv6, and DNS configurations for common account-risk pitfalls.

![claude-env-check terminal report](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-report.png)

![claude-env-check live demo](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-flow.gif)

---

## Features

- **Zero Runtime Dependencies**: Built purely on Node.js 20+ built-ins (`node:net`, `node:tls`, `node:http`, `node:https`) with native support for direct IPv4/IPv6, HTTP `CONNECT` tunnels, and `SOCKS5` proxies, alongside standalone `check.sh` and `check.ps1` native scripts that run without Node.js.
- **Five Read-Only Diagnostic Checks (v0.3.2)**:
  1. **True Anthropic-Facing Egress & Refined ASN**: Probes `claude.ai/cdn-cgi/trace` and `api.anthropic.com/cdn-cgi/trace` first so rule-based proxies report the exact IP Anthropic sees, and classifies residential ISPs, cellular carriers, backbone transit networks (e.g., GTT/Cogent), commercial VPNs, and relay VPS ranges separately.
  2. **Direct IPv6 Leak & Local Interface Guard**: Probes direct IPv6 (`family: 6`) bypassing proxies AND inspects local NICs (boolean-only, zero local IP storage) to catch unproxied global IPv6 fallback risks even when TUN masks live probes.
  3. **TUN Route Verification, Proxy Split & OAuth Loopback**: Compares OS system proxy, shell env vars (including uppercase/lowercase and `HTTPS_PROXY` vs `ALL_PROXY` conflicts), and `claude.ai` vs `api.anthropic.com` exits; verifies active TUN routes in OS routing tables and ensures `localhost` / `127.0.0.1` bypass rules won't break Claude Code OAuth callbacks.
  4. **Real DNS Egress Leak Check**: Inspects OS DNS resolvers and `whoami.ds.akahelp.net` TXT responses to distinguish real DNS region leaks from harmless `198.18.0.0/15` Fake-IP TUN routing, while verifying TLS trust and RTT.
  5. **Claude Code Config, Loopback Gateway Probe & Anti-Myth Guidance**: Inspects allowlisted network keys across both user-level (`~/.claude/`) and project-level (`.claude/`) `settings.json` / `settings.local.json`, performs a zero-byte TCP handshake liveness check when `ANTHROPIC_BASE_URL` points to a local gateway (e.g., `cc-switch`), flags `NODE_TLS_REJECT_UNAUTHORIZED=0` or dual auth variable conflicts (key names only), notes cloud provider overrides, and warns against anti-detect browsers or sharing Cookies / Org IDs with third-party sites.
- **Live Kill Switch & Drift Monitor (`--watch`)**: Continuously polls live egress reachability, exit drift, and unsupported-region leaks.
- **Pre-Login / Post-Ban Residue Audit (`--cleanup-check`)**: 100% read-only audit of running Claude processes, Claude Code / Desktop cache paths, personal backup targets (`CLAUDE.md`, `skills`, `settings.json`, `mcp.json`), residual `ANTHROPIC_*` / `CLAUDE_*` var names (values never read), and manual Keychain / Credential Manager / Browser Profile steps.
- **Zero-Telemetry & Strict Privacy**: Never modifies system settings and never reads cookies, OAuth tokens, API keys, emails, browser history, or hardware serials. Credentials inside proxy URLs are redacted to `***@`, and public IPs are masked by default.

---

## Quick Start

### Option 1: Zero-Install One-Liner (Recommended, No Node.js Required)

Run the standalone, auditable native script directly with zero installation or leftover cache:

**macOS / Linux:**

```bash
# Default Simplified Chinese report card (public IPs masked by default)
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash

# English output / show full unmasked IPs / residue audit / live watch
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en --show-ip
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en --cleanup-check
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en --watch --interval 5 --count 6
```

**Windows PowerShell:**

```powershell
# Default run (IPs masked by default)
irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex

# English / residue audit / live watch
$env:CLAUDE_ENV_CHECK_ARGS="--en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--en --cleanup-check"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--en --watch --interval 5 --count 6"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

### Option 2: Node.js 20+ CLI

```bash
# Run directly via npm (IPs masked by default)
npx -y claude-env-check --en

# Live Kill Switch watch / pre-login residue audit / JSON output
npx -y claude-env-check --en --watch
npx -y claude-env-check --en --cleanup-check
npx -y claude-env-check --en --json
npx -y claude-env-check --en --offline --no-color
```

Or run from a local clone:

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
bash check.sh --en   # or: node bin/claude-env-check.mjs --en
```

---

## CLI Options

| Flag | Description |
| :--- | :--- |
| `--en` / `--zh` / `--lang <zh\|en>` | Select output language (Simplified Chinese default) |
| `--watch` | Continuously monitor Kill Switch state and egress IP/region drift |
| `--interval <sec>` | Polling interval in seconds for `--watch` (default `3`, range `1–60` across all runtimes) |
| `--count <n>` | Stop `--watch` after N probes (default `0` = continuous until Ctrl+C) |
| `--cleanup-check` / `--residue` | Read-only residue audit (running processes, cache paths, personal backup targets, env var names) |
| `--json` | Emit structured JSON report |
| `--no-color` | Disable ANSI colors (also respects `NO_COLOR`) |
| `--show-ip` | Show full unmasked IP addresses (masked by default; `--mask-ip` kept for compatibility) |
| `--offline` | Run local proxy & env checks without external requests |
| `--strict` | Exit with code `1` on `high_risk` or any `fail` finding |
| `--timeout <ms>` | Network probe timeout in ms (default `5000`, range `500–60000`) |

---

## Common Pitfalls vs Myths

| Condition | Risk Level | Action |
| :--- | :--- | :--- |
| System proxy ON, shell `HTTPS_PROXY` unset | **High** (Claude Code leaks direct) | Export matching proxy env vars in your shell or enable TUN mode |
| `NO_PROXY` contains `*` or `anthropic.com` | **High** (forces direct connection) | Remove those patterns from `NO_PROXY` and `~/.claude/settings.json` |
| Proxy bypass omits `localhost` / `127.0.0.1` | **Medium** (breaks OAuth callbacks / local routers) | Add `localhost,127.0.0.1,::1` to system exceptions and `NO_PROXY` |
| IPv4 proxied while global IPv6 leaks direct | **High** (exposes real region) | Disable interface IPv6 or route IPv6 through your proxy/TUN |
| Recursive DNS exits in unsupported region without Fake-IP | **High** (DNS resolver leaks region) | Enable TUN + Fake-IP (`198.18.0.0/15`) or remote DoH via proxy |
| Shared Datacenter VPS / transit / public VPN exit | **Medium** (higher challenge rate) | Prefer residential ISP or clean dedicated egress; avoid rapid country hopping |
| Anti-detect browsers / sharing Cookies or Org IDs | **High** (breaks TLS/Cookie consistency or leaks access) | Use a clean native browser Profile and never submit Cookies to 3rd-party sites |
| `198.18.x.x` DNS result | **None** (Clash/Mihomo Fake-IP) | Normal TUN virtual IP mapping, not DNS poisoning |
| OS timezone/locale differs from exit country | **None** (Myth) | Do NOT change system time or waste days "warming up" accounts |

---

## License

Licensed under the **Strong Copyleft + No Claude License, Version 1.0 (`SCNC-1.0` / `LicenseRef-SCNC-1.0`)** (Strong Copyleft, Source-Available; not an OSI-approved open-source license). See [LICENSE](./LICENSE).

Reference for zero-hassle local isolated workspace: [YIClaude (https://yiclaude.cc)](https://yiclaude.cc)
