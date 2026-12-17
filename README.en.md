# claude-env-check

English | [简体中文](./README.md)

A lightweight, zero-dependency, 100% read-only CLI to audit **Claude Web, Claude Desktop, and Claude Code** network, proxy, IPv6, and DNS configurations for common account-risk pitfalls.

---

## Features

- **Zero Runtime Dependencies**: Built purely on Node.js 20+ built-ins (`node:net`, `node:tls`, `node:http`, `node:https`) with native support for direct IPv4/IPv6, HTTP `CONNECT` tunnels, and `SOCKS5` proxies.
- **Five Read-Only Diagnostic Checks**:
  1. **True Anthropic-Facing Egress & ASN**: Probes `claude.ai/cdn-cgi/trace` and `api.anthropic.com/cdn-cgi/trace` first so rule-based proxies (Clash/Mihomo/Surge) report the exact IP Anthropic sees, enriches ASN/ISP metadata, and detects Cloudflare WARP vs residential ISPs vs datacenter VPS exits.
  2. **Direct IPv6 Leak Guard**: Probes direct IPv6 (`family: 6`) bypassing proxies to catch dual-stack leaks and IPv4/IPv6 country splits.
  3. **Proxy Split & Web/API Alignment**: Compares OS system proxy against shell env vars AND cross-checks `claude.ai` vs `api.anthropic.com` egress to catch rules that proxy `claude.ai` while leaking `api.anthropic.com`.
  4. **DNS & Endpoint Reachability**: Verifies resolution, TLS validity, and RTT to `claude.ai` and `api.anthropic.com`, explicitly recognizing Clash/Mihomo/Surge `198.18.0.0/15` Fake-IP as valid TUN routing rather than DNS hijacking.
  5. **Restrained Environment Check**: Distinguishes local loopback gateways (e.g. `cc-switch` at `127.0.0.1`) from remote relays and explicitly debunks myths (no need to change your OS clock or "warm up" an account for 2–3 days).
- **Zero-Telemetry & Strict Privacy**: Never modifies system settings and never reads cookies, OAuth tokens, API keys, emails, browser history, or hardware serials. Credentials inside proxy URLs are redacted to `***@`.

---

## Quick Start

### Option 1: Zero-Install One-Liner (Recommended, No Node.js Required)

Run the standalone, auditable native script directly with zero installation or leftover cache:

**macOS / Linux:**

```bash
# Default Simplified Chinese report card (public IPs masked by default)
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash

# English output / show full unmasked IPs
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en
curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en --show-ip
```

**Windows PowerShell:**

```powershell
# Default run (IPs masked by default)
irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex

# English / show full IPs
$env:CLAUDE_ENV_CHECK_ARGS="--en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

### Option 2: Node.js 20+ CLI

```bash
# Run directly via npm (IPs masked by default)
npx -y claude-env-check --en

# Full IPs / JSON output / disable ANSI color / offline mode
npx -y claude-env-check --en --show-ip
npx -y claude-env-check --en --json
npx -y claude-env-check --en --no-color
npx -y claude-env-check --en --offline
```

Or run from a local clone:

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
bash check.sh --en --mask-ip   # or: node bin/claude-env-check.mjs --en --mask-ip
```

---

## CLI Options

| Flag | Description |
| :--- | :--- |
| `--en` / `--zh` / `--lang <zh\|en>` | Select output language (Simplified Chinese default) |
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
| IPv4 proxied while global IPv6 leaks direct | **High** (exposes real region) | Disable interface IPv6 or route IPv6 through your proxy/TUN |
| Shared Datacenter VPS / public VPN exit | **Medium** (higher challenge rate) | Prefer residential ISP or clean dedicated egress; avoid rapid country hopping |
| `198.18.x.x` DNS result | **None** (Clash/Mihomo Fake-IP) | Normal TUN virtual IP mapping, not DNS poisoning |
| OS timezone/locale differs from exit country | **None** (Myth) | Do NOT change system time or waste days "warming up" accounts |

---

## License

MIT License. See [LICENSE](./LICENSE).

Reference for zero-hassle local isolated workspace: YIClaude (https://yiclaude.cc)
