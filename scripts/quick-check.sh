#!/usr/bin/env bash
# Read-only quick launcher for claude-env-check (macOS / Linux).
# Runs the full Node 20+ CLI via npx if available, or falls back to a minimal read-only curl check.
set -euo pipefail

if command -v node >/dev/null 2>&1; then
  NODE_MAJOR="$(node -p "process.versions.node.split('.')[0]" 2>/dev/null || echo 0)"
  if [ "${NODE_MAJOR}" -ge 20 ] 2>/dev/null && command -v npx >/dev/null 2>&1; then
    exec npx -y github:rongyishuaige7/claude-env-check "$@"
  fi
fi

echo "== claude-env-check (fallback read-only quick check) =="
echo "Note: Install Node.js 20+ for full proxy-split, ASN, DNS & report card checks."
echo ""

echo "[1/3] Shell Proxy Env (redacted)"
for var in HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy NO_PROXY no_proxy; do
  val="${!var-}"
  if [ -n "${val}" ]; then
    safe_val="$(printf '%s' "${val}" | sed -E 's#(://)?[^/@]+@#\1***@#g')"
    echo "  ${var}=${safe_val}"
  fi
done

echo ""
echo "[2/3] Active IPv4 Egress (via current curl/proxy env)"
curl -4 -fsS --max-time 5 https://ipinfo.io/json 2>/dev/null || curl -4 -fsS --max-time 5 https://cloudflare.com/cdn-cgi/trace 2>/dev/null || echo "  IPv4 probe failed"

echo ""
echo "[3/3] Direct IPv6 Leak Check (--noproxy '*')"
if curl -6 -fsS --noproxy '*' --max-time 3 https://cloudflare.com/cdn-cgi/trace 2>/dev/null; then
  echo "  Warning: Direct IPv6 is reachable outside proxy."
else
  echo "  Direct IPv6 unreachable (no direct IPv6 leak)."
fi
