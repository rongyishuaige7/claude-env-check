#!/usr/bin/env bash
# Wrapper kept for backward compatibility: delegates to standalone check.sh.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "${SCRIPT_DIR}/../check.sh" ]; then
  exec bash "${SCRIPT_DIR}/../check.sh" "$@"
fi
exec bash <(curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh) "$@"
