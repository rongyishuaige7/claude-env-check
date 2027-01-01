# claude-env-check

English | [简体中文](./README.md)

[![npm version](https://img.shields.io/npm/v/claude-env-check)](https://www.npmjs.com/package/claude-env-check)
[![CI](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml/badge.svg)](https://github.com/rongyishuaige7/claude-env-check/actions/workflows/ci.yml)
[![License: SCNC-1.0](https://img.shields.io/badge/License-SCNC--1.0-red.svg)](./LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-brightgreen.svg)](#features)

**claude-env-check** inspects local configuration and network paths that Claude Web, Desktop and Claude Code may use. It requires no Claude login and leaves proxy, firewall and Claude settings unchanged.

> Starting with `v0.4.0`, the default `proxy` mode enforces a zero-direct-probe policy. When running via `npx`, confirm you are on `>= 0.4.0`, or start with `--offline`.

## Choose the network scope

| Mode | What it checks |
| --- | --- |
| Default `proxy` | Probes external sites strictly through explicit shell/system proxies. When no explicit proxy is configured, external probes are skipped to prevent direct leaks (even if a TUN route is present; JSON emits `scored: false, score: null` and terminal renders `-- / 100`). Proxy failures or PAC alone never fall back to direct requests. |
| `--tun` | Explicitly opts in to probing via a full-default TUN route (default or paired `0/1 + 128/1` split-default; Fake-IP-only `198.18.0.0/15` routes are rejected). Pins all non-IPv6 probes to IPv4 and skips direct/IPv6/local DNS; also supported with `--watch --tun`. |
| `--offline` | Reads local settings, routes and interface state. Sends no probe requests, including to local gateways. Incompatible with `--watch`, `--tun`, and `--full`. |
| `--full` | Also allows IPv4 and IPv6 requests outside explicit proxies, local target lookups and a DNS resolver check. **This may expose your public IP and DNS resolver.** Requires an interactive TTY by default and exits `2` in non-interactive shells to prevent automated tools from leaking real IPs (CI harnesses can opt in with `CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY=1`). |
| `--agent` | Safe read-only AI-agent mode (or `CLAUDE_ENV_CHECK_AGENT=1`). Hard-blocks `--full` and `--show-ip` with exit code `2` (overrides all env vars), enforces IP masking, removes all `--full` prompts from help and reports, and adds `agentMode` / `agentGuidance` to JSON output. See [SKILL.md](./SKILL.md). |

Default mode skips direct probes, external IPv6 checks and local lookups of target domains. Connecting to a proxy by hostname may require local DNS. System routes, proxy rules and upstream services still determine where traffic goes.

## Quick start

Downloading scripts, cloning the repository and using npx can make their own network requests. For fully offline use, run a copy already on disk.

**macOS and Linux** can use the [standalone Bash script](./check.sh). Online checks require curl.

```bash
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --offline --en
```

**Windows** supports the [PowerShell script](./check.ps1) on Windows PowerShell 5.1 and PowerShell 7. Keep `curl.exe` available for online checks. Extra arguments passed via `CLAUDE_ENV_CHECK_ARGS` are automatically cleared after the script reads them so they do not linger across runs (set `CLAUDE_ENV_CHECK_KEEP_ARGS=1` to keep them).

```powershell
$script = Invoke-RestMethod https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1
& ([scriptblock]::Create($script)) --offline --en
```

If you run an explicit shell or OS proxy, the default command probes your active exit, ASN and reachability out of the box. If you rely on a **full-default TUN transparent proxy** (Clash / Mihomo / Surge) without an explicit proxy, pass `--tun`. Add `--full` to also audit IPv6 and Fake-IP/DNS leaks:

```bash
# macOS / Linux (explicit proxy default / --tun opt-in / --full audit)
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --tun --en
curl -q -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --full --en
```

```powershell
# Windows PowerShell (explicit proxy default / --tun opt-in / --full audit)
$env:CLAUDE_ENV_CHECK_ARGS="--en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--tun --en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
$env:CLAUDE_ENV_CHECK_ARGS="--full --en"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
```

**Node.js 20 or newer** can run directly via `npx` or from source without installing extra dependencies:

```bash
npx -y claude-env-check@latest --offline --en
```

Or run directly from a local clone:

```bash
git clone https://github.com/rongyishuaige7/claude-env-check.git
cd claude-env-check
node bin/claude-env-check.mjs --offline --en
```

Run the checker from the project directory whose `.claude` settings you want to include. These examples assume the script is in that directory. The three entry points share the main flags.

```bash
bash check.sh --en
bash check.sh --full --en
bash check.sh --json --strict
bash check.sh --en --watch --interval 5 --count 6
bash check.sh --en --cleanup-check
```

## Features

- **Egress, auxiliary domains & clock skew.** Compares `/cdn-cgi/trace` results from `claude.ai` and `api.anthropic.com` when both return valid IPs and recognized regions, and checks local UTC clock skew from Cloudflare's trace timestamp with zero extra requests (warns when drift exceeds ±120s). When primary hosts are reachable, also probes `assets-proxy.anthropic.com`, `console.anthropic.com`, and `claude.com` (plus an advisory `checkout.stripe.com` Fake-IP check in `--full` mode). HTTP 403 establishes reachability; 429, 451 and 5xx are flagged.
- **Proxies and DNS.** Checks system and shell proxy settings, `NO_PROXY` across 8 Anthropic/Claude domains, loopback exclusions, and OS PAC auto-proxy configurations ignored by terminal CLIs (`pac_ignored_by_cli`). Fake-IP results are recorded per host, with a browser Secure DNS (DoH) advisory when Fake-IP is active. Addresses in `198.18.0.0/15` cannot establish that TUN handles all traffic or that the upstream DNS path is safe.
- **Claude Code configuration.** Checks `.claude/settings.json` and `.claude/settings.local.json` under the home directory, then the current directory. Reviews proxy conflicts, TLS verification, authentication variable conflicts and cloud provider flags. Proxies in settings are for comparison only. A TCP handshake with a loopback gateway in online mode cannot verify its upstream route.
- **Account & device fingerprint residue audit (6th main check + `--cleanup-check`).** 100% read-only; never prints UUIDs, emails, tokens, or env var values and never triggers macOS Keychain password prompts. All three runtimes use brace-depth-aware top-level JSON parsing for `~/.claude.json` tracking keys (ignoring nested objects and escaped quotes), scan telemetry/Statsig caches, session history & backups, plaintext credential files, macOS Keychain / Windows Credential Manager metadata, legacy & Chromium 96+ Claude Desktop Electron storage, persistent shell RC / Windows Registry variable names, plus directory-name-only browser profile & anti-detect advisories. Empty directories stay advisory (`[EMPTY]`) without inflating hit counts or triggering deductions; unreadable paths or credential-tool failures emit `null` and mark `coverage.complete: false`. Light traces remain a 0-deduction advisory warning, while heavy multi-surface unisolated host residue (`>=5` hits across `>=3` categories, `local_account_residue_heavy`) deducts 10 points; run `--cleanup-check` for the full itemized list, backup reminders, and platform-specific reference commands (printed only, never auto-deleted).

## Reading the report

Read `scored`, `coverage` and `scoreCap` alongside `score` and `grade`. Unscored runs (`--offline` or skipped network probes) emit `scored: false` and `score: null` (`grade: "unscored"` when no local deductions exist). Scored runs produce a 0–100 score summarizing observed issues: high-risk relay/cloud VPS or commercial VPN exits deduct 35 points and cap at 60, while unverified coverage (default proxy mode skipping IPv6/DNS, an opaque local gateway upstream, or missing evidence) caps at 85 (run `--full` without unverified items for an uncapped 100). It cannot predict account enforcement. Region tables and network classifications may become outdated. Check official announcements for current availability.

In this [simulated case](./test/scenarios.json), the checker has only a third-party reference for the Web exit. Unverified coverage caps the score at 85, and `--strict` exits with 1 because the Web route is unverified.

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

- `coverage.complete` indicates whether key evidence for the selected mode is present. `missing` lists evidence gaps and `skipped` lists intentionally omitted checks. A complete default report leaves direct paths untested.
- `checks.egress.active.evidence` is `verified` for a valid Web trace or `reference` for third-party data. An unavailable or absent result means there is no usable evidence. A `webApiSplit.code` of `unavailable` leaves alignment unknown.
- `--watch` polls the Web trace and detects sleep/wake gaps (triggering 2 rapid 1s re-checks marked `wakeCheck: true`). `ok` indicates a normal sample, `drift` distinguishes cross-country jumps (`driftKind: "country"`, red `✖ JUMP`) from same-country IP shifts (`driftKind: "ip"`, yellow `▲ DRIFT`), and `leak` marks an unsupported region. `proxy_down`, `timeout`, `http_error` and `unknown` identify proxy failure, timeout, HTTP error and inconclusive results. Failed requests cannot prove that a kill switch works. `--watch --full` permits a direct request when there is no explicit proxy.

## CLI options

| Flag | Effect |
| --- | --- |
| `--offline`, `--tun`, `--full` | Select local-only checks, explicitly opt in to full-default TUN probing, or permit direct probes. Mutually exclusive. `--full` requires an interactive TTY (exits `2` otherwise unless `CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY=1` is set). |
| `--agent` | Safe AI-agent read-only mode (or `CLAUDE_ENV_CHECK_AGENT=1`): hard-blocks `--full` / `--show-ip` (exit `2`), enforces IP masking, and strips `--full` hints. See [SKILL.md](./SKILL.md). |
| `--watch`, `--interval <sec>`, `--count <n>` | Poll every 1–60 seconds, default 3. Count ranges from 0 to 10000. The default of 0 runs until stopped. |
| `--cleanup-check`, `--residue` | Run the local audit only. Incompatible with `--watch`. |
| `--strict` | A normal check exits 1 on high risk, a failed finding or missing key evidence. Offline checks lack network evidence. Watch exits 1 on a leak or probe error. Drift alone does not trigger it. An audit exits 1 for residue or incomplete checks. |
| `--json` | Emit a JSON object for a report or audit, or one JSON object per line in watch mode. |
| `--timeout <ms>` | Probe timeout of 500–60000 ms. Defaults to 5000, or 4000 in watch mode. System commands and the number of probes also affect total runtime. |
| `--show-ip`, `--mask-ip` | Show full probe IPs or restore default masking. |
| `--en`, `--zh`, `--lang <zh\|en>` | Select a language. Simplified Chinese is the default. |
| `--no-color`, `--help`, `--version` | Disable colors, show help or print the version. |

## Data and privacy

The checker reads complete settings files and tests whether authentication fields are nonempty. It omits Claude secrets from reports and never uses them to authenticate probes. An authenticated proxy uses its own credentials. Reports redact URL credentials and paths but may include proxy hosts, ports, network details and time zones. Review them before sharing.

Online checks may contact `ipwho.is`, `ipinfo.io`, `ipapi.co`, `api.ipquery.io`, `api.ipapi.is` or `cloudflare.com` for IP metadata, risk signals or reference addresses. Providers may receive the exit IP being checked. Full mode can also contact `api6.ip.sb` and `api6.ipify.org`, query TXT records for `whoami.ds.akahelp.net` and send the resolver IP to a geolocation service. Masking affects report output only.

## Development and verification

The [probe policy](./docs/probe-policy.md) describes network boundaries. [Shared rules](./src/data/rules.json) define regions, ASN classifications, DNS lists and scoring. Regenerate the standalone scripts after changing those rules or shared text in [src/i18n](./src/i18n).

```bash
npm run generate
npm run check:rules
npm test
```

The [report screenshot](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-report.png) and [demo](https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/assets/demo-flow.gif) show an earlier version.

---

## License

Licensed under the **Strong Copyleft + No Claude License, Version 1.0 (`SCNC-1.0` / `LicenseRef-SCNC-1.0`)** (Strong Copyleft, Source-Available; not an OSI-approved open-source license). See [LICENSE](./LICENSE).

Reference for zero-hassle local isolated workspace: [YIClaude (https://yiclaude.cc)](https://yiclaude.cc)
