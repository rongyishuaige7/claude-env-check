---
name: claude-env-check
description: Run a read-only Claude Web, Desktop, and Claude Code network, proxy, DNS, and local residue diagnostic via claude-env-check in locked --agent mode across macOS, Linux, and Windows.
---

# claude-env-check (Read-Only Agent Skill)

Use this skill to diagnose proxy split, egress ASN/region risk, Anthropic endpoint reachability, local Claude Code settings, and account/device fingerprint residue without leaking the host's real IP or reading secret values.

> **License boundary (`SCNC-1.0`):** This project is licensed under [SCNC-1.0](./LICENSE). It may be used by human users and non-Anthropic/non-Claude AI agents (for example Codex, Gemini, OpenCode, or local models), and must not be executed by Anthropic/Claude models or services.

## 1. Strict Command Allowlist

Always pass `--agent` (or set `CLAUDE_ENV_CHECK_AGENT=1`) together with `--json`. If the repository is already checked out locally, run the local script directly; otherwise use `npx -y claude-env-check@latest` (Node >= 20) or the platform single-file script (`check.sh` on macOS/Linux, `check.ps1` on Windows).

Only these commands are permitted:

1. **Default safe proxy check (explicit proxy only; skips network if none is set):**
   ```bash
   # Node (cross-platform)
   npx -y claude-env-check@latest --agent --json
   # macOS / Linux (local repo)
   bash check.sh --agent --json
   # Windows PowerShell (local repo)
   powershell -NoProfile -File check.ps1 --agent --json
   ```
2. **Strict offline check (local config, routes, interfaces, and residue only; zero network I/O):**
   ```bash
   npx -y claude-env-check@latest --agent --offline --json
   ```
3. **Pre-switch / post-ban local residue audit (100% read-only; paths and key names only):**
   ```bash
   npx -y claude-env-check@latest --agent --cleanup-check --json
   ```
4. **Full-default TUN probe (ONLY after explicitly asking the user and getting confirmation that a global TUN proxy is active):**
   ```bash
   npx -y claude-env-check@latest --agent --tun --json
   ```

Run from the target project directory when the user wants `.claude/settings.json` in that project included.

## 2. Hard Prohibitions (Non-Negotiable)

1. **Never pass `--full`, `--show-ip`, or `--full-ip`, and never attempt to override the non-interactive TTY guard or disable `CLAUDE_ENV_CHECK_AGENT`.**
   - `--agent` rejects `--full` and `--show-ip` with exit code `2`, and `--full` is also blocked in non-interactive shells.
   - If the user specifically asks for direct IPv6 or local DNS leak verification, instruct them to run `claude-env-check --full` themselves in an interactive terminal.
2. **Never run ad-hoc external probes when the tool skips network checks.**
   - When JSON returns `scored: false` or `checks.egress.activeSource === "unverified"`, do **not** run `curl`, `wget`, `fetch`, `Invoke-WebRequest`, `dig`, `nslookup`, or custom scripts to discover the public IP, DNS resolver, or Anthropic reachability. Doing so bypasses the zero-direct-leak guard and can expose the user's real IP.
   - Instead, explain that no explicit proxy was detected so network probes were safely skipped, follow `agentGuidance`, and ask whether the user wants to configure an explicit proxy or confirm global TUN (`--agent --tun --json`).
3. **Never read secret values or execute cleanup commands automatically.**
   - Never open or print credential files, `~/.claude.json` field values, Keychain/Credential Manager secrets, or `ANTHROPIC_*` / `CLAUDE_*` environment variable values.
   - Never execute `rm`, `Remove-Item`, `security delete-generic-password`, `cmdkey /delete`, or config edits to "clean up" residue. Summarize the audit findings and show reference commands for the user to review and run manually.

## 3. Interpreting & Reporting Results

Inspect these fields in the JSON output before replying:

- `scored`, `score`, `grade`, `scoreCap`, `coverage.missing`, `agentGuidance`
- `checks.egress` (`activeSource`, `active.countryCode`, `active.asn`, `active.asnProfile`, `webApiSplit`)
- `checks.proxy` (`code`, `tunActive`, `loopbackMissing`, `envConflicts`)
- `checks.dns` (`status`, `hasFakeIp`, `hasHijack`, `auxIssues`)
- `checks.env` (`clockSkewWarning`, `claudeCode`)
- `checks.residue` (`hasResidue`, `highRiskCount`, `summaryTags`, `coverage`)
- `findings` (prioritize items with `deduction > 0` or `severity === "fail"`)

Key interpretation rules:

- `scoreCap: { value: 85, reason: "unverified" }` is expected in `--agent` mode because direct IPv4/IPv6/local DNS probes are intentionally skipped. Never treat an `85` cap as an error and never attempt to reach `100` by bypassing `--agent`.
- Treat `scored: false` as an intentional safety pause, not a tool crash.
- Keep reported IPs masked as returned by the tool and summarize concrete findings plus user-actionable next steps in the user's language.
