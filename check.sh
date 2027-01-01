#!/usr/bin/env bash
# claude-env-check v0.7.1 - Zero-dependency, read-only Claude network & environment check
# Compatible with macOS /bin/bash 3.2+ and Linux Bash.
# Reads settings locally. Reports presence flags for nonempty auth fields.

set -u

VERSION="0.7.1"
LANG_MODE="zh"
JSON_MODE=0
NO_COLOR_MODE=0
MASK_IP_MODE=1
SHOW_IP_EXPLICIT=0
AGENT_MODE=0
OFFLINE_MODE=0
TUN_MODE=0
FULL_MODE=0
STRICT_MODE=0
TIMEOUT_MS=5000
TIMEOUT_EXPLICIT=0
WATCH_MODE=0
WATCH_INTERVAL=3
WATCH_COUNT=0
CLEANUP_MODE=0
HELP_MODE=0
VERSION_MODE=0

if [ -n "${NO_COLOR:-}" ]; then
  NO_COLOR_MODE=1
fi
if [ -n "${CLAUDE_ENV_CHECK_AGENT:-}" ]; then
  case "$(printf '%s' "$CLAUDE_ENV_CHECK_AGENT" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    1|true|yes) AGENT_MODE=1 ;;
  esac
fi

usage() {
  if [ "$LANG_MODE" = "en" ]; then
    cat <<EOF
claude-env-check v$VERSION
Read-only environment & network health check for Claude Web, Desktop & Claude Code.

Usage:
  curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash
  curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en --mask-ip

Options:
  --en             English output (default: Simplified Chinese)
  --zh             Simplified Chinese output
  --lang <zh|en>   Set output language
  --json           Output machine-readable JSON report
  --no-color       Disable ANSI colors
EOF
    if [ "$AGENT_MODE" -ne 1 ]; then
      cat <<EOF
  --show-ip        Show full unmasked IP addresses (IPs are masked by default)
  --full           Allow direct IPv4/IPv6 and DNS (default: explicit proxy only; interactive TTY required)
EOF
    fi
    cat <<EOF
  --mask-ip        Mask IP addresses (default behavior, kept for compatibility)
  --agent          Safe AI-agent mode (blocks direct probes & unmasked IPs, exit 2 on violation)
  --tun            Allow IPv4 probes via active full-default TUN (skips IPv6/local DNS)
  --offline        Run local-only checks without external network requests
  --strict         Exit 1 on high risk, failed or incomplete checks
  --timeout <ms>   Probe timeout in milliseconds (default: 5000)
  --watch          Continuously monitor egress and connectivity
  --interval <sec> Polling interval in seconds for --watch (1-60, default: 3)
  --count <n>      Stop --watch after N probes (default: 0 = unlimited)
  --cleanup-check  Audit local Claude Code/Desktop residue & env var names (read-only)
  -v, --version    Show version
  -h, --help       Show help
EOF
  else
    cat <<EOF
claude-env-check v$VERSION
Claude 网页版 / 桌面端 / Claude Code 本地网络与环境防封体检脚本（全程只读）

用法:
  curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash
  curl -fsSL https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.sh | bash -s -- --en

选项:
  --en             切换为英文报告（默认：简体中文）
  --zh             切换为简体中文报告
  --lang <zh|en>   指定输出语言
  --json           输出 JSON 格式体检数据
  --no-color       关闭终端 ANSI 彩色输出
EOF
    if [ "$AGENT_MODE" -ne 1 ]; then
      cat <<EOF
  --show-ip        显示完整公网 IP 明文（默认已自动遮罩）
  --full           允许直连和本地DNS，可能暴露真实IP（默认仅显式代理；需交互终端）
EOF
    fi
    cat <<EOF
  --mask-ip        对输出中的 IP 进行部分遮罩（默认已开启）
  --agent          安全代理/自动化只读模式（硬拦截直连探测与明文 IP，违规返回 2）
  --tun            授权经活动默认 TUN 路由发起 IPv4 探测（仍跳过 IPv6/本地 DNS）
  --offline        离线模式（仅检查本地代理配置与环境变量，不联网）
  --strict         高风险、检测失败或关键证据不足时返回1
  --timeout <ms>   单次探测超时毫秒数（默认: 5000）
  --watch          实时监测连接状态与出口漂移
  --interval <sec> --watch 检测间隔秒数（1-60，默认: 3）
  --count <n>      --watch 探测指定次数后自动退出（默认: 0 不限次数）
  --cleanup-check  换号前本地残留只读审计（仅检测路径与变量名，不输出变量值）
  -v, --version    显示版本号
  -h, --help       显示帮助信息
EOF
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --en) LANG_MODE="en" ;;
    --zh) LANG_MODE="zh" ;;
    --lang)
      shift
      if [ "$#" -eq 0 ] || { [ "$1" != "zh" ] && [ "$1" != "en" ]; }; then
        echo "Invalid --lang value (expected zh or en)" >&2
        exit 1
      fi
      LANG_MODE="$1"
      ;;
    --json) JSON_MODE=1 ;;
    --no-color) NO_COLOR_MODE=1 ;;
    --mask-ip) MASK_IP_MODE=1 ;;
    --show-ip|--full-ip) MASK_IP_MODE=0; SHOW_IP_EXPLICIT=1 ;;
    --agent) AGENT_MODE=1 ;;
    --tun) TUN_MODE=1 ;;
    --full) FULL_MODE=1 ;;
    --offline) OFFLINE_MODE=1 ;;
    --strict) STRICT_MODE=1 ;;
    --watch) WATCH_MODE=1 ;;
    --cleanup-check|--residue) CLEANUP_MODE=1 ;;
    --interval)
      shift
      if [ "$#" -eq 0 ]; then
        echo "Missing --interval value" >&2
        exit 1
      fi
      case "$1" in
        ''|*[!0-9]*)
          echo "Invalid --interval value: $1" >&2
          exit 1
          ;;
      esac
      if [ "$1" -lt 1 ] || [ "$1" -gt 60 ]; then
        echo "Invalid --interval value (must be 1-60 sec): $1" >&2
        exit 1
      fi
      WATCH_INTERVAL="$1"
      ;;
    --count)
      shift
      if [ "$#" -eq 0 ]; then
        echo "Missing --count value" >&2
        exit 1
      fi
      case "$1" in
        ''|*[!0-9]*)
          echo "Invalid --count value: $1" >&2
          exit 1
          ;;
      esac
      if [ "$1" -gt 10000 ]; then
        echo "Invalid --count value (must be 0-10000): $1" >&2
        exit 1
      fi
      WATCH_COUNT="$1"
      ;;
    --timeout)
      shift
      if [ "$#" -eq 0 ]; then
        echo "Missing --timeout value" >&2
        exit 1
      fi
      case "$1" in
        ''|*[!0-9]*)
          echo "Invalid --timeout value: $1" >&2
          exit 1
          ;;
      esac
      if [ "$1" -lt 500 ] || [ "$1" -gt 60000 ]; then
        echo "Invalid --timeout value (must be 500-60000 ms): $1" >&2
        exit 1
      fi
      TIMEOUT_MS="$1"
      TIMEOUT_EXPLICIT=1
      ;;
    -h|--help)
      HELP_MODE=1
      ;;
    -v|--version)
      VERSION_MODE=1
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

if [ "$VERSION_MODE" -eq 1 ]; then
  echo "$VERSION"
  exit 0
fi
if [ "$HELP_MODE" -eq 1 ]; then
  usage
  exit 0
fi

if [ "$AGENT_MODE" -eq 1 ]; then
  if [ "$FULL_MODE" -eq 1 ]; then
    if [ "$LANG_MODE" = en ]; then
      echo 'Policy error: --full is blocked in --agent mode to prevent direct IP/DNS leaks. Ask the user to run in an interactive terminal if a full leak audit is needed.' >&2
    else
      echo 'Policy error: --agent 模式下禁止使用 --full，以防直连泄露真实 IP/DNS。如需完整泄露排查，请由用户在交互终端手动执行。' >&2
    fi
    exit 2
  fi
  if [ "$SHOW_IP_EXPLICIT" -eq 1 ]; then
    if [ "$LANG_MODE" = en ]; then
      echo 'Policy error: --show-ip is blocked in --agent mode; IP masking is enforced.' >&2
    else
      echo 'Policy error: --agent 模式下禁止使用 --show-ip，已强制开启 IP 脱敏遮罩。' >&2
    fi
    exit 2
  fi
  MASK_IP_MODE=1
fi

if [ "$WATCH_MODE" -eq 1 ] && [ "$CLEANUP_MODE" -eq 1 ]; then
  echo "Error: --watch and --cleanup-check cannot be combined" >&2
  exit 1
fi

MODE=proxy
if [ "$OFFLINE_MODE" -eq 1 ]; then
  MODE=offline
  if [ "$WATCH_MODE" -eq 1 ] || [ "$FULL_MODE" -eq 1 ] || [ "$TUN_MODE" -eq 1 ]; then
    echo 'Error: --offline conflicts with --watch, --full, and --tun' >&2
    exit 1
  fi
elif [ "$TUN_MODE" -eq 1 ] && [ "$FULL_MODE" -eq 1 ]; then
  echo 'Error: --tun conflicts with --full' >&2
  exit 1
elif [ "$FULL_MODE" -eq 1 ]; then
  if [ ! -t 0 ] && [ ! -t 1 ] && [ ! -t 2 ] && [ "${CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY:-}" != "1" ]; then
    if [ "$LANG_MODE" = en ]; then
      echo 'Policy error: --full requires an interactive terminal (TTY) to prevent automated tools from triggering direct IP/DNS leaks. Run interactively, or use default proxy / --offline / --tun mode.' >&2
    else
      echo 'Policy error: --full 需要在交互终端（TTY）中运行，以防自动化脚本或代理工具误触发直连泄露。请在交互终端手动执行，或改用默认显式代理 / --offline / --tun 模式。' >&2
    fi
    exit 2
  fi
  MODE=full
  if [ "$JSON_MODE" -eq 0 ]; then
    [ "$LANG_MODE" = en ] && echo 'Direct probes may expose your real IP.' >&2 || echo '完整模式可能暴露真实IP。' >&2
  fi
elif [ "$TUN_MODE" -eq 1 ]; then
  MODE=tun
  if [ "$JSON_MODE" -eq 0 ]; then
    [ "$LANG_MODE" = en ] && echo 'TUN mode sends IPv4 probes without an explicit proxy; ensure TUN remains active.' >&2 || echo 'TUN 模式将经系统默认 TUN 路由发起 IPv4 探测（无显式代理），请确认 TUN 保持开启。' >&2
  fi
fi

if [ "$OFFLINE_MODE" -ne 1 ] && [ "$CLEANUP_MODE" -ne 1 ] && ! command -v curl >/dev/null 2>&1; then
  echo "Error: curl is required for online checks (use --offline for local-only mode)." >&2
  exit 1
fi

TIMEOUT_SEC=$(LC_ALL=C awk "BEGIN { printf \"%.2f\", $TIMEOUT_MS / 1000 }")
FAST_TIMEOUT_SEC=$(LC_ALL=C awk "BEGIN { t = $TIMEOUT_MS / 1000; if (t > 3.0) t = 3.0; printf \"%.2f\", t }")
IPV6_TIMEOUT_SEC=$(LC_ALL=C awk "BEGIN { t = $TIMEOUT_MS / 1000; if (t > 3.5) t = 3.5; printf \"%.2f\", t }")

OS_UNAME="$(uname -s 2>/dev/null || echo unknown)"
case "$OS_UNAME" in
  Darwin) PLATFORM="darwin" ;;
  Linux) PLATFORM="linux" ;;
  *) PLATFORM="unknown" ;;
esac

# --- Utility Helpers ---

to_upper() {
  printf '%s' "$1" | tr '[:lower:]' '[:upper:]'
}

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

trim_str() {
  printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

redact_proxy_url() {
  local raw="$1" scheme="" host="" auth=""
  [ -n "$raw" ] || return 0
  case "$raw" in *://*) scheme="${raw%%://*}://"; raw="${raw#*://}" ;; esac
  host="${raw%%[/?#]*}"
  case "$host" in *@*) auth='***@'; host="${host##*@}" ;; esac
  case "$host" in ""|*[[:space:]]*) printf '[invalid-url]'; return ;; esac
  printf '%s%s%s' "$scheme" "$auth" "$host"
}

# Rewrite socks5:// and socks:// to socks5h:// so curl always resolves DNS remotely through the proxy
META_TIMEOUT="$TIMEOUT_SEC"; RISK_TIMEOUT="$TIMEOUT_SEC"
[ "$TIMEOUT_MS" -gt 4000 ] && META_TIMEOUT=4
[ "$TIMEOUT_MS" -gt 2000 ] && RISK_TIMEOUT=2

probe_curl() {
  [ "$OFFLINE_MODE" -eq 0 ] || return 7
  local arg prev="" proxied=0
  for arg in "$@"; do
    if [ "$prev" = "-x" ]; then
      case "$(to_lower "$arg")" in
        http://*|https://*|socks5h://*) proxied=1 ;;
        *://*|"") return 7 ;;
        *) proxied=1 ;;
      esac
    fi
    prev="$arg"
  done
  local remaining=""
  if [ -n "${provider_start:-}" ]; then
    remaining=$((TIMEOUT_MS - (SECONDS - provider_start) * 1000))
  elif [ -n "${v6_start:-}" ]; then
    remaining=$((v6_budget * 1000 - (SECONDS - v6_start) * 1000))
  fi
  if [ -n "$remaining" ]; then
    [ "$remaining" -gt 0 ] || return 28
    if [ "$remaining" -lt "$TIMEOUT_MS" ]; then
      local -a bounded
      bounded=()
      prev=""
      for arg in "$@"; do
        if [ "$prev" = "--max-time" ]; then
          arg="$(LC_ALL=C awk -v rem="$remaining" -v cap="$arg" 'BEGIN { print (rem/1000 < cap ? rem/1000 : cap) }')"
        fi
        bounded+=("$arg")
        prev="$arg"
      done
      set -- "${bounded[@]}"
    fi
  fi
  if [ "$proxied" -eq 1 ]; then
    command curl -q --noproxy '' "$@"
  elif [ "$FULL_MODE" -eq 1 ] || [ "${ALLOW_TUN_DIRECT:-0}" -eq 1 ]; then
    local has_fam=0
    for arg in "$@"; do
      if [ "$arg" = "-4" ] || [ "$arg" = "-6" ]; then
        has_fam=1
        break
      fi
    done
    if [ "$has_fam" -eq 1 ]; then
      command curl -q "$@"
    else
      command curl -q -4 "$@"
    fi
  else
    return 7
  fi
}

curl_proxy_arg() {
  local raw="$1"
  [ -z "$raw" ] && return 0
  printf '%s' "$raw" | sed -E 's#^[Ss][Oo][Cc][Kk][Ss]5?://#socks5h://#'
}

sanitize_field() {
  printf '%s' "$1" | tr '\r\n\037' '   '
}

print_json_string_array() {
  local csv="$1"
  printf '['
  if [ -n "$csv" ]; then
    printf '%s' "$csv" | LC_ALL=C awk -F', ' '
      {
        first = 1
        for (i = 1; i <= NF; i++) {
          v = $i
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          if (v == "") continue
          gsub(/\\/, "\\\\", v)
          gsub(/"/, "\\\"", v)
          if (!first) printf ", "
          printf "\"%s\"", v
          first = 0
        }
      }'
  fi
  printf ']'
}

is_valid_ip() {
  LC_ALL=C awk -v ip="$1" 'BEGIN {
    if (ip ~ /^[0-9.]+$/) {
      if (split(ip, a, "[.]") != 4) exit 1
      for (i=1; i<=4; i++) if (a[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || a[i]+0>255) exit 1
      exit 0
    }
    if (ip !~ /^[0-9a-fA-F:]+$/ || ip ~ /:::|::.*::|^:[^:]|[^:]:$/) exit 1
    n=split(ip, a, ":"); count=0
    for (i=1; i<=n; i++) {
      if (length(a[i])>4) exit 1
      if (length(a[i])) count++
    }
    exit (index(ip,"::") ? count>=8 : count!=8)
  }'
}

redact_base_url() {
  redact_proxy_url "$1" | sed 's/\*\*\*@//'
}

mask_ip_addr() {
  local ip="$1"
  if [ "$MASK_IP_MODE" -ne 1 ] || [ -z "$ip" ]; then
    printf '%s' "$ip"
    return
  fi
  case "$ip" in
    *:*)
      printf '%s' "$ip" | awk -F: '{ if (NF >= 2) printf "%s:%s:*:*", $1, $2; else printf "*:*:*"; }'
      ;;
    *.*.*.*)
      printf '%s' "$ip" | awk -F. '{ if (NF == 4) printf "%s.%s.*.*", $1, $2; else printf "%s", $0; }'
      ;;
    *)
      printf '%s' "$ip"
      ;;
  esac
}

json_escape() {
  printf '%s' "$1" | LC_ALL=C awk '
    BEGIN { ORS="" }
    {
      gsub(/\\/, "\\\\")
      gsub(/"/, "\\\"")
      gsub(/\t/, "\\t")
      gsub(/\r/, "")
      if (NR > 1) printf "\\n"
      printf "%s", $0
    }'
}

# Portable flat JSON path reader using POSIX/BSD awk (returns value for target dot-path)
json_get_path() {
  local json_text="$1"
  local target_path="$2"
  printf '%s' "$json_text" | LC_ALL=C awk -v target="$target_path" '
    BEGIN {
      src = ""
    }
    {
      src = src $0 " "
    }
    END {
      n = length(src)
      pos = 1
      depth = 0
      expect_key = 0
      in_array[0] = 0
      cur_key[0] = ""
      have_key[0] = 0

      while (pos <= n) {
        c = substr(src, pos, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") {
          pos++
          continue
        }
        if (c == "{") {
          depth++
          in_array[depth] = 0
          expect_key = 1
          have_key[depth] = 0
          cur_key[depth] = ""
          pos++
          continue
        }
        if (c == "}") {
          depth--
          if (depth < 0) depth = 0
          expect_key = 0
          pos++
          continue
        }
        if (c == "[") {
          depth++
          in_array[depth] = 1
          expect_key = 0
          have_key[depth] = 0
          cur_key[depth] = ""
          pos++
          continue
        }
        if (c == "]") {
          depth--
          if (depth < 0) depth = 0
          expect_key = 0
          pos++
          continue
        }
        if (c == ",") {
          if (depth > 0 && in_array[depth] == 0) {
            expect_key = 1
            have_key[depth] = 0
          }
          pos++
          continue
        }
        if (c == ":") {
          expect_key = 0
          pos++
          continue
        }

        val = ""
        if (c == "\"") {
          pos++
          while (pos <= n) {
            ch = substr(src, pos, 1)
            if (ch == "\\") {
              pos++
              if (pos <= n) {
                esc = substr(src, pos, 1)
                if (esc == "n" || esc == "r") val = val " "
                else if (esc == "t") val = val "\t"
                else val = val esc
              }
              pos++
              continue
            }
            if (ch == "\"") {
              pos++
              break
            }
            val = val ch
            pos++
          }
        } else {
          start = pos
          while (pos <= n) {
            ch = substr(src, pos, 1)
            if (ch == "," || ch == "}" || ch == "]" || ch == " " || ch == "\t" || ch == "\n" || ch == "\r") break
            pos++
          }
          val = substr(src, start, pos - start)
          if (val == "null") val = ""
        }

        if (depth > 0 && in_array[depth] == 0) {
          if (expect_key == 1) {
            cur_key[depth] = val
            have_key[depth] = 1
            expect_key = 0
          } else if (have_key[depth] == 1) {
            full = ""
            for (d = 1; d <= depth; d++) {
              if (cur_key[d] != "") {
                full = (full == "" ? cur_key[d] : full "." cur_key[d])
              }
            }
            if (full == target) {
              printf "%s", val
              exit 0
            }
            have_key[depth] = 0
          }
        }
      }
    }
  '
}

# --- Classification Tables (mirrors src/data/*.mjs) ---

classify_region() {
  local code
  code="$(to_upper "$1")"
  case "$code" in
    ""|"XX"|"T1") printf 'unknown' ;;
    CN|HK|MO|RU|BY|KP|IR|SY|CU|VE|AF|SD|SS|MM|LY|YE|SO|CF|CD|ER|IQ|LB|NI|ZW)
      printf 'unsupported' ;;
    US|CA|GB|JP|SG|KR|TW|AU|NZ|DE|FR|NL|SE|CH|IE|ES|IT|PL|FI|NO|DK|BE|AT|PT|CZ|GR|HU|RO|BG|HR|SK|SI|EE|LV|LT|LU|MT|CY|IS|IL|IN|ID|MY|PH|TH|VN|BD|LK|NP|PK|BR|MX|AR|CL|CO|PE|CR|PA|UY|EC|DO|GT|ZA|NG|KE|EG|MA|GH|AE|SA|QA|KW|OM|BH|JO|TR|UA)
      printf 'supported' ;;
    *) printf 'unknown' ;;
  esac
}

is_relay_vps_asn() {
  local asn_num
  asn_num="$(printf '%s' "$1" | sed -E 's/^[Aa][Ss]//; s/[^0-9].*$//')"
  case "$asn_num" in
    25820|906|54574|54600|20473|14061|16509|14618|15169|396982|8075|63949|24940|16276|31898|45102|132203|9009|212238|60068|36352|53667|199524|917|3214|21859|60781|51167|49544) return 0 ;;
    *) return 1 ;;
  esac
}

classify_asn() {
  local raw_asn="$1"
  local org="$2"
  local isp="$3"
  local asn_num=""
  asn_num="$(printf '%s' "$raw_asn" | sed -E 's/^[Aa][Ss]//; s/[^0-9].*$//')"
  local label_lc
  label_lc="$(to_lower "$org $isp")"

  if printf '%s' "$label_lc" | grep -Eq '(^|[^a-z0-9_])(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|warp|cloudflare warp|tailscale|hide\.me|ipvanish)([^a-z0-9_]|$)'; then
    printf 'vpn'
    return
  fi

  case "$asn_num" in
    136787|209103|39351|206092|40021) printf 'vpn'; return ;;
    7922|33659|7015|7018|701|20115|10796|11351|11427|20001|22773|209|5650|6128|21928|20057|22394|6167|21949|16591|14593|4713|2516|17676|2518|17511|7473|4657|4773|2856|5089|5607|3320|3215|12322|3303|1221|812|577|852|3462|4766|9318|3786|4134|4837|9808|133357)
      printf 'residential'; return ;;
    3257|174|6939|1299|2914|6453|3356)
      printf 'transit'; return ;;
    16509|14618|15169|396982|8075|14061|20473|63949|24940|16276|31898|45102|132203|136907|9009|212238|60068|25820|906|54574|60781|28753|51167|12876|36352|13335|209242|46562|53667|398101|3223|49505|49981|62240|54600|21859|40676|46844|35916|63473|917|3214|138997|397373|398493|141039|199524|202425|49544|396356|47583|210644|50673|202053|8560|19318|36007|46606|139341|140061|209588|204957|62563|213230|398324)
      printf 'datacenter'; return ;;
  esac

  if printf '%s' "$label_lc" | grep -Eq '(^|[^a-z0-9_])(gtt communications|cogent|hurricane electric|arelion|level ?3)([^a-z0-9_]|$)'; then
    printf 'transit'
    return
  fi

  if printf '%s' "$label_lc" | grep -Eq '(^|[^a-z0-9_])(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|g-core|gcore|aeza|hostinger|kamatera|upcloud|ionos|interserver|serverius|i3d|clawcloud|greencloud|spartanhost|gthost|datapacket|v\.ps|hosting|cloud|datacenter|data center|vps|colocation|colo|dedicated server|server hosting|cloudways)([^a-z0-9_]|$)'; then
    printf 'datacenter'
    return
  fi

  if printf '%s' "$label_lc" | grep -Eq '(^|[^a-z0-9_])(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile|starlink)([^a-z0-9_]|$)'; then
    printf 'residential'
    return
  fi

  printf 'unknown'
}

classify_asn_high_conf() {
  local raw_asn="$1"
  local asn_num
  asn_num="$(printf '%s' "$raw_asn" | sed -E 's/^[Aa][Ss]//; s/[^0-9].*$//')"
  case "$asn_num" in
    136787|209103|39351|206092|40021) printf 'vpn'; return ;;
    7922|33659|7015|7018|701|20115|10796|11351|11427|20001|22773|209|5650|6128|21928|20057|22394|6167|21949|16591|14593|4713|2516|17676|2518|17511|7473|4657|4773|2856|5089|5607|3320|3215|12322|3303|1221|812|577|852|3462|4766|9318|3786|4134|4837|9808|133357)
      printf 'residential'; return ;;
    3257|174|6939|1299|2914|6453|3356)
      printf 'transit'; return ;;
    16509|14618|15169|396982|8075|14061|20473|63949|24940|16276|31898|45102|132203|136907|9009|212238|60068|25820|906|54574|60781|28753|51167|12876|36352|13335|209242|46562|53667|398101|3223|49505|49981|62240|54600|21859|40676|46844|35916|63473|917|3214|138997|397373|398493|141039|199524|202425|49544|396356|47583|210644|50673|202053|8560|19318|36007|46606|139341|140061|209588|204957|62563|213230|398324)
      printf 'datacenter'; return ;;
  esac
  printf 'unknown'
}

check_no_proxy_risk() {
  local raw="$1"
  NO_PROXY_BYPASSED=0
  NO_PROXY_MATCHED=""
  if [ -z "$raw" ]; then
    return
  fi
  local old_ifs="$IFS"
  local tok=""
  local had_noglob=0
  case "$-" in *f*) had_noglob=1 ;; esac
  set -f
  IFS=','
  for tok in $raw; do
    tok="$(to_lower "$(trim_str "$tok")")"
    [ -z "$tok" ] && continue
    if [ "$tok" = "*" ]; then
      NO_PROXY_BYPASSED=1
      NO_PROXY_MATCHED="${NO_PROXY_MATCHED:+$NO_PROXY_MATCHED, }*"
      continue
    fi
    local clean
    clean="$(printf '%s' "$tok" | sed -E 's/^(\*\.)?\.?//; s/:443$//')"
    case "$clean" in
      claude.ai|api.anthropic.com|anthropic.com|claude.com|claudeusercontent.com|assets-proxy.anthropic.com|console.anthropic.com|platform.claude.com)
        NO_PROXY_BYPASSED=1
        NO_PROXY_MATCHED="${NO_PROXY_MATCHED:+$NO_PROXY_MATCHED, }$tok"
        ;;
    esac
  done
  IFS="$old_ifs"
  [ "$had_noglob" -eq 0 ] && set +f
}

check_loopback_bypass() {
  local csv="$1"
  local excl_simple="${2:-0}"
  local has_lh=0
  local has_127=0
  [ "$excl_simple" = "1" ] && has_lh=1
  local old_ifs="$IFS"
  local tok=""
  local had_noglob=0
  case "$-" in *f*) had_noglob=1 ;; esac
  set -f
  IFS=',;'
  for tok in $csv; do
    tok="$(to_lower "$(trim_str "$tok")")"
    [ -z "$tok" ] && continue
    case "$tok" in
      '*') has_lh=1; has_127=1 ;;
      localhost|.localhost|'*.localhost'|'<local>') has_lh=1 ;;
      127.0.0.1|127.0.0.0/8|127.0.0.1/32|127/8|'127.*'|'127.0.0.*') has_127=1 ;;
    esac
  done
  IFS="$old_ifs"
  [ "$had_noglob" -eq 0 ] && set +f
  LOOP_MISSING_ITEMS=""
  [ "$has_lh" -ne 1 ] && LOOP_MISSING_ITEMS="localhost"
  [ "$has_127" -ne 1 ] && LOOP_MISSING_ITEMS="${LOOP_MISSING_ITEMS:+$LOOP_MISSING_ITEMS / }127.0.0.1"
  [ -n "$LOOP_MISSING_ITEMS" ]
}

normalize_proxy_hp() {
  local raw="$1"
  [ -z "$raw" ] && { printf ''; return; }
  printf '%s' "$raw" | sed -E 's#^[a-zA-Z][a-zA-Z0-9+.-]*://##; s#^[^/@]+@##; s#/.*$##; s#^\[([^]]+)\]#\1#' | tr '[:upper:]' '[:lower:]'
}

is_adjacent_loopback_dual_port() {
  local a="$1"
  local b="$2"
  local sa sb hpa hpb ha hb pa pb
  sa="$(printf '%s' "$a" | sed -nE 's#^([a-zA-Z][a-zA-Z0-9+.-]*)://.*#\1#p' | tr '[:upper:]' '[:lower:]')"
  sb="$(printf '%s' "$b" | sed -nE 's#^([a-zA-Z][a-zA-Z0-9+.-]*)://.*#\1#p' | tr '[:upper:]' '[:lower:]')"
  [ -z "$sa" ] && sa="http"
  [ -z "$sb" ] && sb="http"
  local diff_family=0
  case "$sa:$sb" in
    http:socks*|https:socks*|socks*:http|socks*:https) diff_family=1 ;;
  esac
  [ "$diff_family" -ne 1 ] && return 1
  hpa="$(normalize_proxy_hp "$a")"
  hpb="$(normalize_proxy_hp "$b")"
  ha="${hpa%:*}"; pa="${hpa##*:}"
  hb="${hpb%:*}"; pb="${hpb##*:}"
  case "$ha" in 127.0.0.1|localhost|::1) ;; *) return 1 ;; esac
  case "$hb" in 127.0.0.1|localhost|::1) ;; *) return 1 ;; esac
  case "$pa" in ''|*[!0-9]*) return 1 ;; esac
  case "$pb" in ''|*[!0-9]*) return 1 ;; esac
  local diff=$((pa - pb))
  [ "$diff" -eq 1 ] || [ "$diff" -eq -1 ]
}

# --- 1. Detect System & Terminal Proxy & TUN Routes ---

SYS_PROXY_ENABLED=0
SYS_PROXY_URL=""
SYS_PROXY_PAC=0
SYS_EXCLUDE_SIMPLE=0
SYS_EXCEPTIONS_CSV=""
TUN_ROUTE_ACTIVE=0
TUN_IFACE=""

detect_system_proxy() {
  SYS_PROXY_ENABLED=0
  SYS_PROXY_URL=""
  SYS_PROXY_PAC=0
  SYS_EXCLUDE_SIMPLE=0
  SYS_EXCEPTIONS_CSV=""
  if [ "$PLATFORM" = "darwin" ] && command -v scutil >/dev/null 2>&1; then
    local scutil_out http_en http_host http_port https_en https_host https_port socks_en socks_host socks_port pac_en excl_simple
    scutil_out="$(scutil --proxy 2>/dev/null || true)"
    http_en="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPEnable[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    http_host="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPProxy[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    http_port="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPPort[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    https_en="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPSEnable[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    https_host="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPSProxy[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    https_port="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*HTTPSPort[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    socks_en="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*SOCKSEnable[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    socks_host="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*SOCKSProxy[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    socks_port="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*SOCKSPort[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    pac_en="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*ProxyAutoConfigEnable[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    excl_simple="$(printf '%s\n' "$scutil_out" | awk -F': ' '/^[[:space:]]*ExcludeSimpleHostnames[[:space:]]*:/ {print $2; exit}' | tr -d '[:space:]')"
    SYS_EXCEPTIONS_CSV="$(printf '%s\n' "$scutil_out" | awk '
      /ExceptionsList[[:space:]]*:[[:space:]]*<array>/ { in_arr=1; next }
      in_arr && /\}/ { in_arr=0; next }
      in_arr && /^[[:space:]]*[0-9]+[[:space:]]*:/ {
        sub(/^[[:space:]]*[0-9]+[[:space:]]*:[[:space:]]*/, "")
        gsub(/[[:space:]]+$/, "")
        if ($0 != "") out = (out == "" ? $0 : out "," $0)
      }
      END { printf "%s", out }
    ')"

    if [ "$https_en" = "1" ] && [ -n "$https_host" ] && [ -n "$https_port" ]; then
      SYS_PROXY_URL="http://${https_host}:${https_port}"
    elif [ "$http_en" = "1" ] && [ -n "$http_host" ] && [ -n "$http_port" ]; then
      SYS_PROXY_URL="http://${http_host}:${http_port}"
    elif [ "$socks_en" = "1" ] && [ -n "$socks_host" ] && [ -n "$socks_port" ]; then
      SYS_PROXY_URL="socks5://${socks_host}:${socks_port}"
    fi
    [ "$pac_en" = "1" ] && SYS_PROXY_PAC=1
    [ "$excl_simple" = "1" ] && SYS_EXCLUDE_SIMPLE=1
    if [ -n "$SYS_PROXY_URL" ] || [ "$SYS_PROXY_PAC" -eq 1 ]; then
      SYS_PROXY_ENABLED=1
    fi
  elif [ "$PLATFORM" = "linux" ] && command -v gsettings >/dev/null 2>&1; then
    local gmode g_https_h g_https_p g_http_h g_http_p g_socks_h g_socks_p
    gmode="$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'[:space:]" || true)"
    if [ "$gmode" = "manual" ] || [ "$gmode" = "auto" ]; then
      g_https_h="$(gsettings get org.gnome.system.proxy.https host 2>/dev/null | tr -d "'[:space:]" || true)"
      g_https_p="$(gsettings get org.gnome.system.proxy.https port 2>/dev/null | tr -d "'[:space:]" || true)"
      g_http_h="$(gsettings get org.gnome.system.proxy.http host 2>/dev/null | tr -d "'[:space:]" || true)"
      g_http_p="$(gsettings get org.gnome.system.proxy.http port 2>/dev/null | tr -d "'[:space:]" || true)"
      g_socks_h="$(gsettings get org.gnome.system.proxy.socks host 2>/dev/null | tr -d "'[:space:]" || true)"
      g_socks_p="$(gsettings get org.gnome.system.proxy.socks port 2>/dev/null | tr -d "'[:space:]" || true)"
      SYS_EXCEPTIONS_CSV="$(gsettings get org.gnome.system.proxy ignore-hosts 2>/dev/null | tr -d "[]' " || true)"
      if [ -n "$g_https_h" ] && [ "${g_https_p:-0}" -gt 0 ] 2>/dev/null; then
        SYS_PROXY_URL="http://${g_https_h}:${g_https_p}"
      elif [ -n "$g_http_h" ] && [ "${g_http_p:-0}" -gt 0 ] 2>/dev/null; then
        SYS_PROXY_URL="http://${g_http_h}:${g_http_p}"
      elif [ -n "$g_socks_h" ] && [ "${g_socks_p:-0}" -gt 0 ] 2>/dev/null; then
        SYS_PROXY_URL="socks5://${g_socks_h}:${g_socks_p}"
      fi
      [ "$gmode" = "auto" ] && SYS_PROXY_PAC=1
      if [ -n "$SYS_PROXY_URL" ] || [ "$SYS_PROXY_PAC" -eq 1 ]; then
        SYS_PROXY_ENABLED=1
      fi
    fi
  fi
}

detect_system_proxy

# Read-only TUN route table detection ($4 is always Netif on macOS even when optional column 5 Expire is present)
# Requires full default route or paired split-default (0/1 + 128.0/1); partial 198.18.0.0/15 Fake-IP-only routes do NOT qualify.
detect_tun_route() {
  TUN_ROUTE_ACTIVE=0
  TUN_IFACE=""
  if [ "$PLATFORM" = "darwin" ] && command -v netstat >/dev/null 2>&1; then
    TUN_IFACE="$(netstat -rn -f inet 2>/dev/null | awk '
      BEGIN { def_set = 0; def_if = ""; h0 = ""; h128 = "" }
      NF >= 4 {
        if (($1 == "default" || $1 == "0.0.0.0/0") && index($3, "I") == 0) {
          if (!def_set) { def_set = 1; def_if = $4 }
        } else if (($1 == "0/1" || $1 == "0.0.0.0/1") && $4 ~ /^(u?tun[0-9]+|wg[0-9]+|ipsec[0-9]+|ppp[0-9]+)$/) {
          h0 = $4
        } else if (($1 == "128.0/1" || $1 == "128.0.0.0/1") && $4 ~ /^(u?tun[0-9]+|wg[0-9]+|ipsec[0-9]+|ppp[0-9]+)$/) {
          h128 = $4
        }
      }
      END {
        if (h0 != "" && h128 != "") print h0
        else if (def_if ~ /^(u?tun[0-9]+|wg[0-9]+|ipsec[0-9]+|ppp[0-9]+)$/) print def_if
      }
    ' || true)"
    [ -n "$TUN_IFACE" ] && TUN_ROUTE_ACTIVE=1
  elif [ "$PLATFORM" = "linux" ] && command -v ip >/dev/null 2>&1; then
    TUN_IFACE="$(ip -4 route show 2>/dev/null | awk '
      BEGIN { best_m = -1; best_if = ""; h0 = ""; h128 = "" }
      ($1 == "default" || $1 == "0.0.0.0/0" || $1 == "0.0.0.0/1" || $1 == "128.0.0.0/1") {
        dev = ""; met = 0
        for (i = 1; i < NF; i++) {
          if ($i == "dev") dev = $(i+1)
          if ($i == "metric") met = $(i+1) + 0
        }
        if (dev == "") next
        if ($1 == "default" || $1 == "0.0.0.0/0") {
          if (best_m < 0 || met < best_m) { best_m = met; best_if = dev }
        } else if ($1 == "0.0.0.0/1" && dev ~ /^(u?tun|tap|wg|singbox|mihomo|Meta|clash|tailscale)/) {
          h0 = dev
        } else if ($1 == "128.0.0.0/1" && dev ~ /^(u?tun|tap|wg|singbox|mihomo|Meta|clash|tailscale)/) {
          h128 = dev
        }
      }
      END {
        if (h0 != "" && h128 != "") print h0
        else if (best_if ~ /^(u?tun|tap|wg|singbox|mihomo|Meta|clash|tailscale)/) print best_if
      }
    ' || true)"
    [ -n "$TUN_IFACE" ] && TUN_ROUTE_ACTIVE=1
  fi
}

detect_tun_route

ENV_HTTPS_PROXY="${HTTPS_PROXY:-${https_proxy:-}}"
ENV_HTTP_PROXY="${HTTP_PROXY:-${http_proxy:-}}"
ENV_ALL_PROXY="${ALL_PROXY:-${all_proxy:-}}"
ENV_NO_PROXY="${NO_PROXY:-${no_proxy:-}}"
ENV_RAW_PRIMARY="${ENV_HTTPS_PROXY:-${ENV_ALL_PROXY:-${ENV_HTTP_PROXY:-}}}"
ENV_PROXY_ENABLED=0
[ -n "$ENV_RAW_PRIMARY" ] && ENV_PROXY_ENABLED=1

ENV_CONFLICTS=""
[ -n "${HTTPS_PROXY:-}" ] && [ -n "${https_proxy:-}" ] && [ "$(normalize_proxy_hp "$HTTPS_PROXY")" != "$(normalize_proxy_hp "$https_proxy")" ] && ENV_CONFLICTS="${ENV_CONFLICTS:+$ENV_CONFLICTS, }HTTPS_PROXY vs https_proxy"
[ -n "${HTTP_PROXY:-}" ] && [ -n "${http_proxy:-}" ] && [ "$(normalize_proxy_hp "$HTTP_PROXY")" != "$(normalize_proxy_hp "$http_proxy")" ] && ENV_CONFLICTS="${ENV_CONFLICTS:+$ENV_CONFLICTS, }HTTP_PROXY vs http_proxy"
[ -n "${ALL_PROXY:-}" ] && [ -n "${all_proxy:-}" ] && [ "$(normalize_proxy_hp "$ALL_PROXY")" != "$(normalize_proxy_hp "$all_proxy")" ] && ENV_CONFLICTS="${ENV_CONFLICTS:+$ENV_CONFLICTS, }ALL_PROXY vs all_proxy"
if [ -n "$ENV_HTTPS_PROXY" ] && [ -n "$ENV_ALL_PROXY" ] && [ "$(normalize_proxy_hp "$ENV_HTTPS_PROXY")" != "$(normalize_proxy_hp "$ENV_ALL_PROXY")" ]; then
  if ! is_adjacent_loopback_dual_port "$ENV_HTTPS_PROXY" "$ENV_ALL_PROXY"; then
    ENV_CONFLICTS="${ENV_CONFLICTS:+$ENV_CONFLICTS, }HTTPS_PROXY vs ALL_PROXY"
  fi
fi

LOOPBACK_MISSING=0
LOOPBACK_SOURCES=""
LOOPBACK_MISSING_ITEMS=""
LOOP_MISS_LH=0
LOOP_MISS_127=0
if [ "$SYS_PROXY_ENABLED" -eq 1 ] && [ "$SYS_PROXY_PAC" -ne 1 ]; then
  if check_loopback_bypass "$SYS_EXCEPTIONS_CSV" "$SYS_EXCLUDE_SIMPLE"; then
    LOOPBACK_MISSING=1
    LOOPBACK_SOURCES="system"
    case "$LOOP_MISSING_ITEMS" in *localhost*) LOOP_MISS_LH=1 ;; esac
    case "$LOOP_MISSING_ITEMS" in *127.0.0.1*) LOOP_MISS_127=1 ;; esac
  fi
fi
if [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  if check_loopback_bypass "$ENV_NO_PROXY"; then
    LOOPBACK_MISSING=1
    LOOPBACK_SOURCES="${LOOPBACK_SOURCES:+$LOOPBACK_SOURCES, }env"
    case "$LOOP_MISSING_ITEMS" in *localhost*) LOOP_MISS_LH=1 ;; esac
    case "$LOOP_MISSING_ITEMS" in *127.0.0.1*) LOOP_MISS_127=1 ;; esac
  fi
fi
[ "$LOOP_MISS_LH" -eq 1 ] && LOOPBACK_MISSING_ITEMS="localhost"
[ "$LOOP_MISS_127" -eq 1 ] && LOOPBACK_MISSING_ITEMS="${LOOPBACK_MISSING_ITEMS:+$LOOPBACK_MISSING_ITEMS / }127.0.0.1"

ENV_PRIMARY_SAFE="$(redact_proxy_url "$ENV_RAW_PRIMARY")"
SYS_URL_SAFE="$(redact_proxy_url "$SYS_PROXY_URL")"

check_no_proxy_risk "$ENV_NO_PROXY"

US_SEP="$(printf '\037')"

# Reusable 74-column CJK-accurate Unicode box renderer (reads US_SEP-delimited instructions from stdin)
render_box_stream() {
  local b_pass="正常" b_warn="注意" b_fail="高危" b_info="提示" b_skip="跳过"
  if [ "$LANG_MODE" = "en" ]; then
    b_pass="PASS"; b_warn="WARN"; b_fail="FAIL"; b_info="INFO"; b_skip="SKIP"
  fi
  LC_ALL=C awk \
    -v use_color="$([ "$NO_COLOR_MODE" -eq 1 ] && echo 0 || echo 1)" \
    -v b_pass="$b_pass" -v b_warn="$b_warn" -v b_fail="$b_fail" -v b_info="$b_info" -v b_skip="$b_skip" '
BEGIN {
  BOX_W = 74
  INNER_W = 70
  for (i = 0; i < 256; i++) {
    ch = sprintf("%c", i)
    ord[ch] = i
  }
  if (use_color == 1) {
    C_RST = "\033[0m"
    C_BOLD = "\033[1m"
    C_DIM = "\033[2m"
    C_RED = "\033[31m"
    C_GRN = "\033[32m"
    C_YLW = "\033[33m"
    C_CYN = "\033[36m"
    C_GRY = "\033[90m"
    C_WHT = "\033[97m"
  } else {
    C_RST=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GRN=""; C_YLW=""; C_CYN=""; C_GRY=""; C_WHT=""
  }

  h_bar = ""
  for (i = 0; i < BOX_W - 2; i++) h_bar = h_bar "─"
  TOP_BORDER = C_GRY "╭" h_bar "╮" C_RST
  MID_BORDER = C_GRY "├" h_bar "┤" C_RST
  BOT_BORDER = C_GRY "╰" h_bar "╯" C_RST

  print TOP_BORDER
}

function is_wide(cp) {
  return ( \
    (cp >= 4352 && cp <= 4447) || \
    cp == 9001 || cp == 9002 || \
    (cp >= 11904 && cp <= 12350) || \
    (cp >= 12352 && cp <= 13311) || \
    (cp >= 13312 && cp <= 19903) || \
    (cp >= 19968 && cp <= 40959) || \
    (cp >= 40960 && cp <= 42191) || \
    (cp >= 44032 && cp <= 55203) || \
    (cp >= 63744 && cp <= 64255) || \
    (cp >= 65040 && cp <= 65049) || \
    (cp >= 65072 && cp <= 65135) || \
    (cp >= 65281 && cp <= 65376) || \
    (cp >= 65504 && cp <= 65510) || \
    (cp >= 131072 && cp <= 196605) || \
    (cp >= 196608 && cp <= 262141) \
  )
}

function is_zero_w(cp) {
  return ((cp >= 768 && cp <= 879) || (cp >= 8203 && cp <= 8205) || cp == 65038 || cp == 65039)
}

function disp_w(s,   clean, n, i, b, cp, w, b2, b3, b4) {
  clean = s
  gsub(/\033\[[0-9;]*m/, "", clean)
  n = length(clean)
  i = 1
  w = 0
  while (i <= n) {
    b = ord[substr(clean, i, 1)]
    if (b < 128) {
      cp = b; i += 1
    } else if (b >= 192 && b < 224 && i + 1 <= n) {
      b2 = ord[substr(clean, i + 1, 1)]
      cp = (b - 192) * 64 + (b2 - 128)
      i += 2
    } else if (b >= 224 && b < 240 && i + 2 <= n) {
      b2 = ord[substr(clean, i + 1, 1)]
      b3 = ord[substr(clean, i + 2, 1)]
      cp = (b - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128)
      i += 3
    } else if (b >= 240 && b < 248 && i + 3 <= n) {
      b2 = ord[substr(clean, i + 1, 1)]
      b3 = ord[substr(clean, i + 2, 1)]
      b4 = ord[substr(clean, i + 3, 1)]
      cp = (b - 240) * 262144 + (b2 - 128) * 4096 + (b3 - 128) * 64 + (b4 - 128)
      i += 4
    } else {
      cp = b; i += 1
    }
    if (!is_zero_w(cp)) {
      w += (is_wide(cp) ? 2 : 1)
    }
  }
  return w
}

function trunc_w(s, max_w,   n, i, b, cp, w, cw, ch, acc) {
  if (disp_w(s) <= max_w) return s
  n = length(s)
  i = 1; w = 0; acc = ""
  while (i <= n) {
    b = ord[substr(s, i, 1)]
    if (b < 128) {
      ch = substr(s, i, 1); cp = b; i += 1
    } else if (b >= 192 && b < 224 && i + 1 <= n) {
      ch = substr(s, i, 2)
      cp = (b - 192) * 64 + (ord[substr(s, i + 1, 1)] - 128)
      i += 2
    } else if (b >= 224 && b < 240 && i + 2 <= n) {
      ch = substr(s, i, 3)
      cp = (b - 224) * 4096 + (ord[substr(s, i + 1, 1)] - 128) * 64 + (ord[substr(s, i + 2, 1)] - 128)
      i += 3
    } else if (b >= 240 && b < 248 && i + 3 <= n) {
      ch = substr(s, i, 4)
      cp = (b - 240) * 262144 + (ord[substr(s, i + 1, 1)] - 128) * 4096 + (ord[substr(s, i + 2, 1)] - 128) * 64 + (ord[substr(s, i + 3, 1)] - 128)
      i += 4
    } else {
      ch = substr(s, i, 1); cp = b; i += 1
    }
    cw = is_zero_w(cp) ? 0 : (is_wide(cp) ? 2 : 1)
    if (w + cw > max_w - 1) return acc "…"
    acc = acc ch
    w += cw
  }
  return acc
}

function pad_r(s, target,   w, sp, k) {
  w = disp_w(s)
  if (w >= target) return s
  sp = ""
  for (k = 0; k < target - w; k++) sp = sp " "
  return s sp
}

function pad_l(s, target,   w, sp, k) {
  w = disp_w(s)
  if (w >= target) return s
  sp = ""
  for (k = 0; k < target - w; k++) sp = sp " "
  return sp s
}

function push_line(content) {
  printf "%s %s %s\n", C_GRY "│" C_RST, pad_r(content, INNER_W), C_GRY "│" C_RST
}

function is_no_line_start(ch) {
  return (ch == "。" || ch == "，" || ch == "、" || ch == "；" || ch == "：" || ch == "！" || ch == "？" || ch == "）" || ch == "》" || ch == "】" || ch == "」" || ch == "』" || ch == "”" || ch == "’" || ch == "." || ch == "," || ch == ";" || ch == ":" || ch == "!" || ch == "?" || ch == ")")
}

function is_ascii_word(ch) {
  return (ch ~ /^[A-Za-z0-9._-]$/)
}

function wrap_emit(text, max_w, prefix, color_open, color_close, cont_prefix,   n, i, b, cp, ch, cw, c_len, c_ch, c_cw, cur_w, ls_idx, ws_idx, word_w, k, pop_cnt, mv_len, mv_ch, mv_cw, rem_len, rem_ch, rem_cw, rem_w, hd_str, active_p, emitted) {
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", text)
  if (text == "") return
  if (cont_prefix == "") cont_prefix = prefix
  n = length(text)
  i = 1; c_len = 0; cur_w = 0; emitted = 0
  while (i <= n) {
    b = ord[substr(text, i, 1)]
    if (b < 128) {
      ch = substr(text, i, 1); cp = b; i += 1
    } else if (b >= 192 && b < 224 && i + 1 <= n) {
      ch = substr(text, i, 2)
      cp = (b - 192) * 64 + (ord[substr(text, i + 1, 1)] - 128)
      i += 2
    } else if (b >= 224 && b < 240 && i + 2 <= n) {
      ch = substr(text, i, 3)
      cp = (b - 224) * 4096 + (ord[substr(text, i + 1, 1)] - 128) * 64 + (ord[substr(text, i + 2, 1)] - 128)
      i += 3
    } else if (b >= 240 && b < 248 && i + 3 <= n) {
      ch = substr(text, i, 4)
      cp = (b - 240) * 262144 + (ord[substr(text, i + 1, 1)] - 128) * 4096 + (ord[substr(text, i + 2, 1)] - 128) * 64 + (ord[substr(text, i + 3, 1)] - 128)
      i += 4
    } else {
      ch = substr(text, i, 1); cp = b; i += 1
    }
    cw = is_zero_w(cp) ? 0 : (is_wide(cp) ? 2 : 1)
    if (cur_w + cw > max_w) {
      ls_idx = 0
      for (k = c_len; k >= 1; k--) {
        if (c_ch[k] == " ") { ls_idx = k; break }
      }
      if (ls_idx > int(c_len * 0.72) && ch != " " && !is_no_line_start(ch)) {
        hd_str = ""
        for (k = 1; k < ls_idx; k++) hd_str = hd_str c_ch[k]
        gsub(/[[:space:]]+$/, "", hd_str)
        active_p = (emitted ? cont_prefix : prefix)
        push_line(active_p color_open hd_str color_close)
        emitted = 1
        rem_len = 0; rem_w = 0
        for (k = ls_idx + 1; k <= c_len; k++) {
          rem_len++; rem_ch[rem_len] = c_ch[k]; rem_cw[rem_len] = c_cw[k]; rem_w += c_cw[k]
        }
        rem_len++; rem_ch[rem_len] = ch; rem_cw[rem_len] = cw; rem_w += cw
        c_len = rem_len; cur_w = rem_w
        for (k = 1; k <= c_len; k++) { c_ch[k] = rem_ch[k]; c_cw[k] = rem_cw[k] }
      } else if (is_ascii_word(ch) && c_len >= 2 && is_ascii_word(c_ch[c_len])) {
        ws_idx = c_len
        while (ws_idx > 1 && is_ascii_word(c_ch[ws_idx - 1])) ws_idx--
        word_w = 0
        for (k = ws_idx; k <= c_len; k++) word_w += c_cw[k]
        if (ws_idx > 1 && word_w + cw <= int(max_w * 0.45)) {
          hd_str = ""
          for (k = 1; k < ws_idx; k++) hd_str = hd_str c_ch[k]
          gsub(/[[:space:]]+$/, "", hd_str)
          if (hd_str != "") {
            active_p = (emitted ? cont_prefix : prefix)
            push_line(active_p color_open hd_str color_close)
            emitted = 1
          }
          rem_len = 0; rem_w = 0
          for (k = ws_idx; k <= c_len; k++) {
            rem_len++; rem_ch[rem_len] = c_ch[k]; rem_cw[rem_len] = c_cw[k]; rem_w += c_cw[k]
          }
          rem_len++; rem_ch[rem_len] = ch; rem_cw[rem_len] = cw; rem_w += cw
          c_len = rem_len; cur_w = rem_w
          for (k = 1; k <= c_len; k++) { c_ch[k] = rem_ch[k]; c_cw[k] = rem_cw[k] }
        } else {
          hd_str = ""
          for (k = 1; k <= c_len; k++) hd_str = hd_str c_ch[k]
          active_p = (emitted ? cont_prefix : prefix)
          push_line(active_p color_open hd_str color_close)
          emitted = 1
          c_len = 1; c_ch[1] = ch; c_cw[1] = cw; cur_w = cw
        }
      } else if (is_no_line_start(ch) && c_len >= 2) {
        pop_cnt = 0; mv_len = 0
        while (c_len > 1 && is_no_line_start(c_ch[c_len]) && pop_cnt < 4) {
          mv_len++; mv_ch[mv_len] = c_ch[c_len]; mv_cw[mv_len] = c_cw[c_len]
          c_len--; pop_cnt++
        }
        if (c_len >= 1 && c_ch[c_len] != " ") {
          mv_len++; mv_ch[mv_len] = c_ch[c_len]; mv_cw[mv_len] = c_cw[c_len]
          c_len--
          if (is_ascii_word(mv_ch[mv_len])) {
            while (c_len > 1 && mv_len < int(max_w * 0.45) && is_ascii_word(c_ch[c_len])) {
              mv_len++; mv_ch[mv_len] = c_ch[c_len]; mv_cw[mv_len] = c_cw[c_len]
              c_len--
            }
          }
        }
        if (c_len > 0) {
          while (c_len > 0 && c_ch[c_len] == " ") c_len--
          hd_str = ""
          for (k = 1; k <= c_len; k++) hd_str = hd_str c_ch[k]
          if (hd_str != "") {
            active_p = (emitted ? cont_prefix : prefix)
            push_line(active_p color_open hd_str color_close)
            emitted = 1
          }
          c_len = 0; cur_w = 0
          for (k = mv_len; k >= 1; k--) {
            c_len++; c_ch[c_len] = mv_ch[k]; c_cw[c_len] = mv_cw[k]; cur_w += mv_cw[k]
          }
          c_len++; c_ch[c_len] = ch; c_cw[c_len] = cw; cur_w += cw
        } else {
          for (k = mv_len; k >= 1; k--) {
            c_len++; c_ch[c_len] = mv_ch[k]; c_cw[c_len] = mv_cw[k]
          }
          hd_str = ""
          for (k = 1; k <= c_len; k++) hd_str = hd_str c_ch[k]
          active_p = (emitted ? cont_prefix : prefix)
          push_line(active_p color_open hd_str color_close)
          emitted = 1
          c_len = 1; c_ch[1] = ch; c_cw[1] = cw; cur_w = cw
        }
      } else {
        hd_str = ""
        for (k = 1; k <= c_len; k++) hd_str = hd_str c_ch[k]
        active_p = (emitted ? cont_prefix : prefix)
        push_line(active_p color_open hd_str color_close)
        emitted = 1
        if (ch == " ") {
          c_len = 0; cur_w = 0
        } else {
          c_len = 1; c_ch[1] = ch; c_cw[1] = cw; cur_w = cw
        }
      }
    } else {
      c_len++
      c_ch[c_len] = ch
      c_cw[c_len] = cw
      cur_w += cw
    }
  }
  if (c_len > 0) {
    hd_str = ""
    for (k = 1; k <= c_len; k++) hd_str = hd_str c_ch[k]
    active_p = (emitted ? cont_prefix : prefix)
    push_line(active_p color_open hd_str color_close)
  }
}

function sev_color(st) {
  if (st == "pass") return C_GRN
  if (st == "warn") return C_YLW
  if (st == "fail") return C_RED
  if (st == "skip") return C_DIM
  return C_CYN
}

function sev_glyph(st) {
  if (st == "pass") return "●"
  if (st == "warn") return "▲"
  if (st == "fail") return "✖"
  return "○"
}

function sev_badge(st) {
  if (st == "pass") return b_pass
  if (st == "warn") return b_warn
  if (st == "fail") return b_fail
  if (st == "skip") return b_skip
  return b_info
}

{
  split($0, f, "\037")
  kind = f[1]
  if (kind == "SEP") {
    print MID_BORDER
  } else if (kind == "BLANK") {
    push_line("")
  } else if (kind == "HEADER") {
    left = C_BOLD C_WHT f[2] C_RST
    right = C_DIM f[3] C_RST
    gap = INNER_W - disp_w(f[2]) - disp_w(f[3])
    if (gap < 1) gap = 1
    sp = ""
    for (k = 0; k < gap; k++) sp = sp " "
    push_line(left sp right)
  } else if (kind == "DIM") {
    push_line(C_DIM trunc_w(f[2], INNER_W) C_RST)
  } else if (kind == "BOLD") {
    push_line(C_BOLD f[2] C_RST)
  } else if (kind == "STATUS_LINE") {
    st = f[2]; msg = f[3]
    sc = sev_color(st); gl = sev_glyph(st)
    max_m = INNER_W - disp_w(gl " ")
    push_line(sc gl C_RST " " sc C_BOLD trunc_w(msg, max_m) C_RST)
  } else if (kind == "GLYPH_LINE") {
    st = f[2]; msg = f[3]
    sc = sev_color(st); gl = sev_glyph(st)
    wrap_emit(msg, INNER_W - 2, sc gl C_RST " ", "", "", "  ")
  } else if (kind == "DIM_GLYPH") {
    st = f[2]; msg = f[3]
    sc = sev_color(st); gl = sev_glyph(st)
    wrap_emit(msg, INNER_W - 2, sc gl C_RST " ", C_DIM, C_RST, "  ")
  } else if (kind == "CYAN_GLYPH") {
    wrap_emit(f[2], INNER_W - 2, C_CYN "○ " C_RST, C_CYN, C_RST, "  ")
  } else if (kind == "WARN_WRAP") {
    wrap_emit(f[2], INNER_W - 2, C_YLW "▲ " C_RST, C_YLW, C_RST, "  ")
  } else if (kind == "WRAP_CYAN") {
    wrap_emit(f[2], INNER_W - 2, C_CYN "▸ " C_RST, C_CYN, C_RST, "  ")
  } else if (kind == "VERDICT") {
    st = f[2]; msg = f[3]
    sc = sev_color(st)
    push_line(sc trunc_w(msg, INNER_W) C_RST)
  } else if (kind == "TAG_ROW") {
    st = f[2]; tag = "[" f[3] "]"; path_txt = f[4]
    sc = sev_color(st)
    max_p = INNER_W - disp_w(tag " ")
    push_line(sc tag C_RST " " trunc_w(path_txt, max_p))
  } else if (kind == "META") {
    split(f[2], m, ": ")
    prefix_plain = m[1] ": "
    rest_plain = substr(f[2], length(prefix_plain) + 1)
    max_r = INNER_W - disp_w(prefix_plain)
    push_line(C_DIM prefix_plain C_RST trunc_w(rest_plain, max_r))
  } else if (kind == "SCORE") {
    sc_label = f[2]
    sc_raw = f[3]
    sc_val = sc_raw + 0
    sc_grade = f[4]
    sc_verdict = f[5]
    if (sc_raw == "--" || sc_grade == "unscored") {
      bar_e = ""
      for (k = 0; k < 16; k++) bar_e = bar_e "░"
      gc = (sc_grade == "high_risk" ? C_RED : C_YLW)
      push_line(C_BOLD sc_label C_RST ": " C_DIM C_BOLD " -- / 100" C_RST "  " C_GRY bar_e C_RST "  " gc C_BOLD sc_verdict C_RST)
    } else {
      gc = (sc_grade == "low_risk" ? C_GRN : (sc_grade == "high_risk" ? C_RED : C_YLW))
      filled = int((sc_val / 100) * 16 + 0.5)
      empty = 16 - filled
      bar_f = ""; bar_e = ""
      for (k = 0; k < filled; k++) bar_f = bar_f "█"
      for (k = 0; k < empty; k++) bar_e = bar_e "░"
      score_txt = pad_l(sc_val "", 3) " / 100"
      push_line(C_BOLD sc_label C_RST ": " gc C_BOLD score_txt C_RST "  " gc bar_f C_RST C_GRY bar_e C_RST "  " gc C_BOLD sc_verdict C_RST)
    }
  } else if (kind == "ROW") {
    st = f[2]; lbl = f[3]; val = f[4]
    sc = sev_color(st)
    gl = sev_glyph(st)
    bd = pad_r(sev_badge(st), 4)
    lbl_p = pad_r(lbl, 20)
    prefix_w = disp_w(gl " " bd "  " lbl_p "  ")
    val_t = trunc_w(val, INNER_W - prefix_w)
    push_line(sc gl C_RST " " sc bd C_RST "  " lbl_p "  " val_t)
  } else if (kind == "FINDING") {
    f_sev = f[3]; f_pts = f[4] + 0; f_title = f[5]; f_detail = f[6]; f_fix = f[7]
    sc = sev_color(f_sev)
    gl = sev_glyph(f_sev)
    ded_plain = (f_pts > 0 ? " (-" f_pts ")" : "")
    max_t = INNER_W - disp_w(gl " " ded_plain)
    title_t = trunc_w(f_title, max_t)
    ded_col = (f_pts > 0 ? C_DIM ded_plain C_RST : "")
    push_line(sc gl C_RST " " C_BOLD title_t C_RST ded_col)
    if (f_detail != "") {
      wrap_emit(f_detail, INNER_W - 2, "  ", C_DIM, C_RST)
    }
    if (f_fix != "") {
      wrap_emit("▸ " f_fix, INNER_W - 2, "  ", C_CYN, C_RST, "    ")
    }
  } else if (kind == "WRAP_DIM") {
    wrap_emit(f[2], INNER_W, "", C_DIM, C_RST)
  } else if (kind == "BULLET_DIM") {
    wrap_emit(f[2], INNER_W - 2, "• ", C_DIM, C_RST, "  ")
  } else if (kind == "CMD_DIM") {
    wrap_emit(f[2], INNER_W - 2, "› ", C_DIM, C_RST, "  ")
  }
}

END {
  print BOT_BORDER
}
'
}

RESIDUE_KEYS_CSV=""
RESIDUE_KEY_COUNT=0
RESIDUE_TELEM_ROWS=""
RESIDUE_TELEM_HITS=0
RESIDUE_OSCRED_ROWS=""
RESIDUE_OSCRED_HITS=0
RESIDUE_DESKTOP_ROWS=""
RESIDUE_DESKTOP_HITS=0
RESIDUE_DESKTOP_HIT_NAMES=""
RESIDUE_DESKTOP_EMPTY_NAMES=""
RESIDUE_DESKTOP_UNKNOWN_NAMES=""
RESIDUE_HIGH_RISK_COUNT=0
RESIDUE_HAS_RESIDUE=0
RESIDUE_STATUS="pass"
RESIDUE_TAGS_CSV=""
RESIDUE_MISSING=""

add_residue_missing() {
  case ", ${RESIDUE_MISSING}, " in *", $1, "*) return ;; esac
  RESIDUE_MISSING="${RESIDUE_MISSING:+$RESIDUE_MISSING, }$1"
}

is_path_parent_traversable() {
  local target="$1"
  local p="${target%/*}"
  while [ ! -d "$p" ] && [ "$p" != "$HOME" ] && [ -n "$p" ] && [ "$p" != "/" ]; do
    p="${p%/*}"
  done
  [ -x "$p" ]
}

# Fast (<30ms), 100% read-only local account & device fingerprint residue check.
# NEVER outputs secret values, UUIDs, emails, or tokens; macOS Keychain omits -w (no password prompt).
run_residue_quick_check() {
  RESIDUE_KEYS_CSV=""
  RESIDUE_KEY_COUNT=0
  RESIDUE_TELEM_ROWS=""
  RESIDUE_TELEM_HITS=0
  RESIDUE_OSCRED_ROWS=""
  RESIDUE_OSCRED_HITS=0
  RESIDUE_DESKTOP_ROWS=""
  RESIDUE_DESKTOP_HITS=0
  RESIDUE_DESKTOP_HIT_NAMES=""
  RESIDUE_DESKTOP_EMPTY_NAMES=""
  RESIDUE_DESKTOP_UNKNOWN_NAMES=""
  RESIDUE_HIGH_RISK_COUNT=0
  RESIDUE_HAS_RESIDUE=0
  RESIDUE_STATUS="pass"
  RESIDUE_TAGS_CSV=""
  RESIDUE_MISSING=""

  # 1. Persistent top-level tracking key NAMES in ~/.claude.json & ~/.claude.ai.json (brace-depth aware, values never emitted)
  local cj_files="" cj_cand=""
  for cj_cand in "${HOME}/.claude.json" "${HOME}/.claude.ai.json"; do
    if ! is_path_parent_traversable "$cj_cand"; then
      add_residue_missing tracking_keys
    elif [ -d "$cj_cand" ] || { [ -e "$cj_cand" ] && [ ! -r "$cj_cand" ]; }; then
      add_residue_missing tracking_keys
    elif [ -r "$cj_cand" ]; then
      cj_files="${cj_files:+$cj_files
}${cj_cand}"
    fi
  done
  if [ -n "$cj_files" ]; then
    local found_keys=""
    found_keys="$(
      local f=""
      while IFS= read -r f; do
        [ -z "$f" ] && continue
        LC_ALL=C awk '
          BEGIN {
            keys[1] = "userID"
            keys[2] = "anonymousId"
            keys[3] = "machineID"
            keys[4] = "oauthAccount"
            keys[5] = "firstStartTime"
            keys[6] = "cachedStatsigGates"
            keys[7] = "cachedGrowthBookFeatures"
            for (k_i = 1; k_i <= 7; k_i++) want[keys[k_i]] = 1
            depth = 0
            done_root = 0
            in_str = 0
            esc = 0
            expect = "root"
            cap_key = 0
            cur_str = ""
            cur_key = ""
            val_mode = ""
            val_key = ""
            val_nonempty = 0
            prim = ""
          }
          function finish_prim() {
            if (want[cur_key] && prim != "" && prim != "null") found[cur_key] = 1
            prim = ""
          }
          {
            if (done_root) next
            line = $0 "\n"
            n = length(line)
            for (i = 1; i <= n; i++) {
              ch = substr(line, i, 1)
              if (in_str) {
                if (esc) {
                  esc = 0
                  if (cap_key && length(cur_str) < 40) cur_str = cur_str ch
                  else if (val_mode == "str" && depth == 1) val_nonempty = 1
                } else if (ch == "\\") {
                  esc = 1
                } else if (ch == "\"") {
                  in_str = 0
                  if (cap_key) {
                    cur_key = cur_str
                    cap_key = 0
                    expect = "colon"
                  } else if (val_mode == "str" && depth == 1) {
                    if (val_nonempty && val_key != "") found[val_key] = 1
                    val_mode = ""; val_key = ""; expect = "comma"
                  }
                } else {
                  if (cap_key && length(cur_str) < 40) cur_str = cur_str ch
                  else if (val_mode == "str" && depth == 1) val_nonempty = 1
                }
                continue
              }
              if (ch == " " || ch == "\t" || ch == "\r" || ch == "\n") {
                if (depth == 1 && expect == "prim") {
                  finish_prim()
                  expect = "comma"
                }
                continue
              }
              if (depth == 0) {
                if (ch == "{") {
                  depth = 1; expect = "key"
                } else {
                  done_root = 1; break
                }
              } else if (depth == 1) {
                if (expect == "key") {
                  if (ch == "\"") {
                    in_str = 1; cap_key = 1; cur_str = ""
                  } else if (ch == "}") {
                    depth = 0; done_root = 1; break
                  }
                } else if (expect == "colon") {
                  if (ch == ":") expect = "val"
                } else if (expect == "val") {
                  if (ch == "\"") {
                    in_str = 1; cap_key = 0
                    if (want[cur_key]) {
                      val_mode = "str"; val_key = cur_key; val_nonempty = 0
                    } else {
                      expect = "comma"
                    }
                  } else if (ch == "{" || ch == "[") {
                    depth = 2
                    if (want[cur_key]) {
                      val_mode = (ch == "{" ? "obj" : "arr")
                      val_key = cur_key; val_nonempty = 0
                    } else {
                      expect = "comma"
                    }
                  } else {
                    expect = "prim"; prim = ch
                  }
                } else if (expect == "prim") {
                  if (ch == ",") {
                    finish_prim(); expect = "key"
                  } else if (ch == "}") {
                    finish_prim(); depth = 0; done_root = 1; break
                  } else if (length(prim) < 16) {
                    prim = prim ch
                  }
                } else if (expect == "comma") {
                  if (ch == ",") expect = "key"
                  else if (ch == "}") {
                    depth = 0; done_root = 1; break
                  }
                }
              } else {
                if (depth == 2 && val_mode == "obj" && ch != "}") val_nonempty = 1
                if (depth == 2 && val_mode == "arr" && ch != "]") val_nonempty = 1
                if (ch == "\"") {
                  in_str = 1; cap_key = 0
                } else if (ch == "{" || ch == "[") {
                  depth++
                } else if (ch == "}" || ch == "]") {
                  depth--
                  if (depth == 1) {
                    if (val_mode == "obj" || val_mode == "arr") {
                      if (val_nonempty && val_key != "") found[val_key] = 1
                      val_mode = ""; val_key = ""
                    }
                    expect = "comma"
                  }
                }
              }
            }
          }
          END {
            if (depth == 1 && expect == "prim") finish_prim()
            if ((val_mode == "str" || val_mode == "obj" || val_mode == "arr") && val_nonempty && val_key != "") found[val_key] = 1
            for (k_i = 1; k_i <= 7; k_i++) {
              if (found[keys[k_i]]) print keys[k_i]
            }
          }
        ' "$f" 2>/dev/null || true
      done <<EOF_CJ_FILES
$cj_files
EOF_CJ_FILES
    )"
    if [ -n "$found_keys" ]; then
      local ordered_keys=""
      local k=""
      for k in userID anonymousId machineID oauthAccount firstStartTime cachedStatsigGates cachedGrowthBookFeatures; do
        if printf '%s\n' "$found_keys" | grep -qx "$k"; then
          ordered_keys="${ordered_keys:+$ordered_keys, }${k}"
          RESIDUE_KEY_COUNT=$((RESIDUE_KEY_COUNT + 1))
        fi
      done
      RESIDUE_KEYS_CSV="$ordered_keys"
    fi
  fi

  # 2. Telemetry, Statsig, backups, plaintext credentials & historical session projects (tri-state + empty-dir check)
  local has_telem_tag=0 has_sess_tag=0 has_cred_tag=0 has_dev_backup_tag=0
  local t_entry="" t_kind="" t_full="" t_disp="" t_ex=0 t_pc="-1" t_empty="-1" t_cnt=0
  for t_entry in \
    "telemetry|${HOME}/.claude/telemetry|~/.claude/telemetry" \
    "statsig|${HOME}/.claude/statsig|~/.claude/statsig" \
    "stats_cache|${HOME}/.claude/stats-cache.json|~/.claude/stats-cache.json" \
    "projects|${HOME}/.claude/projects|~/.claude/projects" \
    "history_file|${HOME}/.claude/history.jsonl|~/.claude/history.jsonl" \
    "session_env|${HOME}/.claude/session-env|~/.claude/session-env" \
    "credentials_file|${HOME}/.claude/.credentials.json|~/.claude/.credentials.json" \
    "alt_config|${HOME}/.claude.ai.json|~/.claude.ai.json" \
    "config_backup|${HOME}/.claude.json.backup|~/.claude.json.backup" \
    "config_backups_dir|${HOME}/.claude/backups|~/.claude/backups"; do
    t_kind="${t_entry%%|*}"
    t_full="${t_entry#*|}"
    t_disp="${t_full#*|}"
    t_full="${t_full%%|*}"
    t_ex=0
    t_pc="-1"
    t_empty="-1"
    if ! is_path_parent_traversable "$t_full"; then
      t_ex=2
      case "$t_kind" in
        telemetry|statsig|stats_cache|alt_config|config_backup|config_backups_dir) add_residue_missing telemetry ;;
        projects|history_file|session_env) add_residue_missing sessions ;;
        credentials_file) add_residue_missing credentials ;;
      esac
    elif [ -e "$t_full" ]; then
      t_ex=1
      case "$t_kind" in
        telemetry|statsig|projects|session_env|config_backups_dir)
          if [ -d "$t_full" ]; then
            if [ ! -r "$t_full" ] || [ ! -x "$t_full" ]; then
              t_empty=2
              case "$t_kind" in
                projects|session_env) add_residue_missing sessions ;;
                *) add_residue_missing telemetry ;;
              esac
            elif [ "$t_kind" = "projects" ]; then
              t_pc="$(ls -A "$t_full" 2>/dev/null | LC_ALL=C awk '!/^\./ && NF { c++ } END { print c + 0 }')"
              if [ "$t_pc" -eq 0 ]; then t_empty=1; else t_empty=0; fi
            else
              t_cnt="$(ls -A "$t_full" 2>/dev/null | LC_ALL=C awk 'NF && $0 != ".DS_Store" && $0 != "Thumbs.db" && $0 != "desktop.ini" { c++ } END { print c + 0 }')"
              if [ "$t_cnt" -eq 0 ]; then t_empty=1; else t_empty=0; fi
            fi
          else
            t_empty=0
          fi
          ;;
      esac
      if [ "$t_empty" != "1" ] && [ "$t_empty" != "2" ]; then
        RESIDUE_TELEM_HITS=$((RESIDUE_TELEM_HITS + 1))
        case "$t_kind" in
          telemetry|statsig|stats_cache) has_telem_tag=1 ;;
          projects|history_file|session_env) has_sess_tag=1 ;;
          credentials_file) has_cred_tag=1 ;;
          config_backup|config_backups_dir) has_dev_backup_tag=1 ;;
        esac
      fi
    fi
    RESIDUE_TELEM_ROWS="${RESIDUE_TELEM_ROWS}${t_kind}${US_SEP}${t_disp}${US_SEP}${t_ex}${US_SEP}${t_pc}${US_SEP}${t_empty}
"
  done

  # 3. OS credential store metadata (macOS Keychain without -w: zero password popups, zero secret output)
  if [ "$PLATFORM" = "darwin" ]; then
    local svc="" sec_out="" sec_ex=0 sec_rc=0
    for svc in "Claude Code-credentials" "Claude Safe Storage"; do
      sec_ex=0
      if command -v security >/dev/null 2>&1; then
        sec_rc=0
        sec_out="$(security find-generic-password -s "$svc" </dev/null 2>/dev/null)" || sec_rc=$?
        if [ "$sec_rc" -eq 0 ]; then
          if [ -n "$sec_out" ] && printf '%s' "$sec_out" | grep -Eq "${svc}|\"svce\"<blob>="; then
            sec_ex=1
            RESIDUE_OSCRED_HITS=$((RESIDUE_OSCRED_HITS + 1))
            has_cred_tag=1
          fi
        elif [ "$sec_rc" -ne 44 ]; then
          sec_ex=2
          add_residue_missing credentials
        fi
      else
        sec_ex=2
        add_residue_missing credentials
      fi
      RESIDUE_OSCRED_ROWS="${RESIDUE_OSCRED_ROWS}macos_keychain${US_SEP}${svc}${US_SEP}${sec_ex}
"
    done
  fi

  # 4. Claude Desktop Electron storage artifacts (legacy & Chromium 96+ Network/* paths, tri-state + empty-dir check)
  local desk_base="" desk_disp_base=""
  if [ "$PLATFORM" = "darwin" ]; then
    desk_base="${HOME}/Library/Application Support/Claude"
    desk_disp_base="~/Library/Application Support/Claude"
  else
    desk_base="${HOME}/.config/Claude"
    desk_disp_base="~/.config/Claude"
  fi
  local d_name="" d_full="" d_ex=0 d_empty="-1" d_cnt=0
  for d_name in "Cookies" "Network/Cookies" "Local Storage" "IndexedDB" "Session Storage" "Network Persistent State" "Network/Network Persistent State" "Network/Trust Tokens" "Network/TransportSecurity" "config.json"; do
    d_full="${desk_base}/${d_name}"
    d_ex=0
    d_empty="-1"
    if ! is_path_parent_traversable "$d_full"; then
      d_ex=2
      add_residue_missing desktop_storage
      RESIDUE_DESKTOP_UNKNOWN_NAMES="${RESIDUE_DESKTOP_UNKNOWN_NAMES:+$RESIDUE_DESKTOP_UNKNOWN_NAMES, }${d_name}"
    elif [ -e "$d_full" ]; then
      d_ex=1
      case "$d_name" in
        "Local Storage"|"IndexedDB"|"Session Storage")
          if [ -d "$d_full" ]; then
            if [ ! -r "$d_full" ] || [ ! -x "$d_full" ]; then
              d_empty=2
              add_residue_missing desktop_storage
              RESIDUE_DESKTOP_UNKNOWN_NAMES="${RESIDUE_DESKTOP_UNKNOWN_NAMES:+$RESIDUE_DESKTOP_UNKNOWN_NAMES, }${d_name}"
            else
              d_cnt="$(ls -A "$d_full" 2>/dev/null | LC_ALL=C awk 'NF && $0 != ".DS_Store" && $0 != "Thumbs.db" && $0 != "desktop.ini" { c++ } END { print c + 0 }')"
              if [ "$d_cnt" -eq 0 ]; then
                d_empty=1
                RESIDUE_DESKTOP_EMPTY_NAMES="${RESIDUE_DESKTOP_EMPTY_NAMES:+$RESIDUE_DESKTOP_EMPTY_NAMES, }${d_name}"
              else
                d_empty=0
              fi
            fi
          else
            d_empty=0
          fi
          ;;
      esac
      if [ "$d_empty" != "1" ] && [ "$d_empty" != "2" ]; then
        RESIDUE_DESKTOP_HITS=$((RESIDUE_DESKTOP_HITS + 1))
        RESIDUE_DESKTOP_HIT_NAMES="${RESIDUE_DESKTOP_HIT_NAMES:+$RESIDUE_DESKTOP_HIT_NAMES, }${d_name}"
      fi
    fi
    RESIDUE_DESKTOP_ROWS="${RESIDUE_DESKTOP_ROWS}${d_name}${US_SEP}${desk_disp_base}/${d_name}${US_SEP}${d_ex}${US_SEP}${d_empty}
"
  done

  # 5. Summary tags & totals
  local has_dev_id=0
  case ", ${RESIDUE_KEYS_CSV}," in
    *", userID,"*|*", machineID,"*|*", anonymousId,"*) has_dev_id=1 ;;
  esac
  [ "$has_dev_backup_tag" -eq 1 ] && has_dev_id=1
  [ "$has_dev_id" -eq 1 ] && RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }device_id"
  case ", ${RESIDUE_KEYS_CSV}," in
    *", oauthAccount,"*) RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }oauth_account" ;;
  esac
  [ "$has_telem_tag" -eq 1 ] && RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }telemetry"
  [ "$has_sess_tag" -eq 1 ] && RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }sessions"
  [ "$has_cred_tag" -eq 1 ] && RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }credentials"
  [ "$RESIDUE_DESKTOP_HITS" -gt 0 ] && RESIDUE_TAGS_CSV="${RESIDUE_TAGS_CSV:+$RESIDUE_TAGS_CSV, }desktop_storage"

  RESIDUE_HIGH_RISK_COUNT=$((RESIDUE_KEY_COUNT + RESIDUE_TELEM_HITS + RESIDUE_OSCRED_HITS + RESIDUE_DESKTOP_HITS))
  if [ "$RESIDUE_HIGH_RISK_COUNT" -gt 0 ]; then
    RESIDUE_HAS_RESIDUE=1
    RESIDUE_STATUS="warn"
  elif [ -n "$RESIDUE_MISSING" ]; then
    RESIDUE_HAS_RESIDUE=0
    RESIDUE_STATUS="info"
  else
    RESIDUE_HAS_RESIDUE=0
    RESIDUE_STATUS="pass"
  fi
}

print_residue_json_fields() {
  local indent="$1"
  printf '%s"claudeJsonTrackingKeys": ' "$indent"
  print_json_string_array "$RESIDUE_KEYS_CSV"
  printf ',\n'
  printf '%s"telemetryAndSessions": [\n' "$indent"
  local first_t=1 t_row=""
  while IFS= read -r t_row; do
    [ -z "$t_row" ] && continue
    local tk tp te tpc tem ex_json emp_part pc_part
    tk="$(printf '%s' "$t_row" | awk -F"$US_SEP" '{print $1}')"
    tp="$(printf '%s' "$t_row" | awk -F"$US_SEP" '{print $2}')"
    te="$(printf '%s' "$t_row" | awk -F"$US_SEP" '{print $3}')"
    tpc="$(printf '%s' "$t_row" | awk -F"$US_SEP" '{print $4}')"
    tem="$(printf '%s' "$t_row" | awk -F"$US_SEP" '{print $5}')"
    if [ "$te" = "2" ]; then ex_json="null"; elif [ "$te" = "1" ]; then ex_json="true"; else ex_json="false"; fi
    emp_part=""
    if [ "$tem" = "1" ]; then emp_part=', "empty": true'
    elif [ "$tem" = "0" ]; then emp_part=', "empty": false'
    elif [ "$tem" = "2" ]; then emp_part=', "empty": null'
    fi
    pc_part=""
    if [ "$tpc" != "-1" ] && [ "$te" = "1" ]; then pc_part=", \"projectCount\": ${tpc}"; fi
    [ "$first_t" -eq 1 ] && first_t=0 || printf ',\n'
    printf '%s  { "kind": "%s", "path": "%s", "exists": %s%s%s }' "$indent" "$(json_escape "$tk")" "$(json_escape "$tp")" "$ex_json" "$emp_part" "$pc_part"
  done <<EOF_RES_TELEM_JSON
$RESIDUE_TELEM_ROWS
EOF_RES_TELEM_JSON
  printf '\n%s],\n' "$indent"

  printf '%s"osCredentials": [' "$indent"
  local first_o=1 o_row=""
  while IFS= read -r o_row; do
    [ -z "$o_row" ] && continue
    local os_st os_it os_ex oex_json
    os_st="$(printf '%s' "$o_row" | awk -F"$US_SEP" '{print $1}')"
    os_it="$(printf '%s' "$o_row" | awk -F"$US_SEP" '{print $2}')"
    os_ex="$(printf '%s' "$o_row" | awk -F"$US_SEP" '{print $3}')"
    if [ "$os_ex" = "2" ]; then oex_json="null"; elif [ "$os_ex" = "1" ]; then oex_json="true"; else oex_json="false"; fi
    if [ "$first_o" -eq 1 ]; then
      printf '\n'
      first_o=0
    else
      printf ',\n'
    fi
    printf '%s  { "store": "%s", "item": "%s", "exists": %s }' "$indent" "$(json_escape "$os_st")" "$(json_escape "$os_it")" "$oex_json"
  done <<EOF_RES_OSCRED_JSON
$RESIDUE_OSCRED_ROWS
EOF_RES_OSCRED_JSON
  [ "$first_o" -eq 0 ] && printf '\n%s' "$indent"
  printf '],\n'

  printf '%s"desktopStorage": [\n' "$indent"
  local first_d=1 d_row=""
  while IFS= read -r d_row; do
    [ -z "$d_row" ] && continue
    local dn dp de dem dex_json demp_part
    dn="$(printf '%s' "$d_row" | awk -F"$US_SEP" '{print $1}')"
    dp="$(printf '%s' "$d_row" | awk -F"$US_SEP" '{print $2}')"
    de="$(printf '%s' "$d_row" | awk -F"$US_SEP" '{print $3}')"
    dem="$(printf '%s' "$d_row" | awk -F"$US_SEP" '{print $4}')"
    if [ "$de" = "2" ]; then dex_json="null"; elif [ "$de" = "1" ]; then dex_json="true"; else dex_json="false"; fi
    demp_part=""
    if [ "$dem" = "1" ]; then demp_part=', "empty": true'
    elif [ "$dem" = "0" ]; then demp_part=', "empty": false'
    elif [ "$dem" = "2" ]; then demp_part=', "empty": null'
    fi
    [ "$first_d" -eq 1 ] && first_d=0 || printf ',\n'
    printf '%s  { "name": "%s", "path": "%s", "exists": %s%s }' "$indent" "$(json_escape "$dn")" "$(json_escape "$dp")" "$dex_json" "$demp_part"
  done <<EOF_RES_DESK_JSON
$RESIDUE_DESKTOP_ROWS
EOF_RES_DESK_JSON
  printf '\n%s]' "$indent"
}

run_cleanup_check() {
  run_residue_quick_check
  local procs_list="" proc_count=0 incomplete=0 proc_failed=0 audit_missing="$RESIDUE_MISSING"
  add_audit_missing() {
    case ", ${audit_missing}, " in *", $1, "*) return ;; esac
    audit_missing="${audit_missing:+$audit_missing, }$1"
  }
  if command -v ps >/dev/null 2>&1; then
    procs_list="$(set -o pipefail; ps -eo pid=,comm= 2>/dev/null | LC_ALL=C awk -v self="$$" '
      {
        pid = $1 + 0
        if (pid == self) next
        sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", $0)
        if ($0 ~ /(claude-env-check|check\.sh|cleanup-audit)/) next
        n = split($0, parts, "/")
        base = parts[n]
        base_lc = tolower(base)
        line_lc = tolower($0)
        if (base_lc ~ /^claude$/ || line_lc ~ /claude\.app|anthropicclaude|claudefordeskto|\/claude\/versions\//) {
          lbl = (line_lc ~ /\/claude\/versions\// ? "claude" : base)
          if (lbl != "" && !seen[lbl]++) {
            out = (out == "" ? lbl : out ", " lbl)
          }
        }
      }
      END { printf "%s", out }
    ')" || proc_failed=1
  else
    proc_failed=1
  fi
  [ "$proc_failed" -eq 1 ] && add_audit_missing processes
  if [ -n "$procs_list" ]; then
    proc_count="$(printf '%s' "$procs_list" | awk -F', ' '{print NF}')"
  fi

  local cand_paths=""
  cand_paths="${HOME}/.claude
${HOME}/.claude.json
${HOME}/.config/claude-code"

  if [ "$PLATFORM" = "darwin" ]; then
    cand_paths="${cand_paths}
${HOME}/Library/Application Support/Claude
${HOME}/Library/Logs/Claude"
    if [ -d "${HOME}/Library/Caches" ] && { [ ! -r "${HOME}/Library/Caches" ] || [ ! -x "${HOME}/Library/Caches" ]; }; then
      add_audit_missing caches
    fi
    local found_cache=0
    for cp in "${HOME}"/Library/Caches/com.anthropic.claudefordesktop*; do
      if [ -e "$cp" ]; then
        cand_paths="${cand_paths}
${cp}"
        found_cache=1
      fi
    done
    [ "$found_cache" -eq 0 ] && cand_paths="${cand_paths}
${HOME}/Library/Caches/com.anthropic.claudefordesktop"
    for lib_sub in HTTPStorages WebKit; do
      for lp in "${HOME}/Library/${lib_sub}"/com.anthropic.claudefordesktop*; do
        if [ -e "$lp" ]; then
          cand_paths="${cand_paths}
${lp}"
        fi
      done
    done
    cand_paths="${cand_paths}
${HOME}/Library/Preferences/com.anthropic.claudefordesktop.plist
${HOME}/Library/Saved Application State/com.anthropic.claudefordesktop.savedState"
  else
    cand_paths="${cand_paths}
${HOME}/.config/Claude
${HOME}/.cache/Claude"
  fi

  local existing_path_count=0
  local path_rows=""
  local p=""
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    local disp_p="${p}"
    case "$p" in
      "${HOME}"*) disp_p="~${p#"${HOME}"}" ;;
    esac
    if ! is_path_parent_traversable "$p"; then
      add_audit_missing paths
      path_rows="${path_rows}2${US_SEP}${disp_p}
"
    elif [ -e "$p" ]; then
      existing_path_count=$((existing_path_count + 1))
      path_rows="${path_rows}1${US_SEP}${disp_p}
"
    else
      path_rows="${path_rows}0${US_SEP}${disp_p}
"
    fi
  done <<EOF_CAND_PATHS
$cand_paths
EOF_CAND_PATHS

  local backup_rows=""
  local backup_csv=""
  for bp in "${HOME}/.claude/CLAUDE.md" "${HOME}/.claude/skills" "${HOME}/.claude/settings.json" "${HOME}/.claude/settings.local.json" "${HOME}/.claude/mcp.json" "${HOME}/.claude/agents" "${HOME}/.claude/commands"; do
    if ! is_path_parent_traversable "$bp"; then
      add_audit_missing backups
    elif [ -e "$bp" ]; then
      local disp_b="~${bp#"${HOME}"}"
      backup_rows="${backup_rows}${disp_b}
"
      backup_csv="${backup_csv:+$backup_csv, }${disp_b}"
    fi
  done

  # Env var NAMES ONLY — values are NEVER captured or printed
  local env_names="" env_count=0
  env_names="$(env | awk '
    {
      eq = index($0, "=")
      if (eq <= 1) next
      k = substr($0, 1, eq - 1)
      v = substr($0, eq + 1)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      if (k ~ /^(ANTHROPIC_|CLAUDE_|anthropic_|claude_)/ && k !~ /^(CLAUDE_ENV_CHECK_|claude_env_check_)/ && v != "") {
        if (!seen[k]++) print k
      }
    }
  ' | sort || true)"
  if [ -n "$env_names" ]; then
    env_count="$(printf '%s\n' "$env_names" | awk 'END {print NR}')"
  fi

  # Persistent Shell RC var NAMES ONLY — values are NEVER captured or printed
  local rc_rows="" rc_count=0 rc_file="" rc_style="" rc_disp="" rc_hits=""
  for rc_spec in \
    "posix|${HOME}/.zshrc|~/.zshrc" \
    "posix|${HOME}/.zprofile|~/.zprofile" \
    "posix|${HOME}/.bashrc|~/.bashrc" \
    "posix|${HOME}/.bash_profile|~/.bash_profile" \
    "posix|${HOME}/.profile|~/.profile" \
    "fish|${HOME}/.config/fish/config.fish|~/.config/fish/config.fish"; do
    rc_style="${rc_spec%%|*}"
    rc_file="${rc_spec#*|}"
    rc_disp="${rc_file#*|}"
    rc_file="${rc_file%%|*}"
    if ! is_path_parent_traversable "$rc_file" || [ -d "$rc_file" ] || { [ -e "$rc_file" ] && [ ! -r "$rc_file" ]; }; then
      add_audit_missing shell_profile
      continue
    fi
    [ -r "$rc_file" ] || continue
    rc_hits="$(LC_ALL=C awk -v style="$rc_style" -v disp="$rc_disp" -v sep="$US_SEP" '
      {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        if (line == "" || line ~ /^#/ || line ~ /^unset[[:space:]]/) next
        name = ""
        if (style == "fish") {
          if (match(line, /^set[[:space:]]+(-[A-Za-z]+[[:space:]]+)*((ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)([[:space:]]|$)/)) {
            seg = substr(line, RSTART, RLENGTH)
            sub(/^set[[:space:]]+(-[A-Za-z]+[[:space:]]+)*/, "", seg)
            sub(/[[:space:]].*$/, "", seg)
            name = seg
          }
        } else {
          if (match(line, /^((export|declare([[:space:]]+-[A-Za-z]+)*|typeset([[:space:]]+-[A-Za-z]+)*)[[:space:]]+)?((ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)[[:space:]]*=/)) {
            seg = substr(line, RSTART, RLENGTH)
            sub(/^((export|declare([[:space:]]+-[A-Za-z]+)*|typeset([[:space:]]+-[A-Za-z]+)*)[[:space:]]+)?/, "", seg)
            sub(/[[:space:]]*=.*$/, "", seg)
            name = seg
          }
        }
        if (name != "" && name !~ /^(CLAUDE_ENV_CHECK_|claude_env_check_)/ && !seen[name]++) {
          printf "%s%s%d%s%s\n", disp, sep, NR, sep, name
        }
      }
    ' "$rc_file" 2>/dev/null || true)"
    if [ -n "$rc_hits" ]; then
      rc_rows="${rc_rows}${rc_hits}
"
    fi
  done
  if [ -n "$rc_rows" ]; then
    rc_count="$(printf '%s' "$rc_rows" | awk 'NF { c++ } END { print c + 0 }')"
  fi

  # Advisory-only browser profile & anti-detect app check (dir names only — never reads Cookies/History/SQLite)
  local single_prof_csv="" antidetect_csv="" b_entry="" b_name="" b_dir=""
  if [ "$PLATFORM" = "darwin" ]; then
    for b_entry in \
      "Chrome|${HOME}/Library/Application Support/Google/Chrome" \
      "Edge|${HOME}/Library/Application Support/Microsoft Edge" \
      "Brave|${HOME}/Library/Application Support/BraveSoftware/Brave-Browser"; do
      b_name="${b_entry%%|*}"; b_dir="${b_entry#*|}"
      if [ -d "${b_dir}/Default" ]; then
        if ! ls -1 "$b_dir" 2>/dev/null | grep -Eiq '^Profile [0-9]+$'; then
          single_prof_csv="${single_prof_csv:+$single_prof_csv, }${b_name}"
        fi
      fi
    done
    local check_sys_apps=1
    case "$HOME" in /tmp/*|/private/tmp/*|/var/folders/*) check_sys_apps=0 ;; esac
    local ad_spec="" ad_lbl="" ad_app=""
    for ad_spec in \
      "AdsPower|AdsPower.app" "AdsPower|AdsPower Global.app" \
      "BitBrowser|BitBrowser.app" "Hubstudio|Hubstudio.app" \
      "MoreLogin|MoreLogin.app" "Dolphin Anty|Dolphin Anty.app"; do
      ad_lbl="${ad_spec%%|*}"; ad_app="${ad_spec#*|}"
      case ", ${antidetect_csv}, " in *", ${ad_lbl}, "*) continue ;; esac
      if [ -e "${HOME}/Applications/${ad_app}" ] || { [ "$check_sys_apps" -eq 1 ] && [ -e "/Applications/${ad_app}" ]; }; then
        antidetect_csv="${antidetect_csv:+$antidetect_csv, }${ad_lbl}"
      fi
    done
  else
    for b_entry in \
      "Chrome|${HOME}/.config/google-chrome" \
      "Edge|${HOME}/.config/microsoft-edge" \
      "Brave|${HOME}/.config/BraveSoftware/Brave-Browser"; do
      b_name="${b_entry%%|*}"; b_dir="${b_entry#*|}"
      if [ -d "${b_dir}/Default" ]; then
        if ! ls -1 "$b_dir" 2>/dev/null | grep -Eiq '^Profile [0-9]+$'; then
          single_prof_csv="${single_prof_csv:+$single_prof_csv, }${b_name}"
        fi
      fi
    done
    local ad_spec="" ad_lbl="" ad_dir=""
    for ad_spec in \
      "AdsPower|adspower_global" "AdsPower|adspower" \
      "BitBrowser|BitBrowser" "BitBrowser|bitbrowser" \
      "Hubstudio|hubstudio" "MoreLogin|morelogin" "Dolphin Anty|dolphin_anty"; do
      ad_lbl="${ad_spec%%|*}"; ad_dir="${ad_spec#*|}"
      case ", ${antidetect_csv}, " in *", ${ad_lbl}, "*) continue ;; esac
      if [ -e "${HOME}/.config/${ad_dir}" ]; then
        antidetect_csv="${antidetect_csv:+$antidetect_csv, }${ad_lbl}"
      fi
    done
  fi

  local residue_count=$((proc_count + existing_path_count + RESIDUE_OSCRED_HITS + env_count + rc_count))
  local display_residue_count="$residue_count"
  [ "$display_residue_count" -eq 0 ] && [ "$RESIDUE_HIGH_RISK_COUNT" -gt 0 ] && display_residue_count="$RESIDUE_HIGH_RISK_COUNT"
  local is_clean=0
  if [ -d "$HOME/.claude" ] && [ ! -x "$HOME/.claude" ]; then add_audit_missing paths; fi
  [ -n "$audit_missing" ] && incomplete=1
  [ "$residue_count" -eq 0 ] && [ "$RESIDUE_HIGH_RISK_COUNT" -eq 0 ] && [ "$incomplete" -eq 0 ] && is_clean=1

  if [ "$JSON_MODE" -eq 1 ]; then
    local ts
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "")"
    printf '{\n'
    printf '  "version": "%s",\n' "$(json_escape "$VERSION")"
    printf '  "timestamp": "%s",\n' "$(json_escape "$ts")"
    printf '  "platform": "%s",\n' "$(json_escape "$PLATFORM")"
    printf '  "runtime": "bash",\n'
    if [ "$AGENT_MODE" -eq 1 ]; then
      printf '  "agentMode": true,\n'
    fi

    printf '  "coverage": {"complete": %s, "missing": %s, "skipped": []},\n' "$([ "$incomplete" -eq 0 ] && echo true || echo false)" "$(print_json_string_array "$audit_missing")"
    printf '  "clean": %s,\n' "$([ "$is_clean" -eq 1 ] && echo true || echo false)"
    printf '  "residueCount": %d,\n' "$residue_count"
    printf '  "highRiskCount": %d,\n' "$RESIDUE_HIGH_RISK_COUNT"
    printf '  "summaryTags": '
    print_json_string_array "$RESIDUE_TAGS_CSV"
    printf ',\n'
    print_residue_json_fields "  "
    printf ',\n'
    printf '  "shellProfileVars": ['
    local first_rc=1 rc_r=""
    while IFS= read -r rc_r; do
      [ -z "$rc_r" ] && continue
      local rcf rcl rcn
      rcf="$(printf '%s' "$rc_r" | awk -F"$US_SEP" '{print $1}')"
      rcl="$(printf '%s' "$rc_r" | awk -F"$US_SEP" '{print $2}')"
      rcn="$(printf '%s' "$rc_r" | awk -F"$US_SEP" '{print $3}')"
      [ "$first_rc" -eq 1 ] && { printf '\n'; first_rc=0; } || printf ',\n'
      printf '    { "file": "%s", "line": %s, "name": "%s" }' "$(json_escape "$rcf")" "$rcl" "$(json_escape "$rcn")"
    done <<EOF_JSON_RC
$rc_rows
EOF_JSON_RC
    [ "$first_rc" -eq 0 ] && printf '\n  '
    printf '],\n'
    printf '  "browserAdvisory": { "singleProfileBrowsers": %s, "antiDetectApps": %s },\n' \
      "$(print_json_string_array "$single_prof_csv")" "$(print_json_string_array "$antidetect_csv")"
    printf '  "processes": '
    print_json_string_array "$procs_list"
    printf ',\n'
    printf '  "paths": [\n'
    local first_p=1
    local row=""
    while IFS= read -r row; do
      [ -z "$row" ] && continue
      local ex="${row%%${US_SEP}*}"
      local dp="${row#*${US_SEP}}"
      [ "$first_p" -eq 1 ] && first_p=0 || printf ',\n'
      printf '    { "path": "%s", "exists": %s }' "$(json_escape "$dp")" "$(if [ "$ex" -eq 2 ]; then echo null; elif [ "$ex" -eq 1 ]; then echo true; else echo false; fi)"
    done <<EOF_JSON_PATHS
$path_rows
EOF_JSON_PATHS
    printf '\n  ],\n'
    printf '  "backupRecommended": '
    print_json_string_array "$backup_csv"
    printf ',\n'
    printf '  "envVarNames": ['
    local first_e=1
    local en=""
    while IFS= read -r en; do
      [ -z "$en" ] && continue
      [ "$first_e" -eq 1 ] && first_e=0 || printf ', '
      printf '"%s"' "$(json_escape "$en")"
    done <<EOF_JSON_ENVS
$env_names
EOF_JSON_ENVS
    printf ']\n}\n'
    [ "$STRICT_MODE" -eq 1 ] && [ "$is_clean" -ne 1 ] && exit 1
    exit 0
  fi

  local c_title c_sub c_stat c_sec_live c_sec_telem c_sec_creds c_sec_paths c_sec_env c_sec_badv c_sec_cmd c_sec_man
  local c_no_proc c_found_proc c_no_keys c_found_keys c_no_creds c_no_desk c_desk_hit c_kc_lbl c_exists c_empty c_incomplete c_no_env c_footer
  if [ "$LANG_MODE" = "en" ]; then
    c_title="Claude Pre-Login / Post-Ban Residue Audit (Read-Only)"
    c_sub="100% read-only · checks paths & var names only, never reads secrets"
    if [ "$is_clean" -eq 1 ]; then
      c_stat="Local Claude Code / Desktop paths and processes are clean"
    else
      c_stat="Found ${display_residue_count} local residue item(s) or running Claude process(es)"
    fi
    c_sec_live="Running Processes & Persistent Tracking Keys"
    c_sec_telem="Telemetry, Sessions, Backups & Plaintext Creds"
    c_sec_creds="OS Credential Store & Desktop Storage"
    c_sec_paths="Local Config & Cache Paths"
    c_sec_env="Env Vars & Persistent Shell Config (names only)"
    c_sec_badv="Browser Environment Advisory (dir names only)"
    c_sec_cmd="Reference Cleanup Commands (printed only — tool never deletes)"
    c_sec_man="Manual Checklist (not touched by this tool)"
    c_no_proc="No running Claude Desktop / Claude Code processes detected"
    c_found_proc="Found ${proc_count} active process(es) — quit completely first: ${procs_list}"
    c_no_keys="No persistent tracking keys found in ~/.claude.json"
    c_found_keys="Found ${RESIDUE_KEY_COUNT} tracking key(s): ${RESIDUE_KEYS_CSV}"
    c_no_creds="No Claude entries detected in OS credential store"
    c_no_desk="No Claude Desktop Electron storage files detected"
    c_desk_hit="Desktop storage present: ${RESIDUE_DESKTOP_HIT_NAMES}"
    c_kc_lbl="macOS Keychain"
    c_exists="EXISTS"
    c_empty="EMPTY"
    c_incomplete="Incomplete checks"
    c_no_env="No leftover ANTHROPIC_* / CLAUDE_* env vars found"
    c_footer="100% read-only · Use --zh for Chinese · Use --json for structured JSON"
  else
    c_title="Claude 换号前本地残留只读审计"
    c_sub="100% 只读 · 仅查路径与变量名，绝不读密钥值或删文件"
    if [ "$is_clean" -eq 1 ]; then
      c_stat="本地 Claude Code / Desktop 相关路径与进程均已清空"
    else
      c_stat="发现 ${display_residue_count} 项本地残留或运行中进程（换新号前建议先清场）"
    fi
    c_sec_live="运行中进程与持久追踪主键"
    c_sec_telem="遥测、会话、备份与明文凭据"
    c_sec_creds="系统钥匙串凭据与桌面端存储"
    c_sec_paths="本地配置与缓存路径"
    c_sec_env="环境变量与持久化配置（仅键名，不读值）"
    c_sec_badv="浏览器环境参考提示（仅检查目录名，不读取 Cookie/历史）"
    c_sec_cmd="安全清场参考命令（仅展示，本工具绝不自动删文件）"
    c_sec_man="必须手动核对的高风险痕迹（本工具不触碰）"
    c_no_proc="未检测到运行中的 Claude Desktop / Claude Code 进程"
    c_found_proc="发现 ${proc_count} 个相关进程，请先完全退出: ${procs_list}"
    c_no_keys="未在 ~/.claude.json 检测到持久追踪主键（userID/oauthAccount 等）"
    c_found_keys="命中 ${RESIDUE_KEY_COUNT} 个持久追踪字段: ${RESIDUE_KEYS_CSV}"
    c_no_creds="未检测到系统级 Claude 钥匙串/凭据条目"
    c_no_desk="未检测到 Claude Desktop 本地存储库（Cookies / Local Storage 等）"
    c_desk_hit="桌面端存储库存在: ${RESIDUE_DESKTOP_HIT_NAMES}"
    c_kc_lbl="macOS 钥匙串"
    c_exists="存在"
    c_empty="空目录"
    c_incomplete="检查不完整"
    c_no_env="未检测到残留 ANTHROPIC_* / CLAUDE_* 变量"
    c_footer="100% 只读检查 · 如需英文请加 --en · 输出 JSON 请加 --json"
  fi

  if [ "$incomplete" -eq 1 ]; then
    c_stat="$c_incomplete"
  fi
  {
    printf 'HEADER%s%s%sv%s\n' "$US_SEP" "$c_title" "$US_SEP" "$VERSION"
    printf 'DIM%s%s\n' "$US_SEP" "$c_sub"
    printf 'SEP\n'
    if [ "$is_clean" -eq 1 ]; then
      printf 'STATUS_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_stat"
    else
      printf 'STATUS_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$c_stat"
    fi
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_live"
    if [ "$proc_failed" -eq 1 ]; then
      printf 'GLYPH_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$c_incomplete"
    elif [ "$proc_count" -eq 0 ]; then
      printf 'GLYPH_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_no_proc"
    else
      printf 'GLYPH_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$c_found_proc"
    fi
    case ", ${audit_missing}, " in
      *", tracking_keys, "*)
        printf 'GLYPH_LINE%swarn%s%s (~/.claude.json)\n' "$US_SEP" "$US_SEP" "$c_incomplete"
        ;;
      *)
        if [ "$RESIDUE_KEY_COUNT" -eq 0 ]; then
          printf 'GLYPH_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_no_keys"
        else
          printf 'GLYPH_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$c_found_keys"
        fi
        ;;
    esac
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_telem"
    local trow="" t_hit_cnt=0 t_clean_cnt=0
    while IFS= read -r trow; do
      [ -z "$trow" ] && continue
      local tp te tpc tem tlbl
      tp="$(printf '%s' "$trow" | awk -F"$US_SEP" '{print $2}')"
      te="$(printf '%s' "$trow" | awk -F"$US_SEP" '{print $3}')"
      tpc="$(printf '%s' "$trow" | awk -F"$US_SEP" '{print $4}')"
      tem="$(printf '%s' "$trow" | awk -F"$US_SEP" '{print $5}')"
      if [ "$te" = "2" ] || [ "$tem" = "2" ]; then
        t_hit_cnt=$((t_hit_cnt + 1))
        printf 'TAG_ROW%swarn%s?%s%s\n' "$US_SEP" "$US_SEP" "$US_SEP" "$tp"
      elif [ "$te" = "1" ] && [ "$tem" = "1" ]; then
        t_hit_cnt=$((t_hit_cnt + 1))
        printf 'TAG_ROW%sinfo%s%s%s%s\n' "$US_SEP" "$US_SEP" "$c_empty" "$US_SEP" "$tp"
      elif [ "$te" = "1" ]; then
        t_hit_cnt=$((t_hit_cnt + 1))
        tlbl="$tp"
        if [ "$tpc" != "-1" ]; then
          if [ "$LANG_MODE" = "en" ]; then
            tlbl="${tp} (${tpc} projects)"
          else
            tlbl="${tp}（${tpc} 个历史项目）"
          fi
        fi
        printf 'TAG_ROW%swarn%s%s%s%s\n' "$US_SEP" "$US_SEP" "$c_exists" "$US_SEP" "$tlbl"
      else
        t_clean_cnt=$((t_clean_cnt + 1))
      fi
    done <<EOF_TXT_TELEM
$RESIDUE_TELEM_ROWS
EOF_TXT_TELEM
    if [ "$t_clean_cnt" -gt 0 ]; then
      if [ "$t_hit_cnt" -eq 0 ]; then
        if [ "$LANG_MODE" = "en" ]; then
          printf 'DIM_GLYPH%spass%sAll %d telemetry/session/backup paths clean\n' "$US_SEP" "$US_SEP" "$t_clean_cnt"
        else
          printf 'DIM_GLYPH%spass%s全部 %d 项遥测/会话/备份路径均已清空\n' "$US_SEP" "$US_SEP" "$t_clean_cnt"
        fi
      else
        if [ "$LANG_MODE" = "en" ]; then
          printf 'DIM_GLYPH%spass%s%d other telemetry/session/backup path(s) clean\n' "$US_SEP" "$US_SEP" "$t_clean_cnt"
        else
          printf 'DIM_GLYPH%spass%s其余 %d 项遥测/会话/备份路径均已清空\n' "$US_SEP" "$US_SEP" "$t_clean_cnt"
        fi
      fi
    fi
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_creds"
    if [ -n "$RESIDUE_OSCRED_ROWS" ]; then
      local orow="" o_hit_cnt=0 o_unk_cnt=0 o_clean_cnt=0
      while IFS= read -r orow; do
        [ -z "$orow" ] && continue
        local oi oe
        oi="$(printf '%s' "$orow" | awk -F"$US_SEP" '{print $2}')"
        oe="$(printf '%s' "$orow" | awk -F"$US_SEP" '{print $3}')"
        if [ "$oe" = "2" ]; then
          o_unk_cnt=$((o_unk_cnt + 1))
          printf 'TAG_ROW%swarn%s?%s%s: %s\n' "$US_SEP" "$US_SEP" "$US_SEP" "$c_kc_lbl" "$oi"
        elif [ "$oe" = "1" ]; then
          o_hit_cnt=$((o_hit_cnt + 1))
          printf 'TAG_ROW%swarn%s%s%s%s: %s\n' "$US_SEP" "$US_SEP" "$c_exists" "$US_SEP" "$c_kc_lbl" "$oi"
        else
          o_clean_cnt=$((o_clean_cnt + 1))
        fi
      done <<EOF_TXT_OSCREDS
$RESIDUE_OSCRED_ROWS
EOF_TXT_OSCREDS
      if [ "$o_hit_cnt" -eq 0 ] && [ "$o_unk_cnt" -eq 0 ]; then
        printf 'GLYPH_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_no_creds"
      elif [ "$o_clean_cnt" -gt 0 ]; then
        if [ "$LANG_MODE" = "en" ]; then
          printf 'DIM_GLYPH%spass%s%d other OS credential entry(s) clean\n' "$US_SEP" "$US_SEP" "$o_clean_cnt"
        else
          printf 'DIM_GLYPH%spass%s其余 %d 项系统凭据均已清空\n' "$US_SEP" "$US_SEP" "$o_clean_cnt"
        fi
      fi
    fi
    if [ -n "$RESIDUE_DESKTOP_UNKNOWN_NAMES" ]; then
      printf 'TAG_ROW%swarn%s?%s%s (%s)\n' "$US_SEP" "$US_SEP" "$US_SEP" "$c_incomplete" "$RESIDUE_DESKTOP_UNKNOWN_NAMES"
    fi
    if [ "$RESIDUE_DESKTOP_HITS" -gt 0 ]; then
      printf 'GLYPH_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$c_desk_hit"
    elif [ -n "$RESIDUE_DESKTOP_EMPTY_NAMES" ]; then
      printf 'TAG_ROW%sinfo%s%s%s%s\n' "$US_SEP" "$US_SEP" "$c_empty" "$US_SEP" "$RESIDUE_DESKTOP_EMPTY_NAMES"
    elif [ -z "$RESIDUE_DESKTOP_UNKNOWN_NAMES" ]; then
      printf 'GLYPH_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_no_desk"
    fi
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_paths"
    local row="" p_hit_cnt=0 p_clean_cnt=0
    while IFS= read -r row; do
      [ -z "$row" ] && continue
      local ex="${row%%${US_SEP}*}"
      local dp="${row#*${US_SEP}}"
      if [ "$ex" -eq 2 ]; then
        p_hit_cnt=$((p_hit_cnt + 1))
        printf 'TAG_ROW%swarn%s?%s%s\n' "$US_SEP" "$US_SEP" "$US_SEP" "$dp"
      elif [ "$ex" -eq 1 ]; then
        p_hit_cnt=$((p_hit_cnt + 1))
        printf 'TAG_ROW%swarn%s%s%s%s\n' "$US_SEP" "$US_SEP" "$c_exists" "$US_SEP" "$dp"
      else
        p_clean_cnt=$((p_clean_cnt + 1))
      fi
    done <<EOF_TXT_PATHS
$path_rows
EOF_TXT_PATHS
    if [ "$p_clean_cnt" -gt 0 ]; then
      if [ "$p_hit_cnt" -eq 0 ]; then
        if [ "$LANG_MODE" = "en" ]; then
          printf 'DIM_GLYPH%spass%sAll %d local config/cache paths clean\n' "$US_SEP" "$US_SEP" "$p_clean_cnt"
        else
          printf 'DIM_GLYPH%spass%s全部 %d 项本地配置/缓存路径均已清空\n' "$US_SEP" "$US_SEP" "$p_clean_cnt"
        fi
      else
        if [ "$LANG_MODE" = "en" ]; then
          printf 'DIM_GLYPH%spass%s%d other config/cache path(s) clean\n' "$US_SEP" "$US_SEP" "$p_clean_cnt"
        else
          printf 'DIM_GLYPH%spass%s其余 %d 项本地配置/缓存路径均已清空\n' "$US_SEP" "$US_SEP" "$p_clean_cnt"
        fi
      fi
    fi
    if [ -n "$backup_rows" ]; then
      local bak_csv
      bak_csv="$(printf '%s\n' "$backup_rows" | awk 'NF { if (n++) printf ", "; printf "%s", $0 }')"
      if [ "$LANG_MODE" = "en" ]; then
        printf 'CYAN_GLYPH%sBack up first: %s\n' "$US_SEP" "$bak_csv"
      else
        printf 'CYAN_GLYPH%s建议先备份: %s\n' "$US_SEP" "$bak_csv"
      fi
    fi
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_env"
    if [ -z "$env_names" ]; then
      printf 'GLYPH_LINE%spass%s%s\n' "$US_SEP" "$US_SEP" "$c_no_env"
    else
      local env_csv
      env_csv="$(printf '%s\n' "$env_names" | awk 'NF { if (n++) printf ", "; printf "%s", $0 }')"
      printf 'GLYPH_LINE%swarn%s%s\n' "$US_SEP" "$US_SEP" "$env_csv"
    fi
    if [ "$rc_count" -gt 0 ]; then
      local rc_line=""
      while IFS= read -r rc_line; do
        [ -z "$rc_line" ] && continue
        local rcf rcl rcn
        rcf="$(printf '%s' "$rc_line" | awk -F"$US_SEP" '{print $1}')"
        rcl="$(printf '%s' "$rc_line" | awk -F"$US_SEP" '{print $2}')"
        rcn="$(printf '%s' "$rc_line" | awk -F"$US_SEP" '{print $3}')"
        printf 'GLYPH_LINE%swarn%s%s:%s  %s\n' "$US_SEP" "$US_SEP" "$rcf" "$rcl" "$rcn"
      done <<EOF_TXT_RC
$rc_rows
EOF_TXT_RC
    fi
    case ", ${audit_missing}, " in
      *", shell_profile, "*)
        printf 'GLYPH_LINE%swarn%s%s (shell profile)\n' "$US_SEP" "$US_SEP" "$c_incomplete"
        ;;
    esac
    if [ -n "$single_prof_csv" ] || [ -n "$antidetect_csv" ]; then
      printf 'SEP\n'
      printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_badv"
      if [ -n "$antidetect_csv" ]; then
        if [ "$LANG_MODE" = "en" ]; then
          printf 'GLYPH_LINE%swarn%sDetected anti-detect browser app(s): %s. Anti-detect browsers often break TLS/Cookie consistency — prefer standard browser + dedicated Profile.\n' "$US_SEP" "$US_SEP" "$antidetect_csv"
        else
          printf 'GLYPH_LINE%swarn%s检测到本机装有反指纹浏览器（%s）；实测反指纹浏览器更易破坏 TLS/Cookie 一致性触发风控，建议改用原版浏览器 + 独立 Profile。\n' "$US_SEP" "$US_SEP" "$antidetect_csv"
        fi
      fi
      if [ -n "$single_prof_csv" ]; then
        if [ "$LANG_MODE" = "en" ]; then
          printf 'GLYPH_LINE%sinfo%s%s appears to use only the Default profile; create a dedicated Profile per Claude account and disable browser built-in Secure DNS (DoH).\n' "$US_SEP" "$US_SEP" "$single_prof_csv"
        else
          printf 'GLYPH_LINE%sinfo%s检测到 %s 当前仅使用 Default 单配置文件；建议为每个 Claude 账号新建独立 Profile，并关闭浏览器内置「安全 DNS (DoH)」。\n' "$US_SEP" "$US_SEP" "$single_prof_csv"
        fi
      fi
    fi
    if [ "$is_clean" -ne 1 ] && [ "$incomplete" -ne 1 ]; then
      printf 'SEP\n'
      printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_cmd"
      if [ "$LANG_MODE" = "en" ]; then
        printf 'CMD_DIM%sTelemetry/sessions/backups: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup\n' "$US_SEP"
        if [ "$PLATFORM" = "darwin" ]; then
          printf 'CMD_DIM%smacOS Keychain: security delete-generic-password -s "Claude Code-credentials"; security delete-generic-password -s "Claude Safe Storage"\n' "$US_SEP"
          printf 'CMD_DIM%sDesktop residue: rm -rf ~/Library/Application\\ Support/Claude ~/Library/Caches/com.anthropic.claudefordesktop* ~/Library/HTTPStorages/com.anthropic.claudefordesktop* ~/Library/WebKit/com.anthropic.claudefordesktop* ~/Library/Logs/Claude\n' "$US_SEP"
        fi
        printf 'CMD_DIM%sTracking IDs: back up & move ~/.claude.json (or strip userID/anonymousId/machineID/oauthAccount keys)\n' "$US_SEP"
      else
        printf 'CMD_DIM%s清遥测/会话/备份: rm -rf ~/.claude/telemetry ~/.claude/statsig ~/.claude/projects ~/.claude/backups ~/.claude/session-env ~/.claude/history.jsonl ~/.claude/stats-cache.json ~/.claude/.credentials.json ~/.claude.json.backup\n' "$US_SEP"
        if [ "$PLATFORM" = "darwin" ]; then
          printf 'CMD_DIM%s清钥匙串凭据: security delete-generic-password -s "Claude Code-credentials"; security delete-generic-password -s "Claude Safe Storage"\n' "$US_SEP"
          printf 'CMD_DIM%s清桌面残留: rm -rf ~/Library/Application\\ Support/Claude ~/Library/Caches/com.anthropic.claudefordesktop* ~/Library/HTTPStorages/com.anthropic.claudefordesktop* ~/Library/WebKit/com.anthropic.claudefordesktop* ~/Library/Logs/Claude\n' "$US_SEP"
        fi
        printf 'CMD_DIM%s重置追踪主键: 备份后移走 ~/.claude.json（或删除其中的 userID/anonymousId/machineID/oauthAccount 字段）\n' "$US_SEP"
      fi
    fi
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$c_sec_man"
    if [ "$LANG_MODE" = "en" ]; then
      printf 'BULLET_DIM%sCredentials: Search "claude" & "anthropic" in macOS Keychain Access or Windows Credential Manager and delete old entries.\n' "$US_SEP"
      printf 'BULLET_DIM%sBrowser isolation: Create a fresh Browser Profile (signing out alone leaves LocalStorage/IndexedDB) and avoid anti-detect browsers.\n' "$US_SEP"
      printf 'BULLET_DIM%sSite data: If reusing a profile, clear site data for claude.ai, anthropic.com, and stripe.com (including Stripe Link).\n' "$US_SEP"
      printf 'BULLET_DIM%sExit IP: If banned on a datacenter IP, swap to a clean residential exit too — local cleanup alone will not save a flagged IP.\n' "$US_SEP"
    else
      printf 'BULLET_DIM%s系统凭据：macOS「钥匙串访问」或 Windows「凭据管理器」搜 claude / anthropic 删除旧条目。\n' "$US_SEP"
      printf 'BULLET_DIM%s浏览器隔离：新建独立 Profile（勿只点退登），避免使用反指纹浏览器。\n' "$US_SEP"
      printf 'BULLET_DIM%s彻底清站：若沿用原浏览器，清除 claude.ai、anthropic.com、stripe.com（含 Stripe Link）站点数据。\n' "$US_SEP"
      printf 'BULLET_DIM%s出口更换：若旧号在该 IP 被封（尤其机房 IP），务必同时更换干净住宅出口，否则清机无效。\n' "$US_SEP"
    fi
    printf 'SEP\n'
    printf 'DIM%s%s\n' "$US_SEP" "$c_footer"
  } | render_box_stream

  if [ "$STRICT_MODE" -eq 1 ] && [ "$is_clean" -ne 1 ]; then
    exit 1
  fi
  exit 0
}

run_watch_mode() {
  local w_proxy="" w_mode="Direct / TUN" w_env_pinned=0
  if [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
    w_proxy="$ENV_RAW_PRIMARY"; w_mode="ENV Proxy"; w_env_pinned=1
  elif [ "$SYS_PROXY_ENABLED" -eq 1 ] && [ -n "$SYS_PROXY_URL" ]; then
    w_proxy="$SYS_PROXY_URL"; w_mode="System Proxy"
  elif [ "$TUN_MODE" -eq 1 ] && [ "$TUN_ROUTE_ACTIVE" -eq 1 ]; then
    w_mode="TUN (${TUN_IFACE})"
  fi

  ALLOW_TUN_DIRECT=0
  if [ -z "$w_proxy" ] && [ "$FULL_MODE" -eq 0 ]; then
    if [ "$TUN_MODE" -eq 1 ] && [ "$TUN_ROUTE_ACTIVE" -eq 1 ]; then
      ALLOW_TUN_DIRECT=1
    else
      [ "$LANG_MODE" = "en" ] && w_mode="Proxy unavailable" || w_mode="无可用代理"
    fi
  fi
  local w_timeout
  if [ "$TIMEOUT_EXPLICIT" -eq 1 ]; then
    w_timeout="$TIMEOUT_SEC"
  else
    w_timeout="$(LC_ALL=C awk "BEGIN { t = $TIMEOUT_MS / 1000; if (t > 4) t = 4; printf \"%.2f\", t }")"
  fi

  local c_rst="" c_bold="" c_dim="" c_red="" c_grn="" c_ylw=""
  if [ "$NO_COLOR_MODE" -ne 1 ]; then
    c_rst="$(printf '\033[0m')"
    c_bold="$(printf '\033[1m')"
    c_dim="$(printf '\033[2m')"
    c_red="$(printf '\033[31m')"
    c_grn="$(printf '\033[32m')"
    c_ylw="$(printf '\033[33m')"
  fi

  local w_banner w_ok_msg w_drift_msg w_leak_msg w_err_msg w_down_msg w_to_msg w_http_msg
  if [ "$LANG_MODE" = "en" ]; then
    w_banner="Live Connectivity & Egress Monitor · Ctrl+C to stop"
    w_ok_msg="Exit stable"; w_drift_msg="Same-country IP shift"; w_leak_msg="Unsupported exit region"
    w_down_msg="Proxy unavailable"; w_to_msg="Request timed out"; w_http_msg="HTTP error"; w_err_msg="Unverified exit"
  else
    w_banner="实时连接状态与出口漂移监测 · 按 Ctrl+C 结束"
    w_ok_msg="出口稳定"; w_drift_msg="同区换 IP（漂移）"; w_leak_msg="出口位于不支持地区"
    w_down_msg="无可用代理"; w_to_msg="请求超时"; w_http_msg="站点响应异常"; w_err_msg="无法确认出口"
  fi

  if [ "$JSON_MODE" -ne 1 ]; then
    printf '%s%s%s\n' "$c_bold" "$w_banner" "$c_rst"
    if [ "$LANG_MODE" = "en" ]; then
      printf '%sProbe mode: %s%s\n' "$c_dim" "$w_mode" "$c_rst"
    else
      printf '%s当前监控模式: %s%s\n' "$c_dim" "$w_mode" "$c_rst"
    fi
  fi

  WATCH_STOP=0
  WATCH_SLEEP_PID=""
  trap 'WATCH_STOP=1; [ -n "${WATCH_SLEEP_PID:-}" ] && kill "$WATCH_SLEEP_PID" 2>/dev/null || true' INT TERM

  local base_ip="" base_cc="" ticks=0 drifts=0 country_drifts=0 wake_events=0 wake_burst=0 leaks=0 errors=0
  while [ "$WATCH_STOP" -eq 0 ]; do
    if [ "$WATCH_COUNT" -gt 0 ] && [ "$ticks" -ge "$WATCH_COUNT" ]; then
      break
    fi

    local is_wake_check=0
    if [ "$wake_burst" -gt 0 ]; then
      is_wake_check=1
      wake_burst=$((wake_burst - 1))
    fi

    local ts clk t_rc=0 t_out="" t_ip="" t_cc="" t_colo="" t_ms=""
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "")"
    clk="$(date +%H:%M:%S 2>/dev/null || echo "--:--:--")"

    # Refresh OS proxy and TUN route per tick when not pinned by shell env proxy
    if [ "$w_env_pinned" -ne 1 ] && [ "$ticks" -gt 0 ]; then
      detect_system_proxy
      detect_tun_route
      w_proxy="$SYS_PROXY_URL"
      ALLOW_TUN_DIRECT=0
      if [ -z "$w_proxy" ] && [ "$FULL_MODE" -eq 0 ] && [ "$TUN_MODE" -eq 1 ] && [ "$TUN_ROUTE_ACTIVE" -eq 1 ]; then
        ALLOW_TUN_DIRECT=1
      fi
    fi

    local curl_w_proxy=""
    [ -n "$w_proxy" ] && curl_w_proxy="$(curl_proxy_arg "$w_proxy")"
    if [ -n "$curl_w_proxy" ]; then
      t_out="$(probe_curl -fsS --max-time "$w_timeout" -x "$curl_w_proxy" -w '\n__TIME__=%{time_total}' "https://claude.ai/cdn-cgi/trace" 2>/dev/null)" || t_rc=$?
    else
      t_out="$(probe_curl -4 --noproxy '*' -fsS --max-time "$w_timeout" -w '\n__TIME__=%{time_total}' "https://claude.ai/cdn-cgi/trace" 2>/dev/null)" || t_rc=$?
    fi

    if [ "$t_rc" -eq 0 ] && [ -n "$t_out" ]; then
      t_ip="$(printf '%s\n' "$t_out" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      t_cc="$(to_upper "$(printf '%s\n' "$t_out" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
      t_colo="$(to_upper "$(printf '%s\n' "$t_out" | awk -F= '$1=="colo" {print $2; exit}' | tr -d '\r')")"
      t_ms="$(printf '%s\n' "$t_out" | LC_ALL=C awk -F= '$1=="__TIME__" {printf "%d", $2 * 1000; exit}')"
    fi

    local st="ok" reg="unknown" ip_out="" drift_kind=""
    ticks=$((ticks + 1))
    if is_valid_ip "$t_ip" && [ "$(classify_region "$t_cc")" != "unknown" ]; then
      reg="$(classify_region "$t_cc")"
      [[ "$t_colo" =~ ^[A-Z]{3}$ ]] || t_colo=""
      ip_out="$(mask_ip_addr "$t_ip")"
      if [ "$reg" = "unsupported" ]; then
        st="leak"; leaks=$((leaks + 1))
      elif [ -n "$base_ip" ] && [ -n "$base_cc" ] && [ -n "$t_cc" ] && [ "$t_cc" != "$base_cc" ]; then
        st="drift"; drift_kind="country"; drifts=$((drifts + 1)); country_drifts=$((country_drifts + 1))
      elif [ -n "$base_ip" ] && [ "$t_ip" != "$base_ip" ]; then
        st="drift"; drift_kind="ip"; drifts=$((drifts + 1))
      else
        [ -z "$base_ip" ] && { base_ip="$t_ip"; base_cc="$t_cc"; }
      fi
    else
      t_ip=""; errors=$((errors + 1))
      case "$t_rc" in
        28) st=timeout ;;
        22) st=http_error ;;
        5|7|97) st=proxy_down; [ -z "$w_proxy" ] && { [ "$FULL_MODE" -eq 1 ] || [ "$ALLOW_TUN_DIRECT" -eq 1 ]; } && st=unknown ;;
        *) st=unknown ;;
      esac
    fi

    if [ "$JSON_MODE" -eq 1 ]; then
      local ip_json="null" cc_json="null" colo_json="null" reach_json="false" extra_json=""
      if [ -n "$t_ip" ]; then
        reach_json="true"
        ip_json="\"$(json_escape "$ip_out")\""
        [ -n "$t_cc" ] && cc_json="\"$(json_escape "$t_cc")\""
        [ -n "$t_colo" ] && colo_json="\"$(json_escape "$t_colo")\""
      fi
      [ -n "$drift_kind" ] && extra_json="${extra_json},\"driftKind\":\"${drift_kind}\""
      [ "$drift_kind" = "country" ] && [ -n "$base_cc" ] && extra_json="${extra_json},\"fromCountry\":\"$(json_escape "$base_cc")\""
      [ "$is_wake_check" -eq 1 ] && extra_json="${extra_json},\"wakeCheck\":true"
      printf '{"timestamp":"%s","state":"%s","reachable":%s,"ip":%s,"countryCode":%s,"colo":%s,"regionStatus":"%s","timingMs":%s%s}\n' \
        "$(json_escape "$ts")" "$st" "$reach_json" "$ip_json" "$cc_json" "$colo_json" "$reg" "${t_ms:-null}" "$extra_json"
    else
      local loc="${t_cc:-?}"
      [ -n "$t_colo" ] && loc="${loc}·${t_colo}"
      local wake_tag=""
      [ "$is_wake_check" -eq 1 ] && wake_tag=" [wake]"
      case "$st" in
        ok) printf '%s%s%s  %s● OK     %s  %s (%s)  %s%s (%sms)%s%s\n' "$c_dim" "$clk" "$c_rst" "$c_grn" "$c_rst" "$ip_out" "$loc" "$c_dim" "$w_ok_msg" "${t_ms:-?}" "$c_rst" "$wake_tag" ;;
        drift)
          if [ "$drift_kind" = "country" ]; then
            local jump_msg=""
            if [ "$LANG_MODE" = "en" ]; then
              jump_msg="Cross-country jump (${base_cc:-?}->${t_cc:-?}) · auto-switch risk"
            else
              jump_msg="跨区跳变 (${base_cc:-?}→${t_cc:-?}) · 疑似自动测速切换"
            fi
            printf '%s%s%s  %s✖ JUMP   %s  %s (%s)  %s%s%s' "$c_dim" "$clk" "$c_rst" "$c_red" "$c_rst" "$ip_out" "$loc" "$c_red" "$jump_msg" "$c_rst"
            [ -t 1 ] && [ "$NO_COLOR_MODE" -ne 1 ] && printf '\007'
            printf '\n'
          else
            printf '%s%s%s  %s▲ DRIFT  %s  %s (%s)  %s%s%s\n' "$c_dim" "$clk" "$c_rst" "$c_ylw" "$c_rst" "$ip_out" "$loc" "$c_ylw" "$w_drift_msg" "$c_rst"
          fi
          ;;
        leak)
          printf '%s%s%s  %s✖ LEAK   %s  %s (%s)  %s%s%s' "$c_dim" "$clk" "$c_rst" "$c_red" "$c_rst" "$ip_out" "$loc" "$c_red" "$w_leak_msg" "$c_rst"
          [ -t 1 ] && [ "$NO_COLOR_MODE" -ne 1 ] && printf '\007'
          printf '\n'
          ;;
        proxy_down) printf '%s%s%s  %sPROXY_DOWN%s  %s\n' "$c_dim" "$clk" "$c_rst" "$c_ylw" "$c_rst" "$w_down_msg" ;;
        timeout) printf '%s%s%s  %sTIMEOUT%s  %s\n' "$c_dim" "$clk" "$c_rst" "$c_ylw" "$c_rst" "$w_to_msg" ;;
        http_error) printf '%s%s%s  %sHTTP_ERROR%s  %s\n' "$c_dim" "$clk" "$c_rst" "$c_ylw" "$c_rst" "$w_http_msg" ;;
        *) printf '%s%s%s  %sUNKNOWN%s  %s\n' "$c_dim" "$clk" "$c_rst" "$c_ylw" "$c_rst" "$w_err_msg" ;;
      esac
    fi

    if [ "$WATCH_COUNT" -gt 0 ] && [ "$ticks" -ge "$WATCH_COUNT" ]; then
      break
    fi
    if [ "$WATCH_STOP" -eq 0 ]; then
      local wait_s="$WATCH_INTERVAL"
      [ "$wake_burst" -gt 0 ] && wait_s=1
      local before_s after_s elapsed_s
      before_s="$(date +%s 2>/dev/null || echo 0)"
      sleep "$wait_s" &
      WATCH_SLEEP_PID=$!
      wait "$WATCH_SLEEP_PID" 2>/dev/null || true
      WATCH_SLEEP_PID=""
      after_s="$(date +%s 2>/dev/null || echo 0)"
      elapsed_s=$((after_s - before_s))
      if [ "$WATCH_STOP" -eq 0 ] && [ "$before_s" -gt 0 ] && [ "$elapsed_s" -gt $((wait_s * 2 + 3)) ]; then
        wake_events=$((wake_events + 1))
        wake_burst=2
        if [ "$JSON_MODE" -ne 1 ]; then
          local wclk
          wclk="$(date +%H:%M:%S 2>/dev/null || echo "--:--:--")"
          if [ "$LANG_MODE" = "en" ]; then
            printf '%s%s%s  %s⚡ WAKE  %s  %sSystem wake detected (%ds gap); running burst re-check%s\n' "$c_dim" "$wclk" "$c_rst" "$c_ylw" "$c_rst" "$c_ylw" "$elapsed_s" "$c_rst"
          else
            printf '%s%s%s  %s⚡ WAKE  %s  %s检测到系统休眠唤醒（间隔 %ds），立即高频复检出口%s\n' "$c_dim" "$wclk" "$c_rst" "$c_ylw" "$c_rst" "$c_ylw" "$elapsed_s" "$c_rst"
          fi
        fi
      fi
    else
      break
    fi
  done

  trap - INT TERM
  if [ "$JSON_MODE" -ne 1 ]; then
    local j_part="" wk_part=""
    if [ "$LANG_MODE" = "en" ]; then
      [ "$country_drifts" -gt 0 ] && j_part=" (${country_drifts} cross-country)"
      [ "$wake_events" -gt 0 ] && wk_part=" | wakes ${wake_events}"
      printf '%sStopped · %d ticks | drifts %d%s | leaks %d | errors %d%s%s\n' "$c_dim" "$ticks" "$drifts" "$j_part" "$leaks" "$errors" "$wk_part" "$c_rst"
    else
      [ "$country_drifts" -gt 0 ] && j_part="（跨区 ${country_drifts}）"
      [ "$wake_events" -gt 0 ] && wk_part=" | 唤醒 ${wake_events}"
      printf '%s监测结束 · 共 %d 次 | 漂移 %d%s | 不支持地区 %d | 异常 %d%s%s\n' "$c_dim" "$ticks" "$drifts" "$j_part" "$leaks" "$errors" "$wk_part" "$c_rst"
    fi
  fi
  if [ "$STRICT_MODE" -eq 1 ]; then
    if [ "$leaks" -gt 0 ] || [ "$errors" -gt 0 ]; then
      exit 1
    fi
  fi
  exit 0
}

[ "$CLEANUP_MODE" -eq 1 ] && run_cleanup_check
[ "$WATCH_MODE" -eq 1 ] && run_watch_mode

# --- 2. Egress IPv4 Probes (claude.ai trace primary + IP enrichment + fallback) ---

enrich_ip_meta() {
  local target_ip="$1"
  local proxy_arg="$2"
  is_valid_ip "$target_ip" || return 1
  local c_proxy=""
  [ -n "$proxy_arg" ] && c_proxy="$(curl_proxy_arg "$proxy_arg")"
  local e_body=""
  if [ -n "$c_proxy" ]; then
    e_body="$(probe_curl -fsS --max-time "$META_TIMEOUT" -x "$c_proxy" "https://ipwho.is/${target_ip}" 2>/dev/null || true)"
  else
    e_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$META_TIMEOUT" "https://ipwho.is/${target_ip}" 2>/dev/null || true)"
  fi
  if [ -n "$e_body" ] && [ "$(json_get_path "$e_body" "success")" != "false" ] && [ "$(json_get_path "$e_body" "ip")" = "$target_ip" ]; then
    local asn_raw
    asn_raw="$(json_get_path "$e_body" "connection.asn")"
    [ -n "$asn_raw" ] && RES_ASN="AS$asn_raw"
    RES_ORG="$(json_get_path "$e_body" "connection.org")"
    RES_ISP="$(json_get_path "$e_body" "connection.isp")"
    RES_META_CC="$(to_upper "$(json_get_path "$e_body" "country_code")")"
    [ -z "$RES_CC" ] && RES_CC="$RES_META_CC"
    return 0
  fi

  if [ -n "$c_proxy" ]; then
    e_body="$(probe_curl -fsS --max-time "$META_TIMEOUT" -x "$c_proxy" "https://ipinfo.io/${target_ip}/json" 2>/dev/null || true)"
  else
    e_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$META_TIMEOUT" "https://ipinfo.io/${target_ip}/json" 2>/dev/null || true)"
  fi
  if [ -n "$e_body" ] && [ "$(json_get_path "$e_body" "ip")" = "$target_ip" ]; then
    local org_full
    org_full="$(json_get_path "$e_body" "org")"
    RES_ASN="$(printf '%s' "$org_full" | sed -nE 's/^([Aa][Ss][0-9]+)[[:space:]]*.*$/\1/p' | tr '[:lower:]' '[:upper:]')"
    RES_ORG="$(printf '%s' "$org_full" | sed -E 's/^[Aa][Ss][0-9]+[[:space:]]*//')"
    [ -z "$RES_ORG" ] && RES_ORG="$org_full"
    RES_META_CC="$(to_upper "$(json_get_path "$e_body" "country")")"
    [ -z "$RES_CC" ] && RES_CC="$RES_META_CC"
    return 0
  fi
  return 1
}

probe_ip_risk() {
  local target_ip="$1"
  local proxy_arg="$2"
  is_valid_ip "$target_ip" || return 1
  local c_proxy=""
  [ -n "$proxy_arg" ] && c_proxy="$(curl_proxy_arg "$proxy_arg")"
  local r_body=""

  # 1) Primary HTTPS risk + ASN intelligence: api.ipquery.io
  if [ -n "$c_proxy" ]; then
    r_body="$(probe_curl -fsS --max-time "$RISK_TIMEOUT" -x "$c_proxy" "https://api.ipquery.io/${target_ip}" 2>/dev/null || true)"
  else
    r_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$RISK_TIMEOUT" "https://api.ipquery.io/${target_ip}" 2>/dev/null || true)"
  fi
  if [ -n "$r_body" ]; then
    local q_asn q_org q_isp
    q_asn="$(json_get_path "$r_body" "isp.asn")"
    q_org="$(json_get_path "$r_body" "isp.org")"
    q_isp="$(json_get_path "$r_body" "isp.isp")"
    [ -z "$RES_ASN" ] && [ -n "$q_asn" ] && RES_ASN="$(to_upper "$q_asn")"
    [ -z "$RES_ORG" ] && [ -n "$q_org" ] && RES_ORG="$q_org"
    [ -z "$RES_ISP" ] && [ -n "$q_isp" ] && RES_ISP="$q_isp"
    local hc_type
    hc_type="$(classify_asn_high_conf "$RES_ASN")"
    if [ "$hc_type" != "unknown" ]; then
      RES_ASN_TYPE="$hc_type"
      return 0
    fi
    if printf '%s' "$r_body" | grep -Eq '"is_vpn"[[:space:]]*:[[:space:]]*true|"is_tor"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="vpn"; return 0
    elif printf '%s' "$r_body" | grep -Eq '"is_datacenter"[[:space:]]*:[[:space:]]*true|"is_proxy"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="datacenter"; return 0
    elif printf '%s' "$r_body" | grep -Eq '"is_mobile"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="residential"; return 0
    fi
    local re_type
    re_type="$(classify_asn "$RES_ASN" "$RES_ORG" "$RES_ISP")"
    if [ "$re_type" != "unknown" ]; then
      RES_ASN_TYPE="$re_type"
      return 0
    fi
  fi

  # 2) Secondary HTTPS fallback: api.ipapi.is (never uses plaintext HTTP)
  if [ -n "$c_proxy" ]; then
    r_body="$(probe_curl -fsS --max-time "$RISK_TIMEOUT" -x "$c_proxy" "https://api.ipapi.is/?q=${target_ip}" 2>/dev/null || true)"
  else
    r_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$RISK_TIMEOUT" "https://api.ipapi.is/?q=${target_ip}" 2>/dev/null || true)"
  fi
  if [ -n "$r_body" ]; then
    local a_num a_org a_comp
    a_num="$(json_get_path "$r_body" "asn.asn")"
    a_org="$(json_get_path "$r_body" "asn.org")"
    a_comp="$(json_get_path "$r_body" "company.name")"
    if [ -z "$RES_ASN" ] && [ -n "$a_num" ]; then
      case "$a_num" in
        [Aa][Ss]*) RES_ASN="$(to_upper "$a_num")" ;;
        [0-9]*) RES_ASN="AS${a_num}" ;;
      esac
    fi
    [ -z "$RES_ORG" ] && [ -n "$a_org" ] && RES_ORG="$a_org"
    [ -z "$RES_ORG" ] && [ -n "$a_comp" ] && RES_ORG="$a_comp"
    [ -z "$RES_ISP" ] && [ -n "$a_comp" ] && RES_ISP="$a_comp"
    local hc_type2
    hc_type2="$(classify_asn_high_conf "$RES_ASN")"
    if [ "$hc_type2" != "unknown" ]; then
      RES_ASN_TYPE="$hc_type2"
      return 0
    fi
    if printf '%s' "$r_body" | grep -Eq '"is_vpn"[[:space:]]*:[[:space:]]*true|"is_tor"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="vpn"; return 0
    elif printf '%s' "$r_body" | grep -Eq '"is_datacenter"[[:space:]]*:[[:space:]]*true|"is_proxy"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="datacenter"; return 0
    elif printf '%s' "$r_body" | grep -Eq '"is_mobile"[[:space:]]*:[[:space:]]*true'; then
      RES_ASN_TYPE="residential"; return 0
    fi
    local re_type2
    re_type2="$(classify_asn "$RES_ASN" "$RES_ORG" "$RES_ISP")"
    if [ "$re_type2" != "unknown" ]; then
      RES_ASN_TYPE="$re_type2"
      return 0
    fi
  fi
  return 1
}

compute_clock_skew() {
  local raw_ts="$1"
  [ -n "$raw_ts" ] || return 0
  local now_s
  now_s="$(date +%s 2>/dev/null || echo 0)"
  [ "${now_s:-0}" -gt 1577836800 ] || return 0
  LC_ALL=C awk -v now="$now_s" -v srv="$raw_ts" 'BEGIN {
    if (srv ~ /^[0-9]+(\.[0-9]+)?$/ && (srv + 0) > 1577836800) {
      d = now - (srv + 0)
      printf "%d", (d >= 0 ? int(d + 0.5) : -int(-d + 0.5))
    }
  }'
}

probe_egress_v4() {
  local proxy_arg="$1"
  local enrich_mode="${2:-1}"
  local c_proxy=""
  [ -n "$proxy_arg" ] && c_proxy="$(curl_proxy_arg "$proxy_arg")"
  local provider_start=$SECONDS
  local req_t="$TIMEOUT_SEC"
  [ "$enrich_mode" -eq 0 ] && req_t="$FAST_TIMEOUT_SEC"

  RES_META_CC=""
  RES_EVIDENCE=unavailable
  RES_PROXY_DOWN=0
  RES_OK=0
  RES_IP=""
  RES_CC=""
  RES_COLO=""
  RES_WARP=""
  RES_ASN=""
  RES_ORG=""
  RES_ISP=""
  RES_REGION_STATUS="unknown"
  RES_ASN_TYPE="unknown"
  RES_CLOCK_SKEW=""

  local body=""
  # 0) Primary: claude.ai/cdn-cgi/trace (true Anthropic-facing exit under rule mode)
  if [ -n "$c_proxy" ]; then
    local trace_rc=0
    body="$(probe_curl -fsS --max-time "$req_t" -x "$c_proxy" "https://claude.ai/cdn-cgi/trace" 2>/dev/null)" || trace_rc=$?
    case "$trace_rc" in 5|7|97) RES_PROXY_DOWN=1; return 0 ;; esac
  else
    body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$req_t" "https://claude.ai/cdn-cgi/trace" 2>/dev/null || true)"
  fi
  if [ -n "$body" ]; then
    RES_IP="$(printf '%s\n' "$body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
    if [ -n "$RES_IP" ]; then
      RES_OK=1
      RES_CC="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
      RES_COLO="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="colo" {print $2; exit}' | tr -d '\r')")"
      RES_WARP="$(to_lower "$(printf '%s\n' "$body" | awk -F= '$1=="warp" {print $2; exit}' | tr -d '\r')")"
      local raw_ts=""
      raw_ts="$(printf '%s\n' "$body" | awk -F= '$1=="ts" {print $2; exit}' | tr -d '\r')"
      RES_CLOCK_SKEW="$(compute_clock_skew "$raw_ts")"
      if ! is_valid_ip "$RES_IP" || [ "$(classify_region "$RES_CC")" = unknown ]; then
        RES_OK=0; RES_IP=""; RES_CC=""; RES_COLO=""; RES_WARP=""; RES_CLOCK_SKEW=""
      else
        RES_EVIDENCE=verified
      fi
      if [ "$RES_OK" -eq 1 ] && [ "$enrich_mode" -eq 1 ]; then
        enrich_ip_meta "$RES_IP" "$proxy_arg" || true
      fi
    fi
  fi

  # 1) ipwho.is fallback
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$c_proxy" ]; then
      local p1_rc=0
      body="$(probe_curl -fsS --max-time "$req_t" -x "$c_proxy" "https://ipwho.is/" 2>/dev/null)" || p1_rc=$?
      case "$p1_rc" in 5|7|97) RES_PROXY_DOWN=1; return 0 ;; esac
    else
      body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$req_t" "https://ipwho.is/" 2>/dev/null || true)"
    fi
    if [ -n "$body" ] && [ "$(json_get_path "$body" "success")" != "false" ]; then
      RES_IP="$(json_get_path "$body" "ip")"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(json_get_path "$body" "country_code")")"
        local asn_raw
        asn_raw="$(json_get_path "$body" "connection.asn")"
        [ -n "$asn_raw" ] && RES_ASN="AS$asn_raw"
        RES_ORG="$(json_get_path "$body" "connection.org")"
        RES_ISP="$(json_get_path "$body" "connection.isp")"
      fi
    fi
  fi

  # 2) ipinfo.io (full mode only)
  if [ "$RES_OK" -ne 1 ] && [ "$enrich_mode" -eq 1 ]; then
    if [ -n "$c_proxy" ]; then
      body="$(probe_curl -fsS --max-time "$req_t" -x "$c_proxy" "https://ipinfo.io/json" 2>/dev/null || true)"
    else
      body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$req_t" "https://ipinfo.io/json" 2>/dev/null || true)"
    fi
    if [ -n "$body" ]; then
      RES_IP="$(json_get_path "$body" "ip")"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(json_get_path "$body" "country")")"
        local org_full
        org_full="$(json_get_path "$body" "org")"
        RES_ASN="$(printf '%s' "$org_full" | sed -nE 's/^([Aa][Ss][0-9]+)[[:space:]]*.*$/\1/p' | tr '[:lower:]' '[:upper:]')"
        RES_ORG="$(printf '%s' "$org_full" | sed -E 's/^[Aa][Ss][0-9]+[[:space:]]*//')"
        [ -z "$RES_ORG" ] && RES_ORG="$org_full"
      fi
    fi
  fi

  # 3) ipapi.co (full mode only)
  if [ "$RES_OK" -ne 1 ] && [ "$enrich_mode" -eq 1 ]; then
    if [ -n "$c_proxy" ]; then
      body="$(probe_curl -fsS --max-time "$req_t" -x "$c_proxy" "https://ipapi.co/json/" 2>/dev/null || true)"
    else
      body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$req_t" "https://ipapi.co/json/" 2>/dev/null || true)"
    fi
    if [ -n "$body" ] && [ -z "$(json_get_path "$body" "error")" ]; then
      RES_IP="$(json_get_path "$body" "ip")"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(json_get_path "$body" "country_code")")"
        RES_ASN="$(to_upper "$(json_get_path "$body" "asn")")"
        RES_ORG="$(json_get_path "$body" "org")"
        RES_ISP="$RES_ORG"
      fi
    fi
  fi

  # 4) cloudflare trace
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$c_proxy" ]; then
      body="$(probe_curl -fsS --max-time "$req_t" -x "$c_proxy" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    else
      body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$req_t" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    fi
    if [ -n "$body" ]; then
      RES_IP="$(printf '%s\n' "$body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
        local cf_ts=""
        cf_ts="$(printf '%s\n' "$body" | awk -F= '$1=="ts" {print $2; exit}' | tr -d '\r')"
        RES_CLOCK_SKEW="$(compute_clock_skew "$cf_ts")"
      fi
    fi
  fi

  if ! is_valid_ip "$RES_IP" || ! [[ "$RES_CC" =~ ^[A-Z]{2}$ ]]; then
    RES_OK=0; RES_IP=""; RES_CC=""
  fi
  if [ "$RES_OK" -eq 1 ]; then
    [ "$RES_EVIDENCE" = verified ] || RES_EVIDENCE=reference
    RES_REGION_STATUS="$(classify_region "$RES_CC")"
    if [ "$RES_WARP" = "on" ] || [ "$RES_WARP" = "plus" ]; then
      RES_ASN_TYPE="vpn"
    else
      RES_ASN_TYPE="$(classify_asn "$RES_ASN" "$RES_ORG" "$RES_ISP")"
      if [ "$enrich_mode" -eq 1 ] && [ "$RES_ASN_TYPE" = "unknown" ] && [ -n "$RES_IP" ]; then
        probe_ip_risk "$RES_IP" "$proxy_arg" || true
      fi
    fi
  fi
}

write_egress_file() {
  local out_file="$1"
  {
    printf '%s\n' "$(sanitize_field "$RES_META_CC")"
    printf '%s\n' "$RES_EVIDENCE"
    printf '%s\n' "$(sanitize_field "$RES_OK")"
    printf '%s\n' "$(sanitize_field "$RES_IP")"
    printf '%s\n' "$(sanitize_field "$RES_CC")"
    printf '%s\n' "$(sanitize_field "$RES_COLO")"
    printf '%s\n' "$(sanitize_field "$RES_WARP")"
    printf '%s\n' "$(sanitize_field "$RES_ASN")"
    printf '%s\n' "$(sanitize_field "$RES_ORG")"
    printf '%s\n' "$(sanitize_field "$RES_ISP")"
    printf '%s\n' "$(sanitize_field "$RES_REGION_STATUS")"
    printf '%s\n' "$(sanitize_field "$RES_ASN_TYPE")"
    printf '%s\n' "${RES_PROXY_DOWN:-0}"
    printf '%s\n' "$(sanitize_field "${RES_CLOCK_SKEW:-}")"
  } > "$out_file"
}

read_egress_file() {
  local in_file="$1"
  RES_META_CC=""
  RES_EVIDENCE=unavailable
  RES_PROXY_DOWN=0
  RES_OK=0; RES_IP=""; RES_CC=""; RES_COLO=""; RES_WARP=""
  RES_ASN=""; RES_ORG=""; RES_ISP=""; RES_REGION_STATUS="unknown"; RES_ASN_TYPE="unknown"
  RES_CLOCK_SKEW=""
  [ -f "$in_file" ] || return 0
  {
    IFS= read -r RES_META_CC || RES_META_CC=""
    IFS= read -r RES_EVIDENCE || RES_EVIDENCE=unavailable
    IFS= read -r RES_OK || RES_OK=0
    IFS= read -r RES_IP || true
    IFS= read -r RES_CC || true
    IFS= read -r RES_COLO || true
    IFS= read -r RES_WARP || true
    IFS= read -r RES_ASN || true
    IFS= read -r RES_ORG || true
    IFS= read -r RES_ISP || true
    IFS= read -r RES_REGION_STATUS || true
    IFS= read -r RES_ASN_TYPE || true
    IFS= read -r RES_PROXY_DOWN || RES_PROXY_DOWN=0
    IFS= read -r RES_CLOCK_SKEW || RES_CLOCK_SKEW=""
  } < "$in_file"
  [ -z "$RES_OK" ] && RES_OK=0
  [ -z "$RES_PROXY_DOWN" ] && RES_PROXY_DOWN=0
  [ -z "$RES_REGION_STATUS" ] && RES_REGION_STATUS="unknown"
  [ -z "$RES_ASN_TYPE" ] && RES_ASN_TYPE="unknown"
}

ensure_active_enriched() {
  [ "$ACTIVE_OK" -eq 1 ] || return 0
  [ -n "$ACTIVE_IP" ] || return 0
  RES_IP="$ACTIVE_IP"; RES_CC="$ACTIVE_CC"; RES_COLO="$ACTIVE_COLO"; RES_WARP="$ACTIVE_WARP"
  RES_ASN="$ACTIVE_ASN"; RES_ORG="$ACTIVE_ORG"; RES_ISP="$ACTIVE_ISP"
  RES_ASN_TYPE="$ACTIVE_ASN_TYPE"
  if [ -z "$RES_ASN" ] && [ -z "$RES_ORG" ]; then
    enrich_ip_meta "$RES_IP" "$ACTIVE_PROXY_URL" || true
  fi
  if [ "$RES_WARP" = "on" ] || [ "$RES_WARP" = "plus" ]; then
    RES_ASN_TYPE="vpn"
  else
    RES_ASN_TYPE="$(classify_asn "$RES_ASN" "$RES_ORG" "$RES_ISP")"
    if [ "$RES_ASN_TYPE" = "unknown" ]; then
      probe_ip_risk "$RES_IP" "$ACTIVE_PROXY_URL" || true
    fi
  fi
  ACTIVE_META_CC="$RES_META_CC"
  ACTIVE_CC="$RES_CC"; ACTIVE_ASN="$RES_ASN"; ACTIVE_ORG="$RES_ORG"; ACTIVE_ISP="$RES_ISP"
  ACTIVE_REGION_STATUS="$(classify_region "$ACTIVE_CC")"
  ACTIVE_ASN_TYPE="$RES_ASN_TYPE"
}

probe_ipv6_direct_to_file() {
  local out_file="$1"
  local v6_reach=0 v6_ip="" v6_cc="" v6_body=""
  local v6_start=$SECONDS
  local v6_budget=$(( (TIMEOUT_MS + 999) / 1000 ))
  [ "$v6_budget" -gt 4 ] && v6_budget=4

  v6_body="$(probe_curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://claude.ai/cdn-cgi/trace" 2>/dev/null || true)"
  if [ -n "$v6_body" ]; then
    v6_ip="$(printf '%s\n' "$v6_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
    case "$v6_ip" in
      *:*)
        v6_reach=1
        v6_cc="$(to_upper "$(printf '%s\n' "$v6_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
        ;;
      *) v6_ip="" ;;
    esac
  fi

  if [ "$v6_reach" -ne 1 ] && [ $((SECONDS - v6_start)) -lt "$v6_budget" ]; then
    v6_body="$(probe_curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://api6.ip.sb/geoip" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(json_get_path "$v6_body" "ip")"
      case "$v6_ip" in
        *:*)
          v6_reach=1
          v6_cc="$(to_upper "$(json_get_path "$v6_body" "country_code")")"
          ;;
        *) v6_ip="" ;;
      esac
    fi
  fi

  if [ "$v6_reach" -ne 1 ] && [ $((SECONDS - v6_start)) -lt "$v6_budget" ]; then
    v6_body="$(probe_curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(printf '%s\n' "$v6_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      case "$v6_ip" in
        *:*)
          v6_reach=1
          v6_cc="$(to_upper "$(printf '%s\n' "$v6_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
          ;;
        *) v6_ip="" ;;
      esac
    fi
  fi

  if [ "$v6_reach" -ne 1 ] && [ $((SECONDS - v6_start)) -lt "$v6_budget" ]; then
    v6_body="$(probe_curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://api6.ipify.org?format=json" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(json_get_path "$v6_body" "ip")"
      case "$v6_ip" in
        *:*)
          v6_reach=1
          v6_cc=""
          ;;
        *) v6_ip="" ;;
      esac
    fi
  fi

  if ! is_valid_ip "$v6_ip"; then v6_reach=0; v6_ip=""; v6_cc=""; fi
  {
    printf '%s\n' "$v6_reach"
    printf '%s\n' "$(sanitize_field "$v6_ip")"
    printf '%s\n' "$(sanitize_field "$v6_cc")"
  } > "$out_file"
}

DIRECT_EVIDENCE=unavailable; DIRECT_OK=0; DIRECT_IP=""; DIRECT_CC=""; DIRECT_COLO=""; DIRECT_WARP=""; DIRECT_ASN=""; DIRECT_ORG=""; DIRECT_ISP=""; DIRECT_REGION_STATUS="unknown"; DIRECT_ASN_TYPE="unknown"; DIRECT_CLOCK_SKEW=""
ENV_EVIDENCE=unavailable; ENV_OK=0; ENV_IP=""; ENV_CC=""; ENV_COLO=""; ENV_WARP=""; ENV_ASN=""; ENV_ORG=""; ENV_ISP=""; ENV_REGION_STATUS="unknown"; ENV_ASN_TYPE="unknown"; ENV_CLOCK_SKEW=""
SYS_EVIDENCE=unavailable; SYS_OK=0; SYS_IP=""; SYS_CC=""; SYS_COLO=""; SYS_WARP=""; SYS_ASN=""; SYS_ORG=""; SYS_ISP=""; SYS_REGION_STATUS="unknown"; SYS_ASN_TYPE="unknown"; SYS_CLOCK_SKEW=""

ACTIVE_OK=0; ACTIVE_IP=""; ACTIVE_CC=""; ACTIVE_COLO=""; ACTIVE_WARP=""; ACTIVE_ASN=""; ACTIVE_ORG=""; ACTIVE_ISP=""; ACTIVE_REGION_STATUS="unknown"; ACTIVE_ASN_TYPE="unknown"; ACTIVE_IS_RELAY_VPS=0; ACTIVE_CLOCK_SKEW=""
ACTIVE_META_CC=""
ACTIVE_EVIDENCE=unavailable
ACTIVE_SOURCE="offline"
PROBE_ENABLED=0
ALLOW_TUN_DIRECT=0
if [ "$OFFLINE_MODE" -eq 0 ]; then
  ACTIVE_SOURCE=unverified
  if [ "$FULL_MODE" -eq 1 ] || [ -n "$ENV_RAW_PRIMARY$SYS_PROXY_URL" ]; then
    PROBE_ENABLED=1
  elif [ "$TUN_MODE" -eq 1 ] && [ "$TUN_ROUTE_ACTIVE" -eq 1 ]; then
    PROBE_ENABLED=1
    ALLOW_TUN_DIRECT=1
  fi
fi
ACTIVE_PROXY_URL=""
ACTIVE_PROXY_DOWN=0
ENV_PROXY_DOWN=0
SYS_PROXY_DOWN=0
ENV_PROXY_FAILED=0
SYS_PROXY_FAILED=0
EGRESS_STATUS="info"
API_TRACE_IP=""
API_TRACE_CC=""
API_CLOCK_SKEW=""
CLOCK_SKEW_SEC=""
CLOCK_SKEW_WARN=0
WEB_API_SPLIT_STATUS="info"
WEB_API_SPLIT_CODE="unavailable"
[ "$OFFLINE_MODE" -eq 1 ] && WEB_API_SPLIT_CODE="offline"

IPV6_STATUS="info"
IPV6_CODE="offline"
IPV6_REACHABLE=0
IPV6_IP=""
IPV6_CC=""
HAS_LOCAL_GLOBAL_V6=0
HAS_CN_GLOBAL_V6=0

TMP_PROBE_DIR=""
PROGRESS_SHOWN=0
clear_progress() {
  if [ "${PROGRESS_SHOWN:-0}" -eq 1 ]; then
    if [ "$NO_COLOR_MODE" -eq 0 ]; then
      printf '\r\033[K' >&2
    else
      printf '\r%60s\r' '' >&2
    fi
    PROGRESS_SHOWN=0
  fi
}
if [ "$PROBE_ENABLED" -eq 1 ]; then
  TMP_PROBE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cec-probe.XXXXXX")"
  trap 'clear_progress; rm -rf "${TMP_PROBE_DIR:-}"' EXIT
  if [ "$JSON_MODE" -eq 0 ] && [ "$OFFLINE_MODE" -eq 0 ] && [ "$WATCH_MODE" -eq 0 ] && [ "$CLEANUP_MODE" -eq 0 ] && [ -t 2 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      p_msg="Checking egress, proxies & Anthropic connectivity..."
    else
      p_msg="正在检测出口、代理与 Anthropic 连通性..."
    fi
    if [ "$NO_COLOR_MODE" -eq 0 ]; then
      printf '\033[2m%s\033[0m' "$p_msg" >&2
    else
      printf '%s' "$p_msg" >&2
    fi
    PROGRESS_SHOWN=1
  fi

  # Phase 1: run direct, env proxy, system proxy, and IPv6 probes concurrently
  p1_pids=""
  direct_enrich=1
  if [ -n "$ENV_RAW_PRIMARY" ] || [ -n "$SYS_PROXY_URL" ]; then
    direct_enrich=0
  fi
  if [ "$FULL_MODE" -eq 1 ] || [ "$ALLOW_TUN_DIRECT" -eq 1 ]; then
    (
      probe_egress_v4 "" "$direct_enrich"
      write_egress_file "${TMP_PROBE_DIR}/direct.out"
    ) &
    p1_pids="$p1_pids $!"
  fi

  if [ -n "$ENV_RAW_PRIMARY" ]; then
    (
      probe_egress_v4 "$ENV_RAW_PRIMARY" 1
      write_egress_file "${TMP_PROBE_DIR}/env.out"
    ) &
    p1_pids="$p1_pids $!"
  fi

  sys_enrich=1
  if [ -n "$SYS_PROXY_URL" ] && [ "$SYS_PROXY_URL" != "$ENV_RAW_PRIMARY" ]; then
    [ -n "$ENV_RAW_PRIMARY" ] && sys_enrich=0
    (
      probe_egress_v4 "$SYS_PROXY_URL" "$sys_enrich"
      write_egress_file "${TMP_PROBE_DIR}/sys.out"
    ) &
    p1_pids="$p1_pids $!"
  fi

  if [ "$FULL_MODE" -eq 1 ]; then
    (
      probe_ipv6_direct_to_file "${TMP_PROBE_DIR}/ipv6.out"
    ) &
    p1_pids="$p1_pids $!"
  fi

  for pid in $p1_pids; do
    wait "$pid" 2>/dev/null || true
  done

  read_egress_file "${TMP_PROBE_DIR}/direct.out"
  DIRECT_META_CC=$RES_META_CC; DIRECT_EVIDENCE=$RES_EVIDENCE; DIRECT_OK=$RES_OK; DIRECT_IP="$RES_IP"; DIRECT_CC="$RES_CC"; DIRECT_COLO="$RES_COLO"; DIRECT_WARP="$RES_WARP"; DIRECT_ASN="$RES_ASN"; DIRECT_ORG="$RES_ORG"; DIRECT_ISP="$RES_ISP"; DIRECT_REGION_STATUS="$RES_REGION_STATUS"; DIRECT_ASN_TYPE="$RES_ASN_TYPE"; DIRECT_CLOCK_SKEW="$RES_CLOCK_SKEW"

  if [ -n "$ENV_RAW_PRIMARY" ]; then
    read_egress_file "${TMP_PROBE_DIR}/env.out"
    ENV_META_CC=$RES_META_CC; ENV_EVIDENCE=$RES_EVIDENCE; ENV_PROXY_DOWN=$RES_PROXY_DOWN; ENV_OK=$RES_OK; ENV_IP="$RES_IP"; ENV_CC="$RES_CC"; ENV_COLO="$RES_COLO"; ENV_WARP="$RES_WARP"; ENV_ASN="$RES_ASN"; ENV_ORG="$RES_ORG"; ENV_ISP="$RES_ISP"; ENV_REGION_STATUS="$RES_REGION_STATUS"; ENV_ASN_TYPE="$RES_ASN_TYPE"; ENV_CLOCK_SKEW="$RES_CLOCK_SKEW"
    [ "$ENV_OK" -ne 1 ] && ENV_PROXY_FAILED=1
  fi

  if [ -n "$SYS_PROXY_URL" ]; then
    if [ "$SYS_PROXY_URL" = "$ENV_RAW_PRIMARY" ]; then
      SYS_META_CC=$ENV_META_CC; SYS_EVIDENCE=$ENV_EVIDENCE; SYS_PROXY_DOWN=$ENV_PROXY_DOWN; SYS_OK=$ENV_OK; SYS_IP="$ENV_IP"; SYS_CC="$ENV_CC"; SYS_COLO="$ENV_COLO"; SYS_WARP="$ENV_WARP"; SYS_ASN="$ENV_ASN"; SYS_ORG="$ENV_ORG"; SYS_ISP="$ENV_ISP"; SYS_REGION_STATUS="$ENV_REGION_STATUS"; SYS_ASN_TYPE="$ENV_ASN_TYPE"; SYS_CLOCK_SKEW="$ENV_CLOCK_SKEW"
    else
      read_egress_file "${TMP_PROBE_DIR}/sys.out"
      SYS_META_CC=$RES_META_CC; SYS_EVIDENCE=$RES_EVIDENCE; SYS_PROXY_DOWN=$RES_PROXY_DOWN; SYS_OK=$RES_OK; SYS_IP="$RES_IP"; SYS_CC="$RES_CC"; SYS_COLO="$RES_COLO"; SYS_WARP="$RES_WARP"; SYS_ASN="$RES_ASN"; SYS_ORG="$RES_ORG"; SYS_ISP="$RES_ISP"; SYS_REGION_STATUS="$RES_REGION_STATUS"; SYS_ASN_TYPE="$RES_ASN_TYPE"; SYS_CLOCK_SKEW="$RES_CLOCK_SKEW"
    fi
    [ "$SYS_OK" -ne 1 ] && SYS_PROXY_FAILED=1
  fi

  if [ -f "${TMP_PROBE_DIR}/ipv6.out" ]; then
    {
      IFS= read -r IPV6_REACHABLE || IPV6_REACHABLE=0
      IFS= read -r IPV6_IP || true
      IFS= read -r IPV6_CC || true
    } < "${TMP_PROBE_DIR}/ipv6.out"
    [ -z "$IPV6_REACHABLE" ] && IPV6_REACHABLE=0
  fi

  active_was_light=0
  if [ -n "$ENV_RAW_PRIMARY" ] && [ "$ENV_OK" -eq 1 ]; then
    ACTIVE_SOURCE="env_proxy"; ACTIVE_PROXY_URL="$ENV_RAW_PRIMARY"; ACTIVE_PROXY_DOWN=$ENV_PROXY_DOWN
    ACTIVE_META_CC=$ENV_META_CC; ACTIVE_EVIDENCE=$ENV_EVIDENCE; ACTIVE_OK=$ENV_OK; ACTIVE_IP="$ENV_IP"; ACTIVE_CC="$ENV_CC"; ACTIVE_COLO="$ENV_COLO"; ACTIVE_WARP="$ENV_WARP"; ACTIVE_ASN="$ENV_ASN"; ACTIVE_ORG="$ENV_ORG"; ACTIVE_ISP="$ENV_ISP"; ACTIVE_REGION_STATUS="$ENV_REGION_STATUS"; ACTIVE_ASN_TYPE="$ENV_ASN_TYPE"; ACTIVE_CLOCK_SKEW="$ENV_CLOCK_SKEW"
  elif [ -n "$SYS_PROXY_URL" ] && [ "$SYS_OK" -eq 1 ]; then
    ACTIVE_SOURCE="system_proxy"; ACTIVE_PROXY_URL="$SYS_PROXY_URL"; ACTIVE_PROXY_DOWN=$SYS_PROXY_DOWN
    ACTIVE_META_CC=$SYS_META_CC; ACTIVE_EVIDENCE=$SYS_EVIDENCE; ACTIVE_OK=$SYS_OK; ACTIVE_IP="$SYS_IP"; ACTIVE_CC="$SYS_CC"; ACTIVE_COLO="$SYS_COLO"; ACTIVE_WARP="$SYS_WARP"; ACTIVE_ASN="$SYS_ASN"; ACTIVE_ORG="$SYS_ORG"; ACTIVE_ISP="$SYS_ISP"; ACTIVE_REGION_STATUS="$SYS_REGION_STATUS"; ACTIVE_ASN_TYPE="$SYS_ASN_TYPE"; ACTIVE_CLOCK_SKEW="$SYS_CLOCK_SKEW"
    [ "$sys_enrich" -eq 0 ] && active_was_light=1
  elif [ -n "$ENV_RAW_PRIMARY" ]; then
    ACTIVE_SOURCE="env_proxy"; ACTIVE_PROXY_URL="$ENV_RAW_PRIMARY"; ACTIVE_PROXY_DOWN=$ENV_PROXY_DOWN
    ACTIVE_OK=$ENV_OK
  elif [ -n "$SYS_PROXY_URL" ]; then
    ACTIVE_SOURCE="system_proxy"; ACTIVE_PROXY_URL="$SYS_PROXY_URL"; ACTIVE_PROXY_DOWN=$SYS_PROXY_DOWN
    ACTIVE_OK=$SYS_OK
  else
    if [ "$ALLOW_TUN_DIRECT" -eq 1 ]; then
      ACTIVE_SOURCE="tun_proxy"
    else
      ACTIVE_SOURCE="direct"
    fi
    ACTIVE_PROXY_URL=""
    ACTIVE_META_CC=$DIRECT_META_CC; ACTIVE_EVIDENCE=$DIRECT_EVIDENCE; ACTIVE_OK=$DIRECT_OK; ACTIVE_IP="$DIRECT_IP"; ACTIVE_CC="$DIRECT_CC"; ACTIVE_COLO="$DIRECT_COLO"; ACTIVE_WARP="$DIRECT_WARP"; ACTIVE_ASN="$DIRECT_ASN"; ACTIVE_ORG="$DIRECT_ORG"; ACTIVE_ISP="$DIRECT_ISP"; ACTIVE_REGION_STATUS="$DIRECT_REGION_STATUS"; ACTIVE_ASN_TYPE="$DIRECT_ASN_TYPE"; ACTIVE_CLOCK_SKEW="$DIRECT_CLOCK_SKEW"
    [ "$direct_enrich" -eq 0 ] && active_was_light=1
    if [ "$ALLOW_TUN_DIRECT" -eq 1 ]; then
      DIRECT_OK=0; DIRECT_IP=""; DIRECT_CC=""; DIRECT_COLO=""; DIRECT_WARP=""; DIRECT_ASN=""; DIRECT_ORG=""; DIRECT_ISP=""; DIRECT_REGION_STATUS="unknown"; DIRECT_ASN_TYPE="unknown"
    fi
  fi

  if [ "$active_was_light" -eq 1 ] && [ "$ACTIVE_OK" -eq 1 ]; then
    ensure_active_enriched
  fi

  ACTIVE_IS_RELAY_VPS=0
  if [ "$ACTIVE_OK" -eq 1 ] && [ "$ACTIVE_ASN_TYPE" = "datacenter" ] && is_relay_vps_asn "$ACTIVE_ASN"; then
    ACTIVE_IS_RELAY_VPS=1
  fi
fi

# --- 3. Evaluate Proxy Split ---

PROXY_STATUS="pass"
PROXY_CODE="direct_or_tun"
PAC_IGNORED_BY_CLI=0
if [ "$SYS_PROXY_PAC" -eq 1 ] && [ "$ENV_PROXY_ENABLED" -ne 1 ] && [ "$TUN_ROUTE_ACTIVE" -ne 1 ]; then
  PAC_IGNORED_BY_CLI=1
fi

if [ "$NO_PROXY_BYPASSED" -eq 1 ] && [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  PROXY_STATUS="fail"
  PROXY_CODE="no_proxy_bypass"
elif [ "$ENV_PROXY_FAILED" -eq 1 ] || [ "$SYS_PROXY_FAILED" -eq 1 ]; then
  PROXY_STATUS=fail
  PROXY_CODE=env_proxy_unreachable
  [ "$SYS_PROXY_FAILED" -eq 1 ] && PROXY_CODE=system_proxy_unreachable
  [ "$SYS_PROXY_FAILED" -eq 1 ] && [ "$ENV_PROXY_FAILED" -eq 1 ] && PROXY_CODE=both_proxies_unreachable
elif [ "$PAC_IGNORED_BY_CLI" -eq 1 ]; then
  PROXY_STATUS="warn"
  PROXY_CODE="pac_ignored_by_cli"
elif [ "$PROBE_ENABLED" -eq 0 ] || [ "$SYS_PROXY_PAC" -eq 1 ]; then
  PROXY_STATUS=info; PROXY_CODE=unverified
elif [ "$SYS_PROXY_ENABLED" -eq 1 ] && [ "$ENV_PROXY_ENABLED" -ne 1 ]; then
  if [ "$DIRECT_REGION_STATUS" = "unsupported" ] || { [ -n "$DIRECT_CC" ] && [ -n "$SYS_CC" ] && [ "$DIRECT_CC" != "$SYS_CC" ]; }; then
    PROXY_STATUS="fail"
    PROXY_CODE="system_on_env_empty_split"
  elif [ -n "$DIRECT_IP" ] && [ -n "$SYS_IP" ] && [ "$DIRECT_IP" = "$SYS_IP" ]; then
    PROXY_STATUS="warn"
    PROXY_CODE="system_on_env_empty_tun_masked"
  else
    PROXY_STATUS="warn"
    PROXY_CODE="system_on_env_empty_unverified"
  fi
elif [ "$SYS_PROXY_ENABLED" -eq 1 ] && [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  if [ -n "$ENV_CC" ] && [ -n "$SYS_CC" ] && [ "$ENV_CC" != "$SYS_CC" ]; then
    PROXY_STATUS="warn"
    PROXY_CODE="system_env_region_mismatch"
  elif [ "$ENV_EVIDENCE" != "verified" ] || [ "$SYS_EVIDENCE" != "verified" ]; then
    PROXY_STATUS="info"
    PROXY_CODE="unverified"
  else
    PROXY_STATUS="pass"
    PROXY_CODE="aligned_both_enabled"
  fi
elif [ "$SYS_PROXY_ENABLED" -ne 1 ] && [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  if [ "$DIRECT_REGION_STATUS" = "unsupported" ]; then
    PROXY_STATUS="warn"
    PROXY_CODE="env_on_system_off_direct_unsupported"
  else
    PROXY_STATUS="pass"
    PROXY_CODE="env_only_clean"
  fi
fi

# --- 4. Direct IPv6 Leak Check ---

inspect_local_ipv6_flags() {
  local iface_out=""
  if [ "$PLATFORM" = "darwin" ] && command -v ifconfig >/dev/null 2>&1; then
    iface_out="$(ifconfig 2>/dev/null || true)"
  elif command -v ip >/dev/null 2>&1; then
    iface_out="$(ip -6 addr show scope global 2>/dev/null || true)"
  fi
  [ -z "$iface_out" ] && return 0

  # Boolean-only scan: never store or print local IPv6 addresses or MAC identifiers
  local v6_flags
  v6_flags="$(printf '%s\n' "$iface_out" | awk '
    BEGIN { g=0; cn=0 }
    /inet6 / {
      addr=$2
      sub(/%.*/, "", addr)
      sub(/\/.*/, "", addr)
      lc=tolower(addr)
      if (lc ~ /^[23][0-9a-f]{0,3}:/) {
        g=1
        if (lc ~ /^(240[89ace]:|2400:da00:|2001:da8:)/) cn=1
      }
    }
    END { printf "%d %d\n", g, cn }
  ')"
  HAS_LOCAL_GLOBAL_V6="${v6_flags%% *}"
  HAS_CN_GLOBAL_V6="${v6_flags##* }"
}

if [ "$FULL_MODE" -ne 1 ]; then
  [ "$OFFLINE_MODE" -eq 0 ] && IPV6_CODE=unverified
  inspect_local_ipv6_flags
  if [ "$HAS_LOCAL_GLOBAL_V6" -eq 1 ]; then
    IPV6_STATUS="warn"
    IPV6_CODE="ipv6_local_enabled"
  fi
else
  if [ "$IPV6_REACHABLE" -ne 1 ]; then
    inspect_local_ipv6_flags
    if [ "$HAS_LOCAL_GLOBAL_V6" -eq 1 ]; then
      IPV6_STATUS="warn"
      IPV6_CODE="ipv6_local_enabled"
    else
      # curl failures alone cannot distinguish a missing route from timeouts or TLS errors.
      IPV6_STATUS="info"
      IPV6_CODE="ipv6_unverified"
    fi
  else
    v6_reg="$(classify_region "$IPV6_CC")"
    if [ "$v6_reg" = "unsupported" ]; then
      IPV6_STATUS="fail"
      IPV6_CODE="ipv6_unsupported_leak"
    elif [ "$v6_reg" = "unknown" ]; then
      IPV6_STATUS="warn"
      IPV6_CODE="ipv6_unknown_region"
    elif [ -n "$ACTIVE_CC" ] && [ -n "$IPV6_CC" ] && [ "$ACTIVE_CC" != "$IPV6_CC" ]; then
      IPV6_STATUS="warn"
      IPV6_CODE="ipv6_region_split"
    else
      IPV6_STATUS="pass"
      IPV6_CODE="ipv6_aligned"
    fi
  fi
fi

# --- 5. DNS & Connectivity Check ---

classify_resolved_ip() {
  local ip="$1"
  case "$ip" in
    127.*|"::1") printf 'loopback' ;;
    0.0.0.0|"::") printf 'unspecified' ;;
    198.18.*|198.19.*) printf 'fake_ip' ;;
    10.*|192.168.*|169.254.*) printf 'private' ;;
    172.1[6-9].*|172.2[0-9].*|172.3[0-1].*) printf 'private' ;;
    fe80:*|fc*|fd*) printf 'private' ;;
    *) printf 'public' ;;
  esac
}

resolve_host_ips() {
  local host="$1"
  if command -v dscacheutil >/dev/null 2>&1; then
    dscacheutil -q host -a name "$host" 2>/dev/null | awk '/^(ip_address|ipv6_address):/ {print $2}'
  elif command -v getent >/dev/null 2>&1; then
    getent ahosts "$host" 2>/dev/null | awk '{print $1}' | sort -u
  elif command -v nslookup >/dev/null 2>&1; then
    nslookup "$host" 2>/dev/null | awk '/^Address: / && NR>2 {print $2}'
  fi
}

DNS_STATUS="info"
DNS_HAS_HIJACK=0
DNS_HAS_FAKE_IP=0
DNS_LOOKUPS=0
DNS_FAKE_ONLY_COUNT=0
WEB_FAKE=false; API_FAKE=false
DNS_HAS_TLS_ERR=0
DNS_UNREACHABLE_HOSTS=""
DNS_AUX_ISSUE_HOSTS=""
STRIPE_ROUTE_SPLIT=0
DNS_MAX_RTT=0
CLAUDE_AI_SUMMARY=""
API_ANTHROPIC_SUMMARY=""
OS_DNS_SERVERS=""
OS_DNS_HAS_DOMESTIC=0
DNS_RESOLVER_IP=""
DNS_RESOLVER_CC=""
DNS_LEAK_STATUS="unverified"
TUN_ACTIVE=0
MISSING_TUN_WARN=0

classify_dns_server() {
  case "$1" in
    114.114.114.114|114.114.115.115|223.5.5.5|223.6.6.6|119.29.29.29|119.28.28.28|182.254.116.116|180.76.76.76|1.2.4.8|210.2.4.8|101.226.4.6|218.30.118.6|123.125.81.6|140.207.198.6|180.184.1.1|180.184.2.2|117.50.10.10|117.50.20.20)
      printf 'domestic'
      ;;
    127.*|"::1"|10.*|192.168.*|169.254.*|172.1[6-9].*|172.2[0-9].*|172.3[0-1].*|198.18.*|198.19.*)
      printf 'local'
      ;;
    *)
      printf 'public'
      ;;
  esac
}

detect_system_dns() {
  local raw_ips=""
  if [ "$PLATFORM" = "darwin" ] && command -v scutil >/dev/null 2>&1; then
    raw_ips="$(scutil --dns 2>/dev/null | awk '
      /DNS configuration \(for scoped queries\)/ { scoped=1; next }
      /nameserver\[[0-9]+\][[:space:]]*:/ {
        if (!scoped) { if (!seen_u[$3]++) u[++nu]=$3 }
        else { if (!seen_s[$3]++) s[++ns]=$3 }
      }
      END {
        if (nu > 0) { for (i=1; i<=nu && i<=6; i++) print u[i] }
        else { for (i=1; i<=ns && i<=6; i++) print s[i] }
      }
    ')"
  elif [ -r /etc/resolv.conf ]; then
    raw_ips="$(awk '/^nameserver[[:space:]]+/ {print $2}' /etc/resolv.conf 2>/dev/null | awk '!seen[$0]++' | head -n 6)"
  fi
  local srv
  for srv in $raw_ips; do
    [ -z "$srv" ] && continue
    OS_DNS_SERVERS="${OS_DNS_SERVERS:+$OS_DNS_SERVERS, }${srv}"
    if [ "$(classify_dns_server "$srv")" = "domestic" ]; then
      OS_DNS_HAS_DOMESTIC=1
    fi
  done
}

probe_dns_egress_to_file() {
  local out_file="$1"
  local txt_out="" r_ip="" r_cc=""
  if command -v dig >/dev/null 2>&1; then
    txt_out="$(dig +short +time=2 +tries=1 TXT whoami.ds.akahelp.net 2>/dev/null || true)"
  elif command -v nslookup >/dev/null 2>&1; then
    txt_out="$(nslookup -timeout=2 -type=txt whoami.ds.akahelp.net 2>/dev/null || true)"
  fi
  if [ -n "$txt_out" ]; then
    r_ip="$(printf '%s\n' "$txt_out" | awk '
      /"ns"/ {
        for (i=1; i<=NF; i++) {
          gsub(/"/, "", $i)
          if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || $i ~ /:/) {
            if ($i != "ns") { print $i; exit }
          }
        }
      }
    ')"
    is_valid_ip "$r_ip" || r_ip=""
  fi

  if [ -n "$r_ip" ] && [ "$r_ip" = "$ACTIVE_IP" ] && [ -n "$ACTIVE_META_CC" ]; then
    r_cc="$ACTIVE_META_CC"
  elif [ -n "$r_ip" ] && [ "$(classify_resolved_ip "$r_ip")" = public ]; then
    local c_proxy=""
    [ -n "$ACTIVE_PROXY_URL" ] && c_proxy="$(curl_proxy_arg "$ACTIVE_PROXY_URL")"
    local e_body=""
    if [ -n "$c_proxy" ]; then
      e_body="$(probe_curl -fsS --max-time "$FAST_TIMEOUT_SEC" -x "$c_proxy" "https://ipwho.is/${r_ip}" 2>/dev/null || true)"
    else
      e_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$FAST_TIMEOUT_SEC" "https://ipwho.is/${r_ip}" 2>/dev/null || true)"
    fi
    if [ -n "$e_body" ] && [ "$(json_get_path "$e_body" "success")" != "false" ] && [ "$(json_get_path "$e_body" "ip")" = "$r_ip" ]; then
      r_cc="$(to_upper "$(json_get_path "$e_body" "country_code")")"
    else
      if [ -n "$c_proxy" ]; then
        e_body="$(probe_curl -fsS --max-time "$FAST_TIMEOUT_SEC" -x "$c_proxy" "https://ipinfo.io/${r_ip}/json" 2>/dev/null || true)"
      else
        e_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$FAST_TIMEOUT_SEC" "https://ipinfo.io/${r_ip}/json" 2>/dev/null || true)"
      fi
      if [ -n "$e_body" ] && [ "$(json_get_path "$e_body" "ip")" = "$r_ip" ]; then
        r_cc="$(to_upper "$(json_get_path "$e_body" "country")")"
      fi
    fi
  fi

  {
    printf '%s\n' "$(sanitize_field "$r_ip")"
    printf '%s\n' "$(sanitize_field "$r_cc")"
  } > "$out_file"
}

detect_system_dns

probe_endpoint_to_file() {
  local host="$1"
  local short_name="$2"
  local out_file="$3"
  local ips=""
  [ "$FULL_MODE" -eq 1 ] && ips="$(resolve_host_ips "$host" || true)"
  local local_poison=0
  local fake=0 fake_only=1
  for ip in $ips; do
    local cls
    cls="$(classify_resolved_ip "$ip")"
    [ "$cls" = fake_ip ] || fake_only=0
    if [ "$cls" = "loopback" ] || [ "$cls" = "unspecified" ] || [ "$cls" = "private" ]; then
      local_poison=1
    elif [ "$cls" = "fake_ip" ]; then
      fake=1
    fi
  done

  local c_proxy=""
  [ -n "$ACTIVE_PROXY_URL" ] && c_proxy="$(curl_proxy_arg "$ACTIVE_PROXY_URL")"
  local curl_out=""
  local curl_rc=0
  if [ "${ACTIVE_PROXY_DOWN:-0}" -eq 1 ]; then
    curl_rc=7
  elif [ -n "$c_proxy" ]; then
    curl_out="$(probe_curl -sS -I --max-time "$TIMEOUT_SEC" -x "$c_proxy" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
  else
    curl_out="$(probe_curl -4 -sS -I --noproxy '*' --max-time "$TIMEOUT_SEC" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
  fi

  local code="000"
  local rtt_ms="0"
  if [ "$curl_rc" -eq 0 ]; then
    code="$(printf '%s' "$curl_out" | awk '{print $1}')"
    rtt_ms="$(printf '%s' "$curl_out" | LC_ALL=C awk '{printf "%d", $2 * 1000}')"
    if [ "$code" = "405" ]; then
      if [ -n "$c_proxy" ]; then
        curl_out="$(probe_curl -sS --max-time "$TIMEOUT_SEC" -x "$c_proxy" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
      else
        curl_out="$(probe_curl -4 -sS --noproxy '*' --max-time "$TIMEOUT_SEC" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
      fi
      if [ "$curl_rc" -eq 0 ]; then
        code="$(printf '%s' "$curl_out" | awk '{print $1}')"
        rtt_ms="$(printf '%s' "$curl_out" | LC_ALL=C awk '{printf "%d", $2 * 1000}')"
      fi
    fi
  fi

  local tls_err=0 reachable=0
  if [ "$curl_rc" -eq 35 ] || [ "$curl_rc" -eq 51 ] || [ "$curl_rc" -eq 60 ] || [ "$curl_rc" -eq 77 ]; then
    tls_err=1
  elif [ "$curl_rc" -eq 0 ] && [ "$code" != "000" ] && [ "$code" != "451" ] && [ "$code" != "429" ] && [ "$code" -lt 500 ]; then
    reachable=1
  fi

  # Suppress local ISP DNS hijack false positive when an explicit proxy resolves DNS remotely and HTTPS succeeds
  local hijack=0
  if [ "$local_poison" -eq 1 ] && { [ -z "$ACTIVE_PROXY_URL" ] || [ "$reachable" -ne 1 ]; }; then
    hijack=1
  fi

  local ep_summary="" ep_unreach="" ep_rtt=0
  if [ "$hijack" -eq 1 ]; then
    ep_summary="${short_name}:hijack"
  elif [ "$tls_err" -eq 1 ]; then
    ep_summary="${short_name}:tls_err"
  elif [ "$reachable" -ne 1 ]; then
    ep_unreach="$host"
    ep_summary="${short_name}:err"
  else
    ep_summary="${short_name} ${rtt_ms}ms"
    ep_rtt="$rtt_ms"
  fi

  {
    printf '%s\n' "$(sanitize_field "$ep_summary")"
    printf '%s\n' "$hijack"
    printf '%s\n' "$fake"
    printf '%s\n' "$tls_err"
    printf '%s\n' "$(sanitize_field "$ep_unreach")"
    printf '%s\n' "$ep_rtt"
    [ -n "$ips" ] && printf '1\n' || printf '0\n'
    [ "$fake" -eq 1 ] && [ "$fake_only" -eq 1 ] && printf '1\n' || printf '0\n'
  } > "$out_file"
}

probe_api_trace_to_file() {
  local out_file="$1"
  local c_proxy=""
  [ -n "$ACTIVE_PROXY_URL" ] && c_proxy="$(curl_proxy_arg "$ACTIVE_PROXY_URL")"
  local api_body="" a_ip="" a_cc="" a_skew=""
  if [ -n "$c_proxy" ]; then
    api_body="$(probe_curl -fsS --max-time "$META_TIMEOUT" -x "$c_proxy" "https://api.anthropic.com/cdn-cgi/trace" 2>/dev/null || true)"
  else
    api_body="$(probe_curl -4 --noproxy '*' -fsS --max-time "$META_TIMEOUT" "https://api.anthropic.com/cdn-cgi/trace" 2>/dev/null || true)"
  fi
  if [ -n "$api_body" ]; then
    a_ip="$(printf '%s\n' "$api_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
    a_cc="$(to_upper "$(printf '%s\n' "$api_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
    local a_ts=""
    a_ts="$(printf '%s\n' "$api_body" | awk -F= '$1=="ts" {print $2; exit}' | tr -d '\r')"
    a_skew="$(compute_clock_skew "$a_ts")"
  fi
  {
    printf '%s\n' "$(sanitize_field "$a_ip")"
    printf '%s\n' "$(sanitize_field "$a_cc")"
    printf '%s\n' "$(sanitize_field "$a_skew")"
  } > "$out_file"
}

if [ "$PROBE_ENABLED" -eq 0 ]; then
  if [ "$OFFLINE_MODE" -eq 1 ] && [ "$OS_DNS_HAS_DOMESTIC" -eq 1 ]; then
    DNS_LEAK_STATUS="domestic_resolver"
    DNS_STATUS="warn"
  fi
else
  # Phase 2: run api.anthropic.com trace, primary + auxiliary Anthropic endpoint probes, and DNS egress check concurrently
  p2_pids=""
  if [ "${ACTIVE_PROXY_DOWN:-0}" -ne 1 ]; then
    ( probe_api_trace_to_file "${TMP_PROBE_DIR}/apitrace.out" ) &
    p2_pids="$p2_pids $!"
  fi
  ( probe_endpoint_to_file "claude.ai" "claude.ai" "${TMP_PROBE_DIR}/ep_web.out" ) &
  p2_pids="$p2_pids $!"
  ( probe_endpoint_to_file "api.anthropic.com" "api" "${TMP_PROBE_DIR}/ep_api.out" ) &
  p2_pids="$p2_pids $!"
  ( probe_endpoint_to_file "assets-proxy.anthropic.com" "assets" "${TMP_PROBE_DIR}/ep_aux_assets.out" ) &
  p2_pids="$p2_pids $!"
  ( probe_endpoint_to_file "console.anthropic.com" "console" "${TMP_PROBE_DIR}/ep_aux_console.out" ) &
  p2_pids="$p2_pids $!"
  ( probe_endpoint_to_file "claude.com" "claude.com" "${TMP_PROBE_DIR}/ep_aux_com.out" ) &
  p2_pids="$p2_pids $!"
  if [ "$FULL_MODE" -eq 1 ]; then
    ( probe_dns_egress_to_file "${TMP_PROBE_DIR}/dns_egress.out" ) &
    p2_pids="$p2_pids $!"
    ( resolve_host_ips "checkout.stripe.com" > "${TMP_PROBE_DIR}/stripe_dns.out" 2>/dev/null || true ) &
    p2_pids="$p2_pids $!"
  fi

  for pid in $p2_pids; do
    wait "$pid" 2>/dev/null || true
  done

  if [ -f "${TMP_PROBE_DIR}/apitrace.out" ]; then
    {
      IFS= read -r API_TRACE_IP || true
      IFS= read -r API_TRACE_CC || true
      IFS= read -r API_CLOCK_SKEW || true
    } < "${TMP_PROBE_DIR}/apitrace.out"
    if ! is_valid_ip "$API_TRACE_IP" || [ "$(classify_region "$API_TRACE_CC")" = unknown ]; then
      API_TRACE_IP=""; API_TRACE_CC=""; API_CLOCK_SKEW=""
    elif [ "$ACTIVE_EVIDENCE" != verified ]; then
      WEB_API_SPLIT_CODE=unavailable
    elif [ -n "$ACTIVE_CC" ] && [ -n "$API_TRACE_CC" ] && [ "$ACTIVE_CC" != "$API_TRACE_CC" ]; then
      WEB_API_SPLIT_STATUS="fail"
      WEB_API_SPLIT_CODE="region_split"
    elif [ -n "$ACTIVE_IP" ] && [ -n "$API_TRACE_IP" ] && [ "$ACTIVE_IP" != "$API_TRACE_IP" ]; then
      WEB_API_SPLIT_STATUS="warn"
      WEB_API_SPLIT_CODE="ip_split"
    else
      WEB_API_SPLIT_STATUS=pass; WEB_API_SPLIT_CODE=aligned
    fi
  fi

  CLOCK_SKEW_SEC="${ACTIVE_CLOCK_SKEW:-$API_CLOCK_SKEW}"
  if [ -n "$CLOCK_SKEW_SEC" ]; then
    skew_abs="${CLOCK_SKEW_SEC#-}"
    case "$skew_abs" in
      ''|*[!0-9]*) CLOCK_SKEW_SEC="" ;;
      *) [ "$skew_abs" -gt 120 ] && CLOCK_SKEW_WARN=1 ;;
    esac
  fi

  if [ "$ACTIVE_REGION_STATUS" = unsupported ] || [ "$ENV_REGION_STATUS" = unsupported ] || [ "$SYS_REGION_STATUS" = unsupported ] || [ "$(classify_region "$API_TRACE_CC")" = unsupported ] || [ "$WEB_API_SPLIT_STATUS" = fail ]; then
    EGRESS_STATUS="fail"
  elif [ "$ACTIVE_EVIDENCE" != verified ]; then
    EGRESS_STATUS="warn"
  elif [ "$ACTIVE_REGION_STATUS" = "unknown" ] || [ "$ACTIVE_ASN_TYPE" = "datacenter" ] || [ "$ACTIVE_ASN_TYPE" = "transit" ] || [ "$ACTIVE_ASN_TYPE" = "vpn" ] || [ "$WEB_API_SPLIT_STATUS" = "warn" ]; then
    EGRESS_STATUS="warn"
  elif [ "$ACTIVE_ASN_TYPE" = "unknown" ]; then
    EGRESS_STATUS="info"
  else
    EGRESS_STATUS="pass"
  fi

  for ep_file in "${TMP_PROBE_DIR}/ep_web.out" "${TMP_PROBE_DIR}/ep_api.out"; do
    [ -f "$ep_file" ] || continue
    ep_sum="" ep_h=0 ep_f=0 ep_t=0 ep_u="" ep_r=0 ep_lookup=0 ep_fake_only=0
    {
      IFS= read -r ep_sum || true
      IFS= read -r ep_h || ep_h=0
      IFS= read -r ep_f || ep_f=0
      IFS= read -r ep_t || ep_t=0
      IFS= read -r ep_u || true
      IFS= read -r ep_r || ep_r=0
      IFS= read -r ep_lookup || ep_lookup=0
      IFS= read -r ep_fake_only || ep_fake_only=0
    } < "$ep_file"
    [ "${ep_lookup:-0}" -eq 1 ] && DNS_LOOKUPS=$((DNS_LOOKUPS + 1))
    [ "$ep_fake_only" -eq 1 ] && DNS_FAKE_ONLY_COUNT=$((DNS_FAKE_ONLY_COUNT + 1))
    [ "${ep_h:-0}" -eq 1 ] && DNS_HAS_HIJACK=1
    [ "${ep_f:-0}" -eq 1 ] && DNS_HAS_FAKE_IP=1
    [ "${ep_t:-0}" -eq 1 ] && DNS_HAS_TLS_ERR=1
    [ -n "$ep_u" ] && DNS_UNREACHABLE_HOSTS="${DNS_UNREACHABLE_HOSTS:+$DNS_UNREACHABLE_HOSTS, }${ep_u}"
    [ "${ep_r:-0}" -gt "$DNS_MAX_RTT" ] && DNS_MAX_RTT="$ep_r"
    if [ "$ep_file" = "${TMP_PROBE_DIR}/ep_web.out" ]; then
      CLAUDE_AI_SUMMARY="$ep_sum"
      [ "$ep_f" -eq 1 ] && WEB_FAKE=true
    else
      API_ANTHROPIC_SUMMARY="$ep_sum"
      [ "$ep_f" -eq 1 ] && API_FAKE=true
    fi
  done

  # Auxiliary Anthropic domains: only warn when primary domains succeed (avoids double-penalty on total outage)
  DNS_AUX_PROBED_OK=0
  if [ "$DNS_HAS_HIJACK" -eq 0 ] && [ "$DNS_HAS_TLS_ERR" -eq 0 ] && [ -z "$DNS_UNREACHABLE_HOSTS" ]; then
    aux_checked_cnt=0
    for aux_spec in \
      "assets-proxy.anthropic.com|${TMP_PROBE_DIR}/ep_aux_assets.out" \
      "console.anthropic.com|${TMP_PROBE_DIR}/ep_aux_console.out" \
      "claude.com|${TMP_PROBE_DIR}/ep_aux_com.out"; do
      aux_host="${aux_spec%%|*}"
      aux_file="${aux_spec#*|}"
      [ -f "$aux_file" ] || continue
      aux_checked_cnt=$((aux_checked_cnt + 1))
      ax_sum="" ax_h=0 ax_f=0 ax_t=0 ax_u="" ax_r=0 ax_lookup=0 ax_fake_only=0
      {
        IFS= read -r ax_sum || true
        IFS= read -r ax_h || ax_h=0
        IFS= read -r ax_f || ax_f=0
        IFS= read -r ax_t || ax_t=0
        IFS= read -r ax_u || true
        IFS= read -r ax_r || ax_r=0
        IFS= read -r ax_lookup || ax_lookup=0
        IFS= read -r ax_fake_only || ax_fake_only=0
      } < "$aux_file"
      if [ "${ax_h:-0}" -eq 1 ] || [ "${ax_t:-0}" -eq 1 ] || [ -n "$ax_u" ] || { [ "$FULL_MODE" -eq 1 ] && [ "$DNS_FAKE_ONLY_COUNT" -eq 2 ] && [ "${ax_lookup:-0}" -eq 1 ] && [ "${ax_f:-0}" -eq 0 ]; }; then
        DNS_AUX_ISSUE_HOSTS="${DNS_AUX_ISSUE_HOSTS:+$DNS_AUX_ISSUE_HOSTS, }${aux_host}"
      fi
    done
    [ "$aux_checked_cnt" -gt 0 ] && [ -z "$DNS_AUX_ISSUE_HOSTS" ] && DNS_AUX_PROBED_OK=1
  fi

  # Stripe checkout Fake-IP route split check (--full + primary all Fake-IP only)
  if [ "$FULL_MODE" -eq 1 ] && [ "$DNS_FAKE_ONLY_COUNT" -eq 2 ] && [ -s "${TMP_PROBE_DIR}/stripe_dns.out" ]; then
    st_fake=0 st_pub=0
    while IFS= read -r st_ip; do
      [ -z "$st_ip" ] && continue
      st_cls="$(classify_resolved_ip "$st_ip")"
      [ "$st_cls" = "fake_ip" ] && st_fake=1
      [ "$st_cls" = "public" ] && st_pub=1
    done < "${TMP_PROBE_DIR}/stripe_dns.out"
    [ "$st_fake" -eq 0 ] && [ "$st_pub" -eq 1 ] && STRIPE_ROUTE_SPLIT=1
  fi

  if [ -f "${TMP_PROBE_DIR}/dns_egress.out" ]; then
    {
      IFS= read -r DNS_RESOLVER_IP || true
      IFS= read -r DNS_RESOLVER_CC || true
    } < "${TMP_PROBE_DIR}/dns_egress.out"
  fi

  dns_res_reg="$(classify_region "$DNS_RESOLVER_CC")"
  [ "$dns_res_reg" = unknown ] && DNS_RESOLVER_CC=""

  if [ "$dns_res_reg" = unsupported ]; then
    DNS_LEAK_STATUS=leak_unsupported
  elif [ -n "$DNS_RESOLVER_CC" ] && [ -n "$ACTIVE_CC" ] && [ "$DNS_RESOLVER_CC" != "$ACTIVE_CC" ] && [ "$OS_DNS_HAS_DOMESTIC" -eq 1 ]; then
    DNS_LEAK_STATUS=leak_mismatch
  elif [ "$DNS_FAKE_ONLY_COUNT" -eq 2 ] && [ "$OS_DNS_HAS_DOMESTIC" -eq 1 ] && [ -z "$DNS_RESOLVER_CC" ]; then
    DNS_LEAK_STATUS=fakeip_domestic_underlying
  elif [ "$FULL_MODE" -eq 1 ] && [ -z "$DNS_RESOLVER_CC" ] && [ "$OS_DNS_HAS_DOMESTIC" -eq 1 ]; then
    DNS_LEAK_STATUS=domestic_resolver
  elif [ -n "$DNS_RESOLVER_CC" ]; then
    DNS_LEAK_STATUS=clean
  fi

  if [ "$DNS_HAS_HIJACK" -eq 1 ] || [ "$DNS_HAS_TLS_ERR" -eq 1 ] || [ -n "$DNS_UNREACHABLE_HOSTS" ] || [ "$DNS_LEAK_STATUS" = "leak_unsupported" ]; then
    DNS_STATUS="fail"
  elif [ "$DNS_MAX_RTT" -gt 2000 ] || [ -n "$DNS_AUX_ISSUE_HOSTS" ] || [ "$DNS_LEAK_STATUS" = "domestic_resolver" ] || [ "$DNS_LEAK_STATUS" = "leak_mismatch" ]; then
    DNS_STATUS="warn"
  else
    DNS_STATUS="pass"
  fi
fi

if [ "$TUN_ROUTE_ACTIVE" -eq 1 ]; then
  TUN_ACTIVE=1
fi
if [ "$ACTIVE_SOURCE" = "direct" ] && [ "$TUN_ACTIVE" -eq 1 ]; then
  ACTIVE_SOURCE="tun_proxy"
fi
if { [ "$SYS_PROXY_ENABLED" -eq 1 ] || [ "$ENV_PROXY_ENABLED" -eq 1 ]; } && [ "$TUN_ACTIVE" -eq 0 ]; then
  MISSING_TUN_WARN=1
fi

# --- 6. Environment Consistency & Safe ~/.claude/settings.json Check ---

LOCAL_TZ=""
if [ -n "${TZ:-}" ]; then
  LOCAL_TZ="$TZ"
elif [ -L /etc/localtime ]; then
  LOCAL_TZ="$(readlink /etc/localtime 2>/dev/null | sed -E 's#^.*/zoneinfo/##' || true)"
elif command -v timedatectl >/dev/null 2>&1; then
  LOCAL_TZ="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
fi
[ -z "$LOCAL_TZ" ] && LOCAL_TZ="$(date +%Z 2>/dev/null || echo unknown)"

LOCAL_LOCALE="${LC_ALL:-${LANG:-en-US}}"
LOCAL_LOCALE="$(printf '%s' "$LOCAL_LOCALE" | sed -E 's/\..*$//; s/_/-/g')"
[ -z "$LOCAL_LOCALE" ] && LOCAL_LOCALE="unknown"

infer_country_from_tz() {
  case "$1" in
    Asia/Shanghai|Asia/Chongqing|Asia/Urumqi|CST) printf 'CN' ;;
    Asia/Hong_Kong|HKT) printf 'HK' ;;
    Asia/Macau) printf 'MO' ;;
    Asia/Tokyo|JST) printf 'JP' ;;
    Asia/Singapore) printf 'SG' ;;
    Asia/Seoul|KST) printf 'KR' ;;
    Asia/Taipei) printf 'TW' ;;
    Europe/London) printf 'GB' ;;
    Europe/Berlin) printf 'DE' ;;
    Europe/Paris) printf 'FR' ;;
    Europe/Amsterdam) printf 'NL' ;;
    Australia/Sydney|Australia/Melbourne) printf 'AU' ;;
    America/New_York|America/Chicago|America/Denver|America/Los_Angeles|America/Phoenix|America/Anchorage|America/Detroit|America/Indiana/Indianapolis|Pacific/Honolulu|EST|EDT|PST|PDT|CST6CDT) printf 'US' ;;
    America/Toronto|America/Vancouver) printf 'CA' ;;
    America/Sao_Paulo) printf 'BR' ;;
    America/Mexico_City) printf 'MX' ;;
    America/Buenos_Aires) printf 'AR' ;;
    America/Bogota) printf 'CO' ;;
    America/Lima) printf 'PE' ;;
    America/Santiago) printf 'CL' ;;
    *) printf '' ;;
  esac
}

TZ_COUNTRY="$(infer_country_from_tz "$LOCAL_TZ")"
TZ_MISMATCH=0
if [ -n "$TZ_COUNTRY" ] && [ -n "$ACTIVE_CC" ] && [ "$TZ_COUNTRY" != "$ACTIVE_CC" ]; then
  TZ_MISMATCH=1
fi

classify_base_url() {
  local u="$1"
  if [ -z "$u" ]; then
    printf ''
    return
  fi
  local host
  host="$(to_lower "${u#*://}")"
  case "$host" in \[*\]*) host="${host#\[}"; host="${host%%\]*}" ;; *) host="${host%%:*}" ;; esac
  case "$host" in
    api.anthropic.com) printf 'official' ;;
    127.0.0.1|localhost|::1|0.0.0.0) printf 'local_gateway' ;;
    *) printf 'remote_gateway' ;;
  esac
}

ENV_BASE_URL="$(redact_base_url "${ANTHROPIC_BASE_URL:-}")"
SETTINGS_BASE_URL=""
SETTINGS_PROXY=""
SETTINGS_PROXY_SOURCE=""
SETTINGS_NO_PROXY=""
SETTINGS_NO_PROXY_SOURCE=""
SETTINGS_PATH="${HOME}/.claude/settings.json"
SETTINGS_LOCAL_PATH="${HOME}/.claude/settings.local.json"
SETTINGS_LOCAL_FOUND=0
SETTINGS_PARSE_ERROR=0
BASE_URL_SOURCE=""
TLS_VERIF_DISABLED=0
HAS_API_KEY_SET=0
HAS_AUTH_TOKEN_SET=0
AUTH_ENV_CONFLICT=0
CLOUD_OVERRIDE_KEYS=""

[ "${NODE_TLS_REJECT_UNAUTHORIZED:-}" = "0" ] && TLS_VERIF_DISABLED=1
[ -n "${ANTHROPIC_API_KEY:-}" ] && HAS_API_KEY_SET=1
[ -n "${ANTHROPIC_AUTH_TOKEN:-}" ] && HAS_AUTH_TOKEN_SET=1

for ck in CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY; do
  cval="$(to_lower "$(trim_str "${!ck:-}")")"
  if [ -n "$cval" ] && [ "$cval" != "0" ] && [ "$cval" != "false" ]; then
    CLOUD_OVERRIDE_KEYS="${CLOUD_OVERRIDE_KEYS:+$CLOUD_OVERRIDE_KEYS, }${ck}"
  fi
done

json_has_nonempty_path() {
  local json_text="$1"
  local target_path="$2"
  json_get_path "$json_text" "$target_path" | grep -q '[^[:space:]]'
}

# Validate the full document before extracting fields. POSIX awk, no jq dependency.
valid_settings_json() {
  LC_ALL=C awk '
    function ws() { while (substr(doc,p,1) ~ /[[:space:]]/) p++ }
    function take(c) { ws(); if (substr(doc,p,1)!=c) return 0; p++; return 1 }
    function str(   c) {
      if (!take("\"")) return 0
      while (p<=length(doc)) {
        c=substr(doc,p++,1)
        if (c=="\"") return 1
        if (c ~ /[[:cntrl:]]/) return 0
        if (c=="\\") {
          c=substr(doc,p++,1)
          if (c=="u") {
            if (substr(doc,p,4) !~ /^[a-fA-F0-9][a-fA-F0-9][a-fA-F0-9][a-fA-F0-9]$/) return 0
            p+=4
          } else if (c !~ /^["\\\/bfnrt]$/) return 0
        }
      }
      return 0
    }
    function value(depth,   c,closeChar) {
      if (depth>100) return 0
      ws(); c=substr(doc,p,1)
      if (c=="\"") return str()
      if (c=="{" || c=="[") {
        closeChar=(c=="{" ? "}" : "]"); p++
        if (take(closeChar)) return 1
        do {
          if (c=="{" && (!str() || !take(":"))) return 0
          if (!value(depth+1)) return 0
        } while (take(","))
        return take(closeChar)
      }
      if (!match(substr(doc,p), /^(null|true|false|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][-+]?[0-9]+)?)/)) return 0
      p+=RLENGTH; return 1
    }
    { doc=doc $0 "\n" }
    END { p=1; if (!value(0)) exit 1; ws(); exit (p<=length(doc)) }
  '
}

read_safe_claude_settings() {
  local sfile="$1"
  local slabel="$2"
  [ -f "$sfile" ] || return 0
  local sraw=""
  sraw="$(cat "$sfile" 2>/dev/null || true)"
  if ! printf '%s' "$sraw" | valid_settings_json; then SETTINGS_PARSE_ERROR=1; return 0; fi

  # shellcheck disable=SC2088
  if [ "$slabel" = "~/.claude/settings.local.json" ] || [ "$slabel" = ".claude/settings.local.json" ]; then
    SETTINGS_LOCAL_FOUND=1
  fi

  local r_base r_proxy r_noproxy r_tls r_ck r_ck_lc
  r_base="$(json_get_path "$sraw" "env.ANTHROPIC_BASE_URL")"
  if [ -n "$r_base" ]; then
    SETTINGS_BASE_URL="$(redact_base_url "$r_base")"
    BASE_URL_SOURCE="$slabel"
  fi

  r_proxy="$(json_get_path "$sraw" "env.HTTPS_PROXY")"
  [ -z "$r_proxy" ] && r_proxy="$(json_get_path "$sraw" "env.https_proxy")"
  [ -z "$r_proxy" ] && r_proxy="$(json_get_path "$sraw" "env.ALL_PROXY")"
  [ -z "$r_proxy" ] && r_proxy="$(json_get_path "$sraw" "env.all_proxy")"
  [ -z "$r_proxy" ] && r_proxy="$(json_get_path "$sraw" "env.HTTP_PROXY")"
  [ -z "$r_proxy" ] && r_proxy="$(json_get_path "$sraw" "env.http_proxy")"
  if [ -n "$r_proxy" ]; then
    SETTINGS_PROXY="$(redact_proxy_url "$r_proxy")"
    SETTINGS_PROXY_SOURCE="$slabel"
  fi

  r_noproxy="$(json_get_path "$sraw" "env.NO_PROXY")"
  [ -z "$r_noproxy" ] && r_noproxy="$(json_get_path "$sraw" "env.no_proxy")"
  if [ -n "$r_noproxy" ]; then
    SETTINGS_NO_PROXY="$r_noproxy"
    SETTINGS_NO_PROXY_SOURCE="$slabel"
  fi

  r_tls="$(json_get_path "$sraw" "env.NODE_TLS_REJECT_UNAUTHORIZED")"
  case "$r_tls" in 0) TLS_VERIF_DISABLED=1 ;; ?*) TLS_VERIF_DISABLED=0 ;; esac

  # Keep only nonempty flags for authentication fields.
  if json_has_nonempty_path "$sraw" "env.ANTHROPIC_API_KEY"; then
    HAS_API_KEY_SET=1
  fi
  if json_has_nonempty_path "$sraw" "env.ANTHROPIC_AUTH_TOKEN"; then
    HAS_AUTH_TOKEN_SET=1
  fi

  for ck in CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY; do
    r_ck="$(json_get_path "$sraw" "env.${ck}")"
    r_ck_lc="$(to_lower "$(trim_str "$r_ck")")"
    if [ "$r_ck_lc" = false ] || [ "$r_ck_lc" = 0 ]; then
      CLOUD_OVERRIDE_KEYS="$(printf '%s' "$CLOUD_OVERRIDE_KEYS" | awk -v drop="$ck" -F', ' '{for(i=1;i<=NF;i++) if($i!=drop) {printf "%s%s", sep, $i; sep=", "}}')"
    elif [ -n "$r_ck_lc" ] && [ "$r_ck_lc" != "0" ] && [ "$r_ck_lc" != "false" ]; then
      case ", $CLOUD_OVERRIDE_KEYS, " in
        *", $ck, "*) ;;
        *) CLOUD_OVERRIDE_KEYS="${CLOUD_OVERRIDE_KEYS:+$CLOUD_OVERRIDE_KEYS, }${ck}" ;;
      esac
    fi
  done
}

# Allowlist-only read of non-secret network fields from user & project .claude/settings*.json
# shellcheck disable=SC2088
read_safe_claude_settings "$SETTINGS_PATH" "~/.claude/settings.json"
# shellcheck disable=SC2088
read_safe_claude_settings "$SETTINGS_LOCAL_PATH" "~/.claude/settings.local.json"
if [ -n "${PWD:-}" ] && [ "$PWD" != "$HOME" ]; then
  read_safe_claude_settings "${PWD}/.claude/settings.json" ".claude/settings.json"
  read_safe_claude_settings "${PWD}/.claude/settings.local.json" ".claude/settings.local.json"
fi

if [ "$HAS_API_KEY_SET" -eq 1 ] && [ "$HAS_AUTH_TOKEN_SET" -eq 1 ]; then
  AUTH_ENV_CONFLICT=1
fi

SETTINGS_NO_PROXY_BYPASS=0
if [ -n "$SETTINGS_NO_PROXY" ]; then
  saved_bypass="$NO_PROXY_BYPASSED"
  saved_matched="$NO_PROXY_MATCHED"
  check_no_proxy_risk "$SETTINGS_NO_PROXY"
  SETTINGS_NO_PROXY_BYPASS=$NO_PROXY_BYPASSED
  NO_PROXY_BYPASSED="$saved_bypass"
  NO_PROXY_MATCHED="$saved_matched"
fi

SETTINGS_PROXY_CONFLICT=0
if [ -n "$SETTINGS_PROXY" ] && [ -n "$ENV_PRIMARY_SAFE" ] && [ "$(normalize_proxy_hp "$SETTINGS_PROXY")" != "$(normalize_proxy_hp "$ENV_PRIMARY_SAFE")" ]; then
  SETTINGS_PROXY_CONFLICT=1
fi

probe_local_tcp_port() {
  local raw_url="$1"
  [ -z "$raw_url" ] && return 1
  local rest="${raw_url#*://}"
  local authority="${rest%%/*}"
  authority="${authority%%\?*}"
  authority="${authority##*@}"
  local host="" port=""
  case "$authority" in
    \[*\]*)
      host="${authority#\[}"
      host="${host%%\]*}"
      local after="${authority#*\]}"
      case "$after" in
        :*) port="${after#:}" ;;
      esac
      ;;
    *:*)
      host="${authority%%:*}"
      port="${authority##*:}"
      ;;
    *)
      host="$authority"
      ;;
  esac
  case "$host" in localhost|0.0.0.0) host=127.0.0.1 ;; 127.0.0.1|::1) ;; *) return 1 ;; esac
  if [ -z "$port" ]; then
    case "$raw_url" in
      https://*) port="443" ;;
      *) port="80" ;;
    esac
  fi
  case "$port" in
    ''|*[!0-9]*) return 1 ;;
  esac
  if command -v nc >/dev/null 2>&1; then
    if nc -z -G 1 -w 1 "$host" "$port" >/dev/null 2>&1; then
      return 0
    fi
    nc -z -w 1 "$host" "$port" >/dev/null 2>&1
    return $?
  fi
  ( exec 3<>"/dev/tcp/$host/$port" ) >/dev/null 2>&1 &
  local pid=$!
  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge 10 ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 1
    fi
    sleep 0.1 2>/dev/null || sleep 1
    waited=$((waited + 1))
  done
  wait "$pid" 2>/dev/null
}

ACTIVE_BASE_URL="${SETTINGS_BASE_URL:-$ENV_BASE_URL}"
if [ -z "$BASE_URL_SOURCE" ] && [ -n "$ENV_BASE_URL" ]; then
  BASE_URL_SOURCE="env"
fi
BASE_URL_KIND="$(classify_base_url "$ACTIVE_BASE_URL")"
LOCAL_GW_REACHABLE="null"
if [ "$OFFLINE_MODE" -ne 1 ] && [ "$BASE_URL_KIND" = "local_gateway" ]; then
  if probe_local_tcp_port "$ACTIVE_BASE_URL"; then
    LOCAL_GW_REACHABLE="true"
  else
    LOCAL_GW_REACHABLE="false"
  fi
fi

ENV_STATUS="pass"
if [ "$SETTINGS_NO_PROXY_BYPASS" -eq 1 ] || [ "$SETTINGS_PROXY_CONFLICT" -eq 1 ] || [ "$TLS_VERIF_DISABLED" -eq 1 ] || [ "$AUTH_ENV_CONFLICT" -eq 1 ] || [ "$LOCAL_GW_REACHABLE" = "false" ] || [ "$CLOCK_SKEW_WARN" -eq 1 ]; then
  ENV_STATUS="warn"
elif [ "$TZ_MISMATCH" -eq 1 ] || { [ -n "$BASE_URL_KIND" ] && [ "$BASE_URL_KIND" != "official" ]; } || [ -n "$CLOUD_OVERRIDE_KEYS" ]; then
  ENV_STATUS="info"
fi

# --- 6b. Fast Local Account & Device Fingerprint Residue Check (100% read-only) ---
run_residue_quick_check

# --- 7. Scoring & Findings Accumulation ---

SCORE=100
CAP_RELAY_VPS=60
CAP_VPN=60
CAP_UNVERIFIED=85
RESIDUE_HEAVY_HITS=5
RESIDUE_HEAVY_TAGS=3
CANDIDATE_CAP_VAL=101
CANDIDATE_CAP_REASON=""
apply_cap_candidate() {
  local val="$1" reason="$2"
  if [ "$val" -lt "$CANDIDATE_CAP_VAL" ]; then
    CANDIDATE_CAP_VAL="$val"
    CANDIDATE_CAP_REASON="$reason"
  fi
}
HAS_FAIL=0
HAS_WARN_OR_FAIL=0
FINDINGS_RAW=""

CRITICAL=0
DEDUCTED_COUNT=0
EGRESS_DEDUCTION=0
add_finding() {
  local id sev pts title detail fix
  id="$(sanitize_field "$1")"
  # BEGIN GENERATED findings
  case "$id" in
    egress_unsupported_region) sev=fail; pts=45; CRITICAL=1; [ "$LANG_MODE" = en ] && title='Egress country is unsupported by Anthropic' || title='出口地区不在 Anthropic 支持列表内' ;;
    proxy_system_unreachable) sev=fail; pts=15; [ "$LANG_MODE" = en ] && title='System proxy probe failed' || title='系统代理探测失败' ;;
    proxy_env_unreachable) sev=fail; pts=15; [ "$LANG_MODE" = en ] && title='Terminal proxy probe failed' || title='终端代理探测失败' ;;
    egress_probe_failed) sev=warn; pts=25; [ "$LANG_MODE" = en ] && title='Could not determine public egress IP' || title='无法探测当前出口 IP' ;;
    egress_unknown_region) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Egress country could not be verified' || title='出口地区未能明确识别' ;;
    egress_relay_vps_asn) sev=warn; pts=35; [ "$LANG_MODE" = en ] && title='Exit IP belongs to a high-risk Relay / Cloud VPS ASN' || title='当前出口为高危中转 / 共享机房 ASN' ;;
    egress_datacenter_asn) sev=warn; pts=25; [ "$LANG_MODE" = en ] && title='Exit IP belongs to a Datacenter / VPS ASN' || title='当前出口为常见机房 / VPS ASN' ;;
    egress_transit_asn) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Exit IP belongs to a Transit / Backbone ASN' || title='当前出口属于骨干/转接网络（疑似商业托管或伪家宽）' ;;
    egress_vpn_asn) sev=warn; pts=35; [ "$LANG_MODE" = en ] && title='Exit IP belongs to a commercial VPN ASN' || title='当前出口为商业 VPN 公共出口' ;;
    egress_unknown_asn) sev=info; pts=5; [ "$LANG_MODE" = en ] && title='Egress ASN not yet verified as residential' || title='出口 ASN 暂未收录于内置规则库' ;;
    anthropic_web_api_region_split) sev=fail; pts=25; [ "$LANG_MODE" = en ] && title='claude.ai and api.anthropic.com exit in different countries' || title='claude.ai 与 api.anthropic.com 出口地区分裂' ;;
    anthropic_web_api_ip_split) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='claude.ai and api.anthropic.com use different exit IPs' || title='claude.ai 与 api.anthropic.com 出口 IP 不一致' ;;
    ipv6_unsupported_leak) sev=fail; pts=30; CRITICAL=1; [ "$LANG_MODE" = en ] && title='Direct IPv6 leak into unsupported region' || title='检测到 IPv6 裸连泄露（高危）' ;;
    ipv6_region_split) sev=warn; pts=15; [ "$LANG_MODE" = en ] && title='IPv4 and IPv6 egress countries differ' || title='IPv4 与 IPv6 出口地区不一致' ;;
    ipv6_unknown_region) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Direct IPv6 reachable with unverified region' || title='检测到直连 IPv6 可达但归属地区未知' ;;
    ipv6_local_enabled) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Global IPv6 address still assigned on local NIC' || title='本机网卡仍存在公网 IPv6 地址（休眠/重连隐患）' ;;
    no_proxy_bypass) sev=fail; pts=25; [ "$LANG_MODE" = en ] && title='NO_PROXY bypasses Anthropic domains' || title='NO_PROXY 规则绕过了 Anthropic 域名' ;;
    proxy_split_system_vs_terminal) sev=fail; pts=25; [ "$LANG_MODE" = en ] && title='Proxy split: Browser proxied, terminal direct' || title='浏览器走了代理，但终端直连（分流分裂）' ;;
    proxy_env_missing_tun_masked) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='System proxy ON, terminal env vars unset' || title='系统代理已开但终端环境变量为空' ;;
    proxy_system_env_mismatch) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='System proxy and terminal proxy exit in different countries' || title='系统代理与终端代理出口地区不一致' ;;
    proxy_env_only_browser_risk) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Terminal proxy ON, OS system proxy OFF' || title='仅终端设置了代理，系统代理未开启' ;;
    tun_not_active) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='No active TUN virtual interface detected' || title='未检测到系统级 TUN 虚拟网卡接管' ;;
    proxy_missing_localhost_bypass) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Proxy bypass list omits localhost / 127.0.0.1' || title='代理直连白名单缺少 localhost / 127.0.0.1' ;;
    proxy_env_var_conflict) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Conflicting proxy environment variables' || title='终端代理环境变量存在多值或大小写冲突' ;;
    proxy_pac_ignored_by_cli) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='OS PAC proxy (ignored by CLI)' || title='系统为 PAC 代理（终端 CLI 忽略）' ;;
    dns_hijack) sev=fail; pts=25; [ "$LANG_MODE" = en ] && title='Anthropic DNS resolves to loopback or private IP' || title='Claude 域名解析异常（疑似 DNS 污染或 hosts 劫持）' ;;
    tls_verification_failed) sev=fail; pts=25; [ "$LANG_MODE" = en ] && title='TLS certificate verification failed' || title='HTTPS 证书校验失败' ;;
    endpoint_unreachable) sev=fail; pts=20; [ "$LANG_MODE" = en ] && title='Anthropic endpoint unreachable' || title='Anthropic 核心域名不可达' ;;
    endpoint_high_latency) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='High round-trip latency to Anthropic' || title='Anthropic 接口往返延迟偏高' ;;
    anthropic_aux_domain_issue) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Anthropic auxiliary domains split or unreachable' || title='Anthropic 辅助域名分流异常或不可达' ;;
    stripe_checkout_route_split) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='checkout.stripe.com bypassed Fake-IP proxy' || title='支付域名 checkout.stripe.com 未命中 Fake-IP' ;;
    dns_leak_unsupported) sev=fail; pts=20; CRITICAL=1; [ "$LANG_MODE" = en ] && title='DNS resolver egress leaks into unsupported region' || title='检测到 DNS 解析出口泄露至非支持地区' ;;
    dns_domestic_resolver) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='System uses domestic DNS without Fake-IP takeover' || title='系统仍在使用国内 DNS 且未检测到 Fake-IP 接管' ;;
    dns_leak_under_fakeip) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='Fake-IP and domestic system DNS detected' || title='检测到Fake-IP和国内系统DNS' ;;
    tls_reject_unauthorized_disabled) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='NODE_TLS_REJECT_UNAUTHORIZED=0 disables TLS checks' || title='检测到 NODE_TLS_REJECT_UNAUTHORIZED=0（证书校验被关闭）' ;;
    system_clock_skew) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='System UTC clock skew exceeds 2 minutes' || title='系统 UTC 时钟与服务端偏差过大' ;;
    claude_auth_env_conflict) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Both ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are set' || title='同时配置了 ANTHROPIC_API_KEY 与 ANTHROPIC_AUTH_TOKEN' ;;
    claude_settings_parse_error) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Invalid JSON syntax in Claude Code settings' || title='Claude Code 配置文件存在 JSON 语法错误' ;;
    claude_settings_no_proxy_bypass) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='NO_PROXY in Claude Code settings bypasses Anthropic' || title='Claude Code 配置中的 NO_PROXY 绕过了 Anthropic' ;;
    claude_settings_proxy_conflict) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Claude Code settings proxy differs from shell proxy' || title='Claude Code 代理配置与终端不一致' ;;
    claude_local_gateway_unreachable) sev=warn; pts=5; [ "$LANG_MODE" = en ] && title='Local gateway port is not listening (ANTHROPIC_BASE_URL)' || title='本地网关端口未监听 (ANTHROPIC_BASE_URL)' ;;
    claude_local_gateway) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='Local loopback gateway configured (ANTHROPIC_BASE_URL)' || title='检测到本地代理/切换网关 (ANTHROPIC_BASE_URL)' ;;
    claude_custom_base_url) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='Remote custom gateway configured (ANTHROPIC_BASE_URL)' || title='检测到远程自定义 API 网关 (ANTHROPIC_BASE_URL)' ;;
    claude_cloud_provider_override) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='Cloud provider routing override active' || title='检测到第三方云托管模式变量' ;;
    timezone_mismatch_harmless) sev=info; pts=0; [ "$LANG_MODE" = en ] && title='Local timezone differs from egress region (Harmless)' || title='本地时区与出口地区不同（无需处理）' ;;
    local_account_residue_heavy) sev=warn; pts=10; [ "$LANG_MODE" = en ] && title='Unisolated host has multi-surface account & device traces' || title='未隔离宿主机存在多维账号与设备残留' ;;
    local_account_residue) sev=warn; pts=0; [ "$LANG_MODE" = en ] && title='Legacy Claude account & device fingerprint traces found' || title='检测到本机历史账号与设备指纹痕迹' ;;
  esac
  # END GENERATED findings
  detail="$(sanitize_field "$2")"
  fix="$(sanitize_field "$3")"
  if [ "$pts" -gt 0 ]; then
    SCORE=$((SCORE - pts))
    DEDUCTED_COUNT=$((DEDUCTED_COUNT + 1))
    case "$id" in
      egress_*) EGRESS_DEDUCTION=$((EGRESS_DEDUCTION + pts)) ;;
    esac
  fi
  [ "$sev" = "fail" ] && HAS_FAIL=1
  if [ "$sev" = "warn" ] || [ "$sev" = "fail" ]; then
    HAS_WARN_OR_FAIL=1
  fi
  FINDINGS_RAW="${FINDINGS_RAW}${id}${US_SEP}${sev}${US_SEP}${pts}${US_SEP}${title}${US_SEP}${detail}${US_SEP}${fix}
"
}

if [ "$PROBE_ENABLED" -eq 1 ]; then
  if [ "$ACTIVE_OK" -ne 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "egress_probe_failed" \
        "All public IP lookup providers failed or timed out. Verify proxy reachability or raise --timeout." \
        "--timeout 8000"
    else
      add_finding "egress_probe_failed" \
        "所有公网 IP 查询源均超时或失败，请检查代理端口是否存活或放宽 --timeout。" \
        "--timeout 8000"
    fi
  else
    if [ "$ACTIVE_REGION_STATUS" = "unsupported" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_unsupported_region" \
          "Active egress is in ${ACTIVE_CC:-unknown}, which triggers region blocks or account bans." \
          "Switch your proxy node to a supported country (e.g., US, JP, SG, GB)."
      else
        add_finding "egress_unsupported_region" \
          "检测到出口地区为 ${ACTIVE_CC:-未知}，该地区可能受到访问限制。" \
          "请将代理切换至 US / JP / SG / GB 等受支持地区节点。"
      fi
    elif [ "$ACTIVE_REGION_STATUS" = "unknown" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_unknown_region" \
          "Reported country code \"${ACTIVE_CC:-unknown}\". Confirm node exit location manually." ""
      else
        add_finding "egress_unknown_region" \
          "探测到的地区代码为 ${ACTIVE_CC:-未知}，请核实节点实际落地位置。" ""
      fi
    fi

    if [ "$ACTIVE_ASN_TYPE" = "datacenter" ]; then
      if [ "$ACTIVE_IS_RELAY_VPS" -eq 1 ]; then
        if [ "$LANG_MODE" = "en" ]; then
          add_finding "egress_relay_vps_asn" \
            "${ACTIVE_ASN} ${ACTIVE_ORG} (common relay/shared VPS, capped at ${CAP_RELAY_VPS}). Use as an upstream hop rather than your direct Claude exit." ""
        else
          add_finding "egress_relay_vps_asn" \
            "${ACTIVE_ASN} ${ACTIVE_ORG}（常见中转/共享机房，封顶 ${CAP_RELAY_VPS}）。建议仅作前置中转，切勿直出登录或注册 Claude。" ""
        fi
        apply_cap_candidate "$CAP_RELAY_VPS" "relay_vps"
      else
        if [ "$LANG_MODE" = "en" ]; then
          add_finding "egress_datacenter_asn" \
            "${ACTIVE_ASN} ${ACTIVE_ORG}. Shared cloud/VPS IPs trigger extra verification more often than residential ISPs." ""
        else
          add_finding "egress_datacenter_asn" \
            "${ACTIVE_ASN} ${ACTIVE_ORG}。共享机房 IP 易触发频繁验证，建议优先切换住宅宽带或独享线路。" ""
        fi
      fi
    elif [ "$ACTIVE_ASN_TYPE" = "transit" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_transit_asn" \
          "Owner: ${ACTIVE_ASN} ${ACTIVE_ORG}. Not a consumer residential ISP (often shared datacenter or multi-tenant relay); confirm IP cleanliness." ""
      else
        add_finding "egress_transit_asn" \
          "归属 ${ACTIVE_ASN} ${ACTIVE_ORG}。不属于终端家庭宽带（多见于机房上游或多人共用线路），建议确认出口纯净度。" ""
      fi
    elif [ "$ACTIVE_ASN_TYPE" = "vpn" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_vpn_asn" \
          "Owner: ${ACTIVE_ASN} ${ACTIVE_ORG} (commercial VPN exit, capped at ${CAP_VPN}). High multi-tenant abuse scoring; avoid for main accounts." ""
      else
        add_finding "egress_vpn_asn" \
          "归属 ${ACTIVE_ASN} ${ACTIVE_ORG}（商业 VPN 公共出口，封顶 ${CAP_VPN}）。并发混杂度高，切勿直出登录主力或新账号。" ""
      fi
      apply_cap_candidate "$CAP_VPN" "vpn"
    elif [ "$ACTIVE_ASN_TYPE" = "unknown" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        if [ -n "$ACTIVE_ASN" ] || [ -n "$ACTIVE_ORG" ]; then
          add_finding "egress_unknown_asn" \
            "Reported owner: ${ACTIVE_ASN:+${ACTIVE_ASN} }${ACTIVE_ORG}. Unverified ASN ownership (conservative -5); verify whether this is a residential ISP or VPS." ""
        else
          add_finding "egress_unknown_asn" \
            "IP provider did not return ASN or org metadata (conservative -5); verify your line type manually." ""
        fi
      else
        if [ -n "$ACTIVE_ASN" ] || [ -n "$ACTIVE_ORG" ]; then
          add_finding "egress_unknown_asn" \
            "探测归属为 ${ACTIVE_ASN:+${ACTIVE_ASN} }${ACTIVE_ORG}，暂无法自动确认是否属于住宅宽带，保守扣 5 分，请结合线路来源自查。" ""
        else
          add_finding "egress_unknown_asn" \
            "当前查询源未返回 ASN 与组织信息，无法确认是否属于住宅宽带（保守扣 5 分），请结合实际线路自查。" ""
        fi
      fi
    fi
  fi

  if [ "$WEB_API_SPLIT_CODE" = "region_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "anthropic_web_api_region_split" \
        "claude.ai exits in ${ACTIVE_CC:-?} while api.anthropic.com exits in ${API_TRACE_CC:-?}. Often caused by rules matching claude.ai but missing anthropic.com." \
        "Route both claude.ai and anthropic.com to the same proxy group/region."
    else
      add_finding "anthropic_web_api_region_split" \
        "网页端出口在 ${ACTIVE_CC:-?}，但 API 接口出口在 ${API_TRACE_CC:-?}；常见于分流规则只配了 claude.ai 而漏了 api.anthropic.com。" \
        "请将 DOMAIN-SUFFIX,anthropic.com 与 DOMAIN-SUFFIX,claude.ai 统一指向同一地区策略组。"
    fi
  elif [ "$WEB_API_SPLIT_CODE" = "ip_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "anthropic_web_api_ip_split" \
        "Both resolve to the same country but hit different exit IPs; verify both domains share one proxy node." ""
    else
      add_finding "anthropic_web_api_ip_split" \
        "网页端与 API 接口虽然同国但落在了不同出口 IP，建议检查分流策略是否指向同一节点。" ""
    fi
  fi

  if [ "$IPV6_CODE" = "ipv6_unsupported_leak" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "ipv6_unsupported_leak" \
        "Direct IPv6 resolves from ${IPV6_CC:-unsupported region} while your proxy only covers IPv4." \
        "Disable IPv6 on the active interface or route IPv6 through your proxy/TUN."
    else
      add_finding "ipv6_unsupported_leak" \
        "直连 IPv6 出口落在 ${IPV6_CC:-不受支持地区}，而代理仅接管了 IPv4；双栈请求可能直接暴露真实地区。" \
        "macOS 排查命令: networksetup -setv6off \"Wi-Fi\"  (或在代理中开启 IPv6 接管)"
    fi
  elif [ "$IPV6_CODE" = "ipv6_unknown_region" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "ipv6_unknown_region" \
        "Direct IPv6 bypasses your proxy, but the lookup provider could not verify its country code." \
        "Disable interface IPv6 or ensure your proxy/TUN handles IPv6 traffic."
    else
      add_finding "ipv6_unknown_region" \
        "直连 IPv6 未被代理阻断，但查询源未能确认其所属国家/地区，存在绕过代理泄露风险。" \
        "建议关闭系统 IPv6 或确认代理客户端已接管 IPv6 流量。"
    fi
  elif [ "$IPV6_CODE" = "ipv6_region_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "ipv6_region_split" \
        "IPv4 exits in ${ACTIVE_CC:-?} while direct IPv6 exits in ${IPV6_CC:-?}." \
        "Disable local IPv6 or ensure IPv6 uses the same exit region as IPv4."
    else
      add_finding "ipv6_region_split" \
        "IPv4 出口在 ${ACTIVE_CC:-?}，但直连 IPv6 出口在 ${IPV6_CC:-?}，双栈切换易触发会话异常。" \
        "建议关闭系统 IPv6 或确保代理同时接管 IPv6 流量。"
    fi
  fi
fi

if [ "$IPV6_CODE" = "ipv6_local_enabled" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    if [ "$HAS_CN_GLOBAL_V6" -eq 1 ]; then
      add_finding "ipv6_local_enabled" \
        "Direct IPv6 probe is not active, but a global IPv6 address (domestic ISP prefix) is bound locally. Switching networks or dropping TUN could leak IPv6." \
        "Disable IPv6 on Wi-Fi/Ethernet or enable IPv6 handling in your proxy."
    else
      add_finding "ipv6_local_enabled" \
        "Direct IPv6 probe is not active, but a global IPv6 address is bound locally. Switching networks or dropping TUN could leak IPv6." \
        "Disable IPv6 on Wi-Fi/Ethernet or enable IPv6 handling in your proxy."
    fi
  else
    if [ "$HAS_CN_GLOBAL_V6" -eq 1 ]; then
      add_finding "ipv6_local_enabled" \
        "本机网卡仍绑定全局 IPv6 地址（含国内运营商前缀）。若网络切换或短暂断开 TUN，请求可能从本地 IPv6 裸连。" \
        "macOS 可用: networksetup -setv6off \"Wi-Fi\"（或确认代理已接管 IPv6）。"
    else
      add_finding "ipv6_local_enabled" \
        "本机网卡仍绑定全局 IPv6 地址。若网络切换或短暂断开 TUN，请求可能从本地 IPv6 裸连。" \
        "macOS 可用: networksetup -setv6off \"Wi-Fi\"（或确认代理已接管 IPv6）。"
    fi
  fi
fi

if [ "$ENV_PROXY_FAILED" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "proxy_env_unreachable" "Check your terminal proxy address and reachability." ""
  else
    add_finding "proxy_env_unreachable" "请检查终端代理地址和连接状态。" ""
  fi
fi
if [ "$SYS_PROXY_FAILED" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "proxy_system_unreachable" "Check your system proxy address and reachability." ""
  else
    add_finding "proxy_system_unreachable" "请检查系统代理地址和连接状态。" ""
  fi
fi
if [ "$ACTIVE_REGION_STATUS" != unsupported ] && { [ "$SYS_REGION_STATUS" = unsupported ] || [ "$ENV_REGION_STATUS" = unsupported ] || [ "$(classify_region "$API_TRACE_CC")" = unsupported ]; }; then
  sec_cc=""
  sec_src=""
  if [ "$(classify_region "$API_TRACE_CC")" = unsupported ]; then
    sec_cc="$API_TRACE_CC"
    [ "$LANG_MODE" = "en" ] && sec_src="api.anthropic.com" || sec_src="API 接口 (api.anthropic.com)"
  elif [ "$SYS_REGION_STATUS" = unsupported ]; then
    sec_cc="$SYS_CC"
    [ "$LANG_MODE" = "en" ] && sec_src="System proxy" || sec_src="系统代理"
  else
    sec_cc="$ENV_CC"
    [ "$LANG_MODE" = "en" ] && sec_src="Terminal proxy" || sec_src="终端代理"
  fi
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "egress_unsupported_region" \
      "${sec_src} exits in ${sec_cc:-unknown}, which triggers region blocks or account bans." \
      "Switch your proxy node to a supported country (e.g., US, JP, SG, GB)."
  else
    add_finding "egress_unsupported_region" \
      "检测到${sec_src}出口地区为 ${sec_cc:-未知}，该地区可能受到访问限制。" \
      "请将代理切换至 US / JP / SG / GB 等受支持地区节点。"
  fi
fi
case "$PROXY_CODE" in
  no_proxy_bypass)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "no_proxy_bypass" \
        "Matched pattern(s): ${NO_PROXY_MATCHED}. Terminal tools will bypass your proxy." \
        "Remove * and anthropic.com / claude.ai from NO_PROXY."
    else
      add_finding "no_proxy_bypass" \
        "命中规则: ${NO_PROXY_MATCHED}。这会导致 Claude Code 终端无视代理直接裸连。" \
        "请从 NO_PROXY 中移除 * 或 anthropic.com / claude.ai。"
    fi
    ;;
  system_on_env_empty_split)
    if [ "$LANG_MODE" = "en" ]; then
      fix_proxy_url="${SYS_URL_SAFE:-http://127.0.0.1:<PORT>}"
      add_finding "proxy_split_system_vs_terminal" \
        "System proxy is ON (${SYS_CC:-?}) while terminal proxy env is empty (direct ${DIRECT_CC:-?}). Claude Web works, but Claude Code leaks direct." \
        "export HTTPS_PROXY=${fix_proxy_url} HTTP_PROXY=${fix_proxy_url}"
    else
      fix_proxy_url="${SYS_URL_SAFE:-http://127.0.0.1:<端口>}"
      add_finding "proxy_split_system_vs_terminal" \
        "系统代理已开启（出口 ${SYS_CC:-?}），但终端未设置 HTTP(S)_PROXY（直连出口 ${DIRECT_CC:-?}）。Claude 网页版正常，终端连接存在直连风险。" \
        "export HTTPS_PROXY=${fix_proxy_url} HTTP_PROXY=${fix_proxy_url}"
    fi
    ;;
  system_on_env_empty_tun_masked|system_on_env_empty_unverified)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_env_missing_tun_masked" \
        "Direct IP matches system proxy (likely masked by TUN mode) or unverified offline. Disabling TUN would expose Claude Code." \
        "Also export HTTPS_PROXY / ALL_PROXY in your shell profile as a safeguard."
    else
      add_finding "proxy_env_missing_tun_masked" \
        "当前直连与系统代理同出口（可能开启了 TUN 模式）或离线未联网核对。若关闭 TUN，Claude Code 将直接裸连。" \
        "建议同时在 ~/.zshrc 配置 HTTPS_PROXY / ALL_PROXY，或确保 TUN 始终开启。"
    fi
    ;;
  system_env_region_mismatch)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_system_env_mismatch" \
        "System proxy exits in ${SYS_CC:-?}, terminal env exits in ${ENV_CC:-?}." \
        "Point both OS system proxy and terminal env vars to the same local proxy port."
    else
      add_finding "proxy_system_env_mismatch" \
        "系统代理出口为 ${SYS_CC:-?}，终端环境变量出口为 ${ENV_CC:-?}，网页与 Claude Code 同号双地登录易触发风控。" \
        "请统一浏览器系统代理与终端环境变量指向同一本地代理端口。"
    fi
    ;;
  env_on_system_off_direct_unsupported)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_env_only_browser_risk" \
        "Direct IPv4 is in ${DIRECT_CC:-?} (unsupported). Claude Web/Desktop may leak unless TUN or browser extension is active." \
        "Enable OS system proxy or TUN mode before opening Claude Web or Desktop."
    else
      add_finding "proxy_env_only_browser_risk" \
        "裸连出口为 ${DIRECT_CC:-?}（非支持区）。若未开启 TUN 或浏览器插件代理，网页端与桌面端会裸连。" \
        "使用网页端或桌面端前，请确认系统代理或 TUN 模式已开启。"
    fi
    ;;
  pac_ignored_by_cli)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_pac_ignored_by_cli" \
        "OS Proxy Auto-Config (PAC) applies to browsers only; without HTTPS_PROXY or TUN, Node.js and Claude Code bypass PAC and connect directly." \
        "Enable TUN mode in your proxy client, or export HTTPS_PROXY=http://127.0.0.1:<PORT> in your shell."
    else
      add_finding "proxy_pac_ignored_by_cli" \
        "系统开启了 PAC 自动代理，但终端未设 HTTPS_PROXY 且未启用 TUN。PAC 仅对浏览器生效，Node.js 与 Claude Code 会直接忽略 PAC 导致裸连。" \
        "请开启代理客户端 TUN（增强模式），或在终端显式 export HTTPS_PROXY=http://127.0.0.1:<端口>。"
    fi
    ;;
esac

if [ "$MISSING_TUN_WARN" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "tun_not_active" \
      "No TUN route was detected. Electron desktop apps, WebRTC, or Go/Node child tools may ignore OS proxy." \
      "Enable TUN (enhanced) mode in Clash / Mihomo / Surge."
  else
    add_finding "tun_not_active" \
      "当前未检测到TUN路由。Electron 桌面端、浏览器 WebRTC 或部分子进程可能绕过系统代理。" \
      "建议开启 Clash / Mihomo / Surge 的 TUN 模式（增强模式）。"
  fi
fi

if [ "$LOOPBACK_MISSING" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "proxy_missing_localhost_bypass" \
      "Source (${LOOPBACK_SOURCES}) is missing ${LOOPBACK_MISSING_ITEMS}. Claude Code OAuth login (localhost callback) or cc-switch may route through the proxy and fail." \
      "Add localhost,127.0.0.1,::1 to system proxy bypass / NO_PROXY."
  else
    add_finding "proxy_missing_localhost_bypass" \
      "当前配置 (${LOOPBACK_SOURCES}) 缺少 ${LOOPBACK_MISSING_ITEMS}，可能导致 Claude Code OAuth 回调或 cc-switch 本地网关被错误走代理而失败。" \
      "请将 localhost,127.0.0.1,::1 加入系统忽略列表与 NO_PROXY。"
  fi
fi

if [ -n "$ENV_CONFLICTS" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "proxy_env_var_conflict" \
      "Conflicting pairs: ${ENV_CONFLICTS}. Different runtimes read uppercase vs lowercase or ALL_PROXY vs HTTPS_PROXY." \
      "Align HTTP_PROXY / HTTPS_PROXY / ALL_PROXY and their lowercase variants to the same proxy port."
  else
    add_finding "proxy_env_var_conflict" \
      "检测到冲突组合: ${ENV_CONFLICTS}。不同 CLI/SDK 优先读取不同变量，易导致部分请求走错端口或失败。" \
      "建议统一 HTTP_PROXY / HTTPS_PROXY / ALL_PROXY 及其小写变量为同一本地代理。"
  fi
fi

if [ "$OFFLINE_MODE" -ne 1 ]; then
  if [ "$DNS_HAS_HIJACK" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "dns_hijack" \
        "claude.ai or api.anthropic.com resolved to a local/private address (possible hosts override or DNS hijack)." \
        "grep -E \"claude|anthropic\" /etc/hosts"
    else
      add_finding "dns_hijack" \
        "claude.ai 或 api.anthropic.com 被解析到了本地回环/私网地址，请检查本机 hosts 或 DNS 设置。" \
        "检查命令: grep -E \"claude|anthropic\" /etc/hosts"
    fi
  elif [ "$DNS_HAS_TLS_ERR" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "tls_verification_failed" \
        "TLS validation failed when connecting to Anthropic endpoints (possible MITM or broken proxy CA)." ""
    else
      add_finding "tls_verification_failed" \
        "连接 Anthropic 时 TLS 证书不可信，可能存在中间人拦截、代理证书问题或链路劫持。" ""
    fi
  elif [ -n "$DNS_UNREACHABLE_HOSTS" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "endpoint_unreachable" \
        "Failed to reach: ${DNS_UNREACHABLE_HOSTS} (timeout, reset, or HTTP 451)." \
        "Verify your active proxy node can reach https://claude.ai and https://api.anthropic.com."
    else
      add_finding "endpoint_unreachable" \
        "无法建立安全连接: ${DNS_UNREACHABLE_HOSTS}（可能超时、被重置或返回 451）。" \
        "请确认当前代理节点可正常访问 https://claude.ai 与 https://api.anthropic.com。"
    fi
  elif [ "$DNS_MAX_RTT" -gt 2000 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "endpoint_high_latency" \
        "Peak RTT was ${DNS_MAX_RTT} ms, which may slow down streaming responses." ""
    else
      add_finding "endpoint_high_latency" \
        "探测最高往返耗时 ${DNS_MAX_RTT} ms，日常对话或 Claude Code 流式输出可能卡顿。" ""
    fi
  fi

  if [ -n "$DNS_AUX_ISSUE_HOSTS" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "anthropic_aux_domain_issue" \
        "Primary endpoints work, but auxiliary host(s) failed or bypassed Fake-IP: ${DNS_AUX_ISSUE_HOSTS}. Assets, Console, or direct leaks may occur." \
        "Ensure proxy rules cover all suffixes: claude.ai, claude.com, anthropic.com, claudeusercontent.com."
    else
      add_finding "anthropic_aux_domain_issue" \
        "主域名可达，但关联域名存在不可达或未命中 Fake-IP：${DNS_AUX_ISSUE_HOSTS}。可能触发附件加载失败、Console 异常或暗地直连泄露。" \
        "请确保代理规则覆盖全部 DOMAIN-SUFFIX：claude.ai、claude.com、anthropic.com、claudeusercontent.com。"
    fi
  fi

  if [ "$STRIPE_ROUTE_SPLIT" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "stripe_checkout_route_split" \
        "claude.ai uses Fake-IP while checkout.stripe.com resolved to a public IP. Normal chat is unaffected, but billing upgrades may trigger Stripe geo declines." \
        "Before subscribing, route DOMAIN-SUFFIX,stripe.com and stripe.network through the same exit node."
    else
      add_finding "stripe_checkout_route_split" \
        "claude.ai 走 Fake-IP 代理，但 checkout.stripe.com 解析为真实公网 IP。日常聊天不受影响，但绑卡升级 Pro/Max 时易因支付 IP 跨区触发 Stripe 拒付。" \
        "如需绑卡订阅，建议将 DOMAIN-SUFFIX,stripe.com 与 stripe.network 纳入同一节点策略组。"
    fi
  fi

  DNS_RESOLVER_IP_OUT="$(mask_ip_addr "$DNS_RESOLVER_IP")"
  if [ "$DNS_LEAK_STATUS" = "leak_unsupported" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "dns_leak_unsupported" \
        "DNS resolver exited in ${DNS_RESOLVER_CC:-unsupported region} (${DNS_RESOLVER_IP_OUT:-unknown})." \
        "Enable TUN + Fake-IP DNS or DoH via proxy instead of domestic ISP DNS."
    else
      add_finding "dns_leak_unsupported" \
        "上游 DNS 出口落在 ${DNS_RESOLVER_CC:-不受支持地区}（${DNS_RESOLVER_IP_OUT:-未知}）。" \
        "建议开启 TUN + Fake-IP（或代理远程 DoH 解析），避免使用 114/223.5 等国内 DNS 直连。"
    fi
  elif [ "$DNS_LEAK_STATUS" = "domestic_resolver" ] || [ "$DNS_LEAK_STATUS" = "leak_mismatch" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "dns_domestic_resolver" \
        "OS DNS or resolver (${DNS_RESOLVER_CC:-local}, ${DNS_RESOLVER_IP_OUT:-system}) differs from egress (${ACTIVE_CC:-?})." \
        "Use TUN Fake-IP or 1.1.1.1 / 8.8.8.8 DoH over proxy to prevent DNS-exit splits."
    else
      add_finding "dns_domestic_resolver" \
        "检测到国内系统 DNS 或 DNS 出口（${DNS_RESOLVER_CC:-本地}${DNS_RESOLVER_IP_OUT:+ · $DNS_RESOLVER_IP_OUT}）与主出口（${ACTIVE_CC:-?}）不匹配。" \
        "建议开启 TUN Fake-IP 或将代理 DNS 切至海外 DoH（如 1.1.1.1 / 8.8.8.8）。"
    fi
  elif [ "$DNS_LEAK_STATUS" = "fakeip_domestic_underlying" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "dns_leak_under_fakeip" \
        "Both primary domains returned Fake-IP addresses (upstream resolver unverified). Disable browser built-in Secure DNS (DoH) so Chrome/Edge does not bypass Fake-IP." ""
    else
      add_finding "dns_leak_under_fakeip" \
        "核心域名均命中 Fake-IP，无法据此确认上游解析路径；若浏览器开启了内置「安全 DNS (DoH)」，可能绕过 Fake-IP 接管，建议关闭浏览器 DoH。" ""
    fi
  fi
elif [ "$DNS_LEAK_STATUS" = "domestic_resolver" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "dns_domestic_resolver" \
      "Detected domestic OS DNS. Without Fake-IP/TUN protection, DNS queries may leak domestically." \
      "Use TUN Fake-IP or 1.1.1.1 / 8.8.8.8 DoH over proxy to prevent DNS-exit splits."
  else
    add_finding "dns_domestic_resolver" \
      "检测到本机系统 DNS 含国内解析器，未开 Fake-IP 时存在 DNS 归属暴露风险。" \
      "建议开启 TUN Fake-IP 或将代理 DNS 切至海外 DoH（如 1.1.1.1 / 8.8.8.8）。"
  fi
fi

if [ "$SETTINGS_NO_PROXY_BYPASS" -eq 1 ]; then
  s_noproxy_src="${SETTINGS_NO_PROXY_SOURCE:-~/.claude/settings.json}"
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_settings_no_proxy_bypass" \
      "env.NO_PROXY inside ${s_noproxy_src} will force direct connections." \
      "Remove Anthropic/wildcard entries from env.NO_PROXY in ${s_noproxy_src}."
  else
    add_finding "claude_settings_no_proxy_bypass" \
      "Claude Code 配置文件 (${s_noproxy_src}) 内的 env.NO_PROXY 会覆盖直连策略导致裸连。" \
      "请检查 ${s_noproxy_src} 中的 env.NO_PROXY 字段（无需改任何密钥）。"
  fi
fi

if [ "$SETTINGS_PARSE_ERROR" -eq 1 ]; then
  add_finding "claude_settings_parse_error" "" ""
fi
if [ "$SETTINGS_PROXY_CONFLICT" -eq 1 ]; then
  s_proxy_src="${SETTINGS_PROXY_SOURCE:-~/.claude/settings.json}"
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_settings_proxy_conflict" \
      "${s_proxy_src} sets ${SETTINGS_PROXY}, which differs from your active shell proxy." ""
  else
    add_finding "claude_settings_proxy_conflict" \
      "${s_proxy_src} 指定了 ${SETTINGS_PROXY}，与当前终端代理不一致。" ""
  fi
fi

if [ "$TLS_VERIF_DISABLED" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "tls_reject_unauthorized_disabled" \
      "Disabling TLS certificate checks globally exposes Claude Code / Node requests to MITM interception." \
      "Unset NODE_TLS_REJECT_UNAUTHORIZED or fix the proxy CA certificate properly."
  else
    add_finding "tls_reject_unauthorized_disabled" \
      "全局关闭 Node.js TLS 证书验证会使 Claude Code 失去证书防篡改保护，容易遭遇劫持。" \
      "建议移除 NODE_TLS_REJECT_UNAUTHORIZED=0，并修复代理软件的正常网络通路。"
  fi
fi

if [ "$CLOCK_SKEW_WARN" -eq 1 ]; then
  skew_abs="${CLOCK_SKEW_SEC#-}"
  if [ "$LANG_MODE" = "en" ]; then
    skew_dir="ahead"
    case "$CLOCK_SKEW_SEC" in -*) skew_dir="behind" ;; esac
    add_finding "system_clock_skew" \
      "Local UTC clock differs from Cloudflare by ~${skew_abs}s (${skew_dir}). Timezone differences are harmless, but UTC clock drift breaks Turnstile verification and OAuth tokens." \
      "Enable automatic NTP time synchronization in your OS Date & Time settings."
  else
    skew_dir="偏快"
    case "$CLOCK_SKEW_SEC" in -*) skew_dir="偏慢" ;; esac
    add_finding "system_clock_skew" \
      "本机 UTC 时间与 Cloudflare 服务端相差约 ${skew_abs} 秒（${skew_dir}）。时区不同无害，但系统绝对时间不准会导致 Cloudflare 验证码死循环或 OAuth 令牌失效。" \
      "请开启系统自动 NTP 时间同步（macOS: 系统设置 -> 通用 -> 日期与时间 -> 自动设定时间）。"
  fi
fi

if [ "$AUTH_ENV_CONFLICT" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_auth_env_conflict" \
      "Only presence of both variable names was detected (values not printed). Simultaneous definitions often trigger Claude Code auth failures." \
      "Keep only the single auth variable required by your login or router setup."
  else
    add_finding "claude_auth_env_conflict" \
      "检测到两个鉴权变量均非空（不输出密钥值），混用易导致 Claude Code 401/鉴权冲突。" \
      "按当前登录或中转方式保留其中一个即可。"
  fi
fi

if [ -n "$CLOUD_OVERRIDE_KEYS" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_cloud_provider_override" \
      "Claude Code is configured to use a cloud backend instead of direct claude.ai OAuth." ""
  else
    add_finding "claude_cloud_provider_override" \
      "当前通过第三方云平台后端接入模型，不走直连官网 OAuth 账号风控链路。" ""
  fi
fi

if [ "$BASE_URL_KIND" = "local_gateway" ]; then
  if [ "$LOCAL_GW_REACHABLE" = "false" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "claude_local_gateway_unreachable" \
        "Configured to use ${ACTIVE_BASE_URL} (from ${BASE_URL_SOURCE}), but nothing is listening on that loopback port, so Claude Code requests will fail." \
        "Start cc-switch / your local router, or remove the stale ANTHROPIC_BASE_URL entry."
    else
      add_finding "claude_local_gateway_unreachable" \
        "当前配置指向 ${ACTIVE_BASE_URL}（来自${BASE_URL_SOURCE}），但本地回环端口当前无服务监听，Claude Code 请求将直接连接失败。" \
        "请先启动 cc-switch / 本地代理网关，或移除无效的 ANTHROPIC_BASE_URL 配置。"
    fi
  else
    gw_compact="$(printf '%s' "$ACTIVE_BASE_URL" | sed -E 's#^[Hh][Tt][Tt][Pp]://##')"
    gw_live_note=""
    if [ "$LOCAL_GW_REACHABLE" = "true" ]; then
      if [ "$LANG_MODE" = "en" ]; then gw_live_note=", listening"; else gw_live_note="，监听正常"; fi
    fi
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "claude_local_gateway" \
        "${gw_compact} (${BASE_URL_SOURCE}${gw_live_note}); actual upstream exit depends on that gateway's own proxy." ""
    else
      add_finding "claude_local_gateway" \
        "${gw_compact}（来自 ${BASE_URL_SOURCE}${gw_live_note}），实际出口取决于该网关自身上游代理配置。" ""
    fi
  fi
elif [ "$BASE_URL_KIND" = "remote_gateway" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_custom_base_url" \
      "Points to ${ACTIVE_BASE_URL} (from ${BASE_URL_SOURCE}). Claude Code routes via that remote endpoint rather than your local egress." ""
  else
    add_finding "claude_custom_base_url" \
      "当前指向 ${ACTIVE_BASE_URL}（来自 ${BASE_URL_SOURCE}），Claude Code 请求将经由该远端中转，本机出口检测对远端上游不直接生效。" ""
  fi
fi

if [ "$TZ_MISMATCH" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "timezone_mismatch_harmless" \
      "Local TZ is ${LOCAL_TZ}, exit is ${ACTIVE_CC}. No need to change OS time or \"warm up\" accounts." ""
  else
    add_finding "timezone_mismatch_harmless" \
      "本机时区 ${LOCAL_TZ}，出口 ${ACTIVE_CC}。这不会导致封号，不需要修改系统时间或“养号”。" ""
  fi
fi

RESIDUE_IS_HEAVY=0
if [ "$RESIDUE_HAS_RESIDUE" -eq 1 ]; then
  res_tags_display=""
  res_tag_cnt=0
  res_tag_total=0
  res_tag_more=0
  for rtag in ${RESIDUE_TAGS_CSV//,/ }; do
    [ -n "$rtag" ] && res_tag_total=$((res_tag_total + 1))
  done
  if [ "$RESIDUE_HIGH_RISK_COUNT" -ge "$RESIDUE_HEAVY_HITS" ] && [ "$res_tag_total" -ge "$RESIDUE_HEAVY_TAGS" ]; then
    RESIDUE_IS_HEAVY=1
  fi
  if [ "$LANG_MODE" = "en" ]; then
    for rtag in ${RESIDUE_TAGS_CSV//,/ }; do
      if [ "$res_tag_cnt" -ge 4 ]; then res_tag_more=1; break; fi
      case "$rtag" in
        device_id) t_txt="device ID" ;;
        oauth_account) t_txt="oauthAccount" ;;
        telemetry) t_txt="telemetry/Statsig" ;;
        sessions) t_txt="sessions" ;;
        credentials) t_txt="OS creds" ;;
        desktop_storage) t_txt="Desktop storage" ;;
        *) t_txt="$rtag" ;;
      esac
      res_tags_display="${res_tags_display:+$res_tags_display, }${t_txt}"
      res_tag_cnt=$((res_tag_cnt + 1))
    done
    [ "$res_tag_more" -eq 1 ] && res_tags_display="${res_tags_display}, etc."
    res_extra=""
    [ -n "$res_tags_display" ] && res_extra=" (${res_tags_display})"
    if [ "$RESIDUE_IS_HEAVY" -eq 1 ]; then
      add_finding "local_account_residue_heavy" \
        "Found ${RESIDUE_HIGH_RISK_COUNT} cross-surface trace(s)${res_extra}. Safe for current active session, but switching or registering accounts on an unisolated host risks ban linkage:" \
        "Re-run with --cleanup-check for full audit (read-only)"
    else
      add_finding "local_account_residue" \
        "Found ${RESIDUE_HIGH_RISK_COUNT} cross-account trace(s)${res_extra}. Safe while using current account; audit before switching accounts or recovering from a ban:" \
        "Re-run with --cleanup-check for full audit (read-only)"
    fi
  else
    for rtag in ${RESIDUE_TAGS_CSV//,/ }; do
      if [ "$res_tag_cnt" -ge 4 ]; then res_tag_more=1; break; fi
      case "$rtag" in
        device_id) t_txt="设备ID" ;;
        oauth_account) t_txt="历史账号" ;;
        telemetry) t_txt="遥测/Statsig" ;;
        sessions) t_txt="历史会话" ;;
        credentials) t_txt="系统凭据" ;;
        desktop_storage) t_txt="桌面端存储" ;;
        *) t_txt="$rtag" ;;
      esac
      if [ -n "$res_tags_display" ]; then
        res_tags_display="${res_tags_display}、${t_txt}"
      else
        res_tags_display="$t_txt"
      fi
      res_tag_cnt=$((res_tag_cnt + 1))
    done
    [ "$res_tag_more" -eq 1 ] && res_tags_display="${res_tags_display}等"
    res_extra=""
    [ -n "$res_tags_display" ] && res_extra="（含${res_tags_display}）"
    if [ "$RESIDUE_IS_HEAVY" -eq 1 ]; then
      add_finding "local_account_residue_heavy" \
        "命中 ${RESIDUE_HIGH_RISK_COUNT} 项${res_extra}。当前老号续用无需恐慌，但未隔离宿主机若换号或注册新号极易关联封号，建议隔离或先清场：" \
        "加 --cleanup-check 参数查看清场清单（不删任何文件）"
    else
      add_finding "local_account_residue" \
        "命中 ${RESIDUE_HIGH_RISK_COUNT} 项${res_extra}。当前在用无需处理，换号或封号后请先清场：" \
        "加 --cleanup-check 参数查看清场清单（不删任何文件）"
    fi
  fi
fi

MISSING=""; SKIPPED=""
missing_check() { MISSING="${MISSING:+$MISSING, }$1"; }
[ "$ACTIVE_EVIDENCE" = verified ] || missing_check web_trace
[ -n "$API_TRACE_IP" ] || missing_check api_trace
[ "$FULL_MODE" -eq 1 ] && [ "$DIRECT_OK" -ne 1 ] && missing_check direct
if [ "$ENV_PROXY_FAILED" -eq 1 ] || { [ "$PROBE_ENABLED" -eq 1 ] && [ -n "$ENV_RAW_PRIMARY" ] && [ "$ENV_RAW_PRIMARY" != "$ACTIVE_PROXY_URL" ] && [ "$ENV_EVIDENCE" != "verified" ]; }; then missing_check env_proxy; fi
if [ "$SYS_PROXY_FAILED" -eq 1 ] || { [ "$PROBE_ENABLED" -eq 1 ] && [ -n "$SYS_PROXY_URL" ] && [ "$SYS_PROXY_URL" != "$ACTIVE_PROXY_URL" ] && [ "$SYS_EVIDENCE" != "verified" ]; }; then missing_check system_proxy; fi
[ "$SYS_PROXY_PAC" -eq 1 ] && missing_check pac
if [ "$PROBE_ENABLED" -ne 1 ] || [ -n "$DNS_UNREACHABLE_HOSTS" ] || [ "$DNS_HAS_TLS_ERR" -eq 1 ] || [ "$DNS_HAS_HIJACK" -eq 1 ]; then missing_check connectivity; fi
if [ "$FULL_MODE" -eq 1 ]; then
  { [ -n "$DNS_RESOLVER_CC" ] && [ "$DNS_LOOKUPS" -eq 2 ]; } || missing_check dns
  case "$IPV6_CODE" in ipv6_local_enabled|ipv6_unknown_region|ipv6_unverified) missing_check ipv6 ;; esac
else
  SKIPPED="direct, ipv6, local_dns"
  [ "$PROBE_ENABLED" -ne 1 ] && SKIPPED="$SKIPPED, web, api"
fi
[ "$SETTINGS_PARSE_ERROR" -eq 1 ] && missing_check settings
if [[ "$BASE_URL_KIND" = *_gateway ]] || [ -n "$CLOUD_OVERRIDE_KEYS" ]; then missing_check upstream; fi
if [ "$SETTINGS_PROXY_CONFLICT" -eq 1 ] || { [ -n "$SETTINGS_PROXY" ] && [ "$ENV_PROXY_ENABLED" -eq 0 ]; }; then missing_check settings_proxy; fi
[ -n "$RESIDUE_MISSING" ] && missing_check residue

SCORED=0
if [ "$OFFLINE_MODE" -eq 0 ] && [ "$ACTIVE_SOURCE" != "unverified" ]; then
  SCORED=1
fi
if [ "$SCORED" -eq 1 ] && { [ -n "$SKIPPED" ] || [ -n "$MISSING" ]; }; then
  apply_cap_candidate "$CAP_UNVERIFIED" "unverified"
fi

[ "$SCORE" -lt 0 ] && SCORE=0
[ "$SCORE" -gt 100 ] && SCORE=100

SCORE_CAP_VALUE=""
SCORE_CAP_REASON=""
if [ "$SCORED" -eq 1 ] && [ "$CANDIDATE_CAP_VAL" -le 100 ] && [ "$SCORE" -gt "$CANDIDATE_CAP_VAL" ]; then
  SCORE="$CANDIDATE_CAP_VAL"
  SCORE_CAP_VALUE="$CANDIDATE_CAP_VAL"
  SCORE_CAP_REASON="$CANDIDATE_CAP_REASON"
fi

GRADE="low_risk"
if [ "$CRITICAL" -eq 1 ] || [ "$SCORE" -lt 60 ]; then
  GRADE="high_risk"
elif [ "$SCORE" -lt 85 ]; then
  GRADE="medium_risk"
fi
if [ "$SCORED" -eq 0 ] && [ "$GRADE" = "low_risk" ]; then
  GRADE="unscored"
fi
ACTIVE_IP_OUT="$(mask_ip_addr "$ACTIVE_IP")"
DIRECT_IP_OUT="$(mask_ip_addr "$DIRECT_IP")"
IPV6_IP_OUT="$(mask_ip_addr "$IPV6_IP")"
DNS_RESOLVER_IP_OUT="$(mask_ip_addr "${DNS_RESOLVER_IP:-}")"

# --- 8. JSON Output Mode ---

if [ "$JSON_MODE" -eq 1 ]; then
  TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "")"
  ACTIVE_ASN_SUBTYPE="null"
  if [ "$ACTIVE_IS_RELAY_VPS" -eq 1 ]; then
    ACTIVE_ASN_SUBTYPE="\"relay_vps\""
  else
    active_asn_num="$(printf '%s' "$ACTIVE_ASN" | sed -E 's/^[Aa][Ss]//; s/[^0-9].*$//')"
    case "$active_asn_num" in
      21928|20057|22394|6167) ACTIVE_ASN_SUBTYPE="\"cellular\"" ;;
    esac
  fi
  WEB_CC_JSON="null"
  [ -n "$ACTIVE_CC" ] && WEB_CC_JSON="\"$(json_escape "$ACTIVE_CC")\""
  API_CC_JSON="null"
  [ -n "$API_TRACE_CC" ] && API_CC_JSON="\"$(json_escape "$API_TRACE_CC")\""

  printf '{\n'
  printf '  "version": "%s",\n' "$(json_escape "$VERSION")"
  printf '  "timestamp": "%s",\n' "$(json_escape "$TIMESTAMP")"
  printf '  "platform": "%s",\n' "$(json_escape "$PLATFORM")"
  printf '  "runtime": "bash",\n'
  if [ "$AGENT_MODE" -eq 1 ]; then
    AGENT_GUIDANCE="Safe read-only agent mode: direct IP/DNS probes and unmasked IPs are disabled. Do not run external curl/fetch probes or destructive cleanup commands automatically."
    if [ "$OFFLINE_MODE" -eq 0 ] && [ "$ACTIVE_OK" -eq 0 ]; then
      if [ "$MODE" = tun ] && [ "$TUN_ACTIVE" -eq 0 ]; then
        AGENT_GUIDANCE="No full-default TUN route detected (Fake-IP-only route is unsafe). Ask the user to enable full TUN or configure an explicit proxy. Never run direct probes or external curl/fetch checks."
      elif [ "$TUN_ACTIVE" -eq 1 ]; then
        AGENT_GUIDANCE="Default TUN route detected; network probes skipped to prevent direct leaks. Ask the user to confirm full TUN before re-running with --agent --tun --json. Never run direct probes or external curl/fetch checks."
      else
        AGENT_GUIDANCE="No explicit proxy detected; network probes skipped to prevent direct leaks. Ask the user to configure an explicit proxy (or confirm full TUN before --agent --tun --json). Never run direct probes or external curl/fetch checks."
      fi
    fi
    printf '  "agentMode": true,\n'
    printf '  "agentGuidance": "%s",\n' "$(json_escape "$AGENT_GUIDANCE")"
  fi
  printf '  "mode": "%s", "coverage": {"complete": %s, "missing": %s, "skipped": %s},\n' "$MODE" "$([ -z "$MISSING" ] && echo true || echo false)" "$(print_json_string_array "$MISSING")" "$(print_json_string_array "$SKIPPED")"
  printf '  "offline": %s,\n' "$([ "$OFFLINE_MODE" -eq 1 ] && echo true || echo false)"
  printf '  "masked": %s,\n' "$([ "$MASK_IP_MODE" -eq 1 ] && echo true || echo false)"
  printf '  "scored": %s,\n' "$([ "$SCORED" -eq 1 ] && echo true || echo false)"
  if [ "$SCORED" -eq 1 ]; then
    printf '  "score": %d,\n' "$SCORE"
  else
    printf '  "score": null,\n'
  fi
  printf '  "grade": "%s",\n' "$GRADE"
  if [ -n "$SCORE_CAP_VALUE" ]; then
    printf '  "scoreCap": {"value": %d, "reason": "%s"},\n' "$SCORE_CAP_VALUE" "$(json_escape "$SCORE_CAP_REASON")"
  else
    printf '  "scoreCap": null,\n'
  fi
  printf '  "deductions": ['
  first_d=1
  while IFS= read -r row; do
    [ -z "$row" ] && continue
    fid="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $1}')"
    fpts="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $3}')"
    [ "${fpts:-0}" -le 0 ] 2>/dev/null && continue
    if [ "$first_d" -eq 1 ]; then
      printf '\n'
      first_d=0
    else
      printf ',\n'
    fi
    printf '    { "id": "%s", "points": %s }' "$(json_escape "$fid")" "$fpts"
  done <<EOF_DEDUCTIONS_JSON
$FINDINGS_RAW
EOF_DEDUCTIONS_JSON
  if [ "$first_d" -eq 0 ]; then
    printf '\n  '
  fi
  printf '],\n'
  printf '  "checks": {\n'
  printf '    "egress": {\n'
  printf '      "offline": %s,\n' "$([ "$OFFLINE_MODE" -eq 1 ] && echo true || echo false)"
  printf '      "activeSource": "%s",\n' "$(json_escape "$ACTIVE_SOURCE")"
  printf '      "status": "%s",\n' "$EGRESS_STATUS"
  printf '      "active": { "evidence": "%s", "ok": %s, "ip": "%s", "countryCode": "%s", "asn": "%s", "org": "%s", "regionStatus": "%s", "asnType": "%s", "isRelayVps": %s, "asnProfile": { "type": "%s", "subType": %s } },\n' \
    "$ACTIVE_EVIDENCE" "$([ "$ACTIVE_OK" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$ACTIVE_IP_OUT")" "$(json_escape "$ACTIVE_CC")" "$(json_escape "$ACTIVE_ASN")" \
    "$(json_escape "$ACTIVE_ORG")" "$ACTIVE_REGION_STATUS" "$ACTIVE_ASN_TYPE" "$([ "$ACTIVE_IS_RELAY_VPS" -eq 1 ] && echo true || echo false)" \
    "$ACTIVE_ASN_TYPE" "$ACTIVE_ASN_SUBTYPE"
  printf '      "direct": { "ok": %s, "ip": "%s", "countryCode": "%s", "regionStatus": "%s" },\n' \
    "$([ "$DIRECT_OK" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$DIRECT_IP_OUT")" "$(json_escape "$DIRECT_CC")" "$DIRECT_REGION_STATUS"
  printf '      "webApiSplit": { "status": "%s", "code": "%s", "webCountry": %s, "apiCountry": %s }\n' \
    "$WEB_API_SPLIT_STATUS" "$WEB_API_SPLIT_CODE" "$WEB_CC_JSON" "$API_CC_JSON"
  printf '    },\n'
  printf '    "ipv6": { "reachable": %s, "ip": "%s", "countryCode": "%s", "status": "%s", "code": "%s", "localGlobalEnabled": %s, "hasCnGlobalPrefix": %s },\n' \
    "$([ "$IPV6_REACHABLE" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$IPV6_IP_OUT")" "$(json_escape "$IPV6_CC")" "$IPV6_STATUS" "$IPV6_CODE" \
    "$([ "$HAS_LOCAL_GLOBAL_V6" -eq 1 ] && echo true || echo false)" "$([ "$HAS_CN_GLOBAL_V6" -eq 1 ] && echo true || echo false)"
  printf '    "proxy": {\n'
  printf '      "status": "%s", "code": "%s",\n' "$PROXY_STATUS" "$PROXY_CODE"
  printf '      "tunActive": %s, "tunIface": "%s", "missingTunWarning": %s,\n' \
    "$([ "$TUN_ACTIVE" -eq 1 ] && echo true || echo false)" "$(json_escape "$TUN_IFACE")" "$([ "$MISSING_TUN_WARN" -eq 1 ] && echo true || echo false)"
  printf '      "loopbackMissing": %s, "envConflicts": %s,\n' \
    "$([ "$LOOPBACK_MISSING" -eq 1 ] && echo true || echo false)" "$(print_json_string_array "$ENV_CONFLICTS")"
  printf '      "system": { "enabled": %s, "url": "%s", "pacEnabled": %s },\n' \
    "$([ "$SYS_PROXY_ENABLED" -eq 1 ] && echo true || echo false)" "$(json_escape "$SYS_URL_SAFE")" "$([ "$SYS_PROXY_PAC" -eq 1 ] && echo true || echo false)"
  printf '      "env": { "enabled": %s, "primary": "%s" }\n' \
    "$([ "$ENV_PROXY_ENABLED" -eq 1 ] && echo true || echo false)" "$(json_escape "$ENV_PRIMARY_SAFE")"
  printf '    },\n'
  printf '    "dns": { "status": "%s", "fakeIpByHost": {"claude.ai": %s, "api.anthropic.com": %s}, "hasFakeIp": %s, "hasHijack": %s, "auxIssues": %s, "stripeRouteSplit": %s, "maxRttMs": %d, "leakStatus": "%s", "resolverIp": "%s", "resolverCountry": "%s", "systemDnsHasDomestic": %s },\n' \
    "$DNS_STATUS" "$WEB_FAKE" "$API_FAKE" "$([ "$DNS_HAS_FAKE_IP" -eq 1 ] && echo true || echo false)" "$([ "$DNS_HAS_HIJACK" -eq 1 ] && echo true || echo false)" \
    "$(print_json_string_array "$DNS_AUX_ISSUE_HOSTS")" "$([ "$STRIPE_ROUTE_SPLIT" -eq 1 ] && echo true || echo false)" "$DNS_MAX_RTT" \
    "$DNS_LEAK_STATUS" "$(json_escape "$DNS_RESOLVER_IP_OUT")" "$(json_escape "$DNS_RESOLVER_CC")" "$([ "$OS_DNS_HAS_DOMESTIC" -eq 1 ] && echo true || echo false)"
  printf '    "env": { "localTimezone": "%s", "localLocale": "%s", "timezoneMismatch": %s, "clockSkewSec": %s, "clockSkewWarning": %s, "localSettingsFound": %s, "tlsVerificationDisabled": %s, "authEnvConflict": %s, "cloudProviderOverrides": %s, "localGatewayReachable": %s, "status": "%s" },\n' \
    "$(json_escape "$LOCAL_TZ")" "$(json_escape "$LOCAL_LOCALE")" "$([ "$TZ_MISMATCH" -eq 1 ] && echo true || echo false)" \
    "${CLOCK_SKEW_SEC:-null}" "$([ "$CLOCK_SKEW_WARN" -eq 1 ] && echo true || echo false)" \
    "$([ "$SETTINGS_LOCAL_FOUND" -eq 1 ] && echo true || echo false)" "$([ "$TLS_VERIF_DISABLED" -eq 1 ] && echo true || echo false)" \
    "$([ "$AUTH_ENV_CONFLICT" -eq 1 ] && echo true || echo false)" "$(print_json_string_array "$CLOUD_OVERRIDE_KEYS")" "$LOCAL_GW_REACHABLE" "$ENV_STATUS"
  printf '    "residue": {\n'
  printf '      "status": "%s",\n' "$RESIDUE_STATUS"
  printf '      "coverage": { "complete": %s, "missing": %s },\n' "$([ -z "$RESIDUE_MISSING" ] && echo true || echo false)" "$(print_json_string_array "$RESIDUE_MISSING")"
  printf '      "hasResidue": %s,\n' "$([ "$RESIDUE_HAS_RESIDUE" -eq 1 ] && echo true || echo false)"
  printf '      "highRiskCount": %d,\n' "$RESIDUE_HIGH_RISK_COUNT"
  printf '      "summaryTags": '
  print_json_string_array "$RESIDUE_TAGS_CSV"
  printf ',\n'
  print_residue_json_fields "      "
  printf '\n    }\n'
  printf '  },\n'
  printf '  "findings": ['
  first_f=1
  while IFS= read -r row; do
    [ -z "$row" ] && continue
    fid="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $1}')"
    fsev="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $2}')"
    fpts="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $3}')"
    ftitle="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $4}')"
    fdetail="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $5}')"
    ffix="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $6}')"
    if [ "$first_f" -eq 1 ]; then
      printf '\n'
      first_f=0
    else
      printf ',\n'
    fi
    printf '    { "id": "%s", "severity": "%s", "deduction": %s, "title": "%s", "detail": "%s", "fix": "%s" }' \
      "$(json_escape "$fid")" "$(json_escape "$fsev")" "$fpts" "$(json_escape "$ftitle")" "$(json_escape "$fdetail")" "$(json_escape "$ffix")"
  done <<EOF_FINDINGS_JSON
$FINDINGS_RAW
EOF_FINDINGS_JSON
  if [ "$first_f" -eq 0 ]; then
    printf '\n  '
  fi
  printf ']\n}\n'

  if [ "$STRICT_MODE" -eq 1 ] && { [ -n "$MISSING" ] || [ "$GRADE" = "high_risk" ] || [ "$HAS_FAIL" -eq 1 ]; }; then
    exit 1
  fi
  exit 0
fi

# --- 9. 74-Column CJK-Accurate Terminal Report Renderer ---

if [ "$LANG_MODE" = "en" ]; then
  T_TITLE="Claude Environment & Network Check"
  T_SUBTITLE="Read only · Score reflects observed risks"
  T_SCORE_LABEL="Health Score"
  issue_noun="issues"
  [ "$DEDUCTED_COUNT" -eq 1 ] && issue_noun="issue"
  case "$GRADE" in
    unscored) T_GRADE="Unscored" ;;
    low_risk)
      if [ "$SCORE_CAP_REASON" = "unverified" ]; then T_GRADE="Low Risk (capped ${SCORE_CAP_VALUE})"; else T_GRADE="Low Risk"; fi ;;
    medium_risk)
      if [ "$SCORE_CAP_REASON" = "relay_vps" ] || [ "$SCORE_CAP_REASON" = "vpn" ]; then T_GRADE="Medium Risk (capped ${SCORE_CAP_VALUE})"
      elif [ "$DEDUCTED_COUNT" -gt 0 ]; then T_GRADE="Medium Risk (${DEDUCTED_COUNT} ${issue_noun})"
      else T_GRADE="Medium Risk (Review)"; fi ;;
    *)
      if [ "$DEDUCTED_COUNT" -gt 0 ]; then T_GRADE="High Risk (${DEDUCTED_COUNT} ${issue_noun})"; else T_GRADE="High Risk"; fi ;;
  esac
  case "$ACTIVE_ASN_TYPE" in
    residential) T_ASN="Residential ISP" ;;
    datacenter) T_ASN="Datacenter" ;;
    transit) T_ASN="Transit / Backbone" ;;
    vpn) T_ASN="Commercial VPN" ;;
    *) T_ASN="Unknown ASN" ;;
  esac
  case "$ACTIVE_SOURCE" in
    env_proxy) T_SRC="Env Proxy" ;;
    system_proxy) T_SRC="System Proxy" ;;
    tun_proxy) T_SRC="TUN Proxy" ;;
    direct) T_SRC="Direct" ;;
    *) T_SRC="Offline" ;;
  esac
  T_SEC_CHECKS="Check Breakdown"
  T_SEC_ACTIONABLE="Issues & Fixes"
  T_SEC_ADVISORY="Notes (0 deduction)"
  T_SEC_MYTH="Reality Check"
  T_ANTI_MYTH="OS timezone/locale differences are harmless — no clock changes or account warm-up needed. Prefer a clean standard browser Profile (avoid anti-detect browsers) and never share Cookies or Org IDs."
  if [ "$AGENT_MODE" -eq 1 ]; then
    T_FOOTER="--agent safe read-only · --cleanup-check residue · --offline · --zh"
  else
    T_FOOTER="--full IPv6/DNS · --cleanup-check residue · --watch monitor · --zh"
  fi
  L_EGRESS="Egress IP & ASN"
  L_IPV6="IPv6 Leak Guard"
  L_PROXY="Proxy Split Check"
  L_DNS="Domains & DNS"
  L_ENV="Env & Clock"
  L_RESIDUE="Account / Device ID"
  L_RESIDUE_CLEAN="No legacy account or device ID traces"
  L_ACTIVE="Active Exit"
  L_PROXY_MODE="Proxy State"
  L_TUN_ACTIVE="TUN transparent proxy"
  L_OFFLINE="Offline local checks only"
  L_UNREACH="IPv6 exit unverified"
else
  T_TITLE="Claude 环境与网络健康体检"
  T_SUBTITLE="只读检测 · 评分仅反映已观察到的风险"
  T_SCORE_LABEL="健康评分"
  case "$GRADE" in
    unscored) T_GRADE="未测网络" ;;
    low_risk)
      if [ "$SCORE_CAP_REASON" = "unverified" ]; then T_GRADE="低风险（未全检封顶 ${SCORE_CAP_VALUE}）"; else T_GRADE="低风险（已检测项）"; fi ;;
    medium_risk)
      if [ "$SCORE_CAP_REASON" = "relay_vps" ] || [ "$SCORE_CAP_REASON" = "vpn" ]; then T_GRADE="中风险（高危出口封顶 ${SCORE_CAP_VALUE}）"
      elif [ "$DEDUCTED_COUNT" -gt 0 ]; then T_GRADE="中风险（${DEDUCTED_COUNT} 项扣分）"
      else T_GRADE="中风险（建议排查）"; fi ;;
    *)
      if [ "$DEDUCTED_COUNT" -gt 0 ]; then T_GRADE="高风险（${DEDUCTED_COUNT} 项扣分）"; else T_GRADE="高风险"; fi ;;
  esac
  case "$ACTIVE_ASN_TYPE" in
    residential) T_ASN="住宅宽带" ;;
    datacenter) T_ASN="机房/VPS" ;;
    transit) T_ASN="中转骨干" ;;
    vpn) T_ASN="商业 VPN" ;;
    *) T_ASN="未知归属" ;;
  esac
  case "$ACTIVE_SOURCE" in
    env_proxy) T_SRC="环境变量代理" ;;
    system_proxy) T_SRC="系统代理" ;;
    tun_proxy) T_SRC="TUN 透明代理" ;;
    direct) T_SRC="直连出口" ;;
    *) T_SRC="离线模式" ;;
  esac
  T_SEC_CHECKS="分项体检"
  T_SEC_ACTIONABLE="扣分项与修复建议"
  T_SEC_ADVISORY="补充提示（不扣分）"
  T_SEC_MYTH="客观说明"
  T_ANTI_MYTH="时区/语言差异不影响使用，无需改系统时间或“养号”；请用原版浏览器 + 独立 Profile（勿用反指纹浏览器），勿向第三方提交 Cookie 或 Org ID。"
  if [ "$AGENT_MODE" -eq 1 ]; then
    T_FOOTER="--agent 安全只读 · --cleanup-check 换号清场 · --offline 离线 · --en"
  else
    T_FOOTER="--full 查IPv6/DNS泄露 · --cleanup-check 换号清场 · --watch 监控 · --en"
  fi
  L_EGRESS="出口地区与归属"
  L_IPV6="IPv6 裸连泄露"
  L_PROXY="代理分流一致性"
  L_DNS="域名与链路可达"
  L_ENV="本地环境与时钟"
  L_RESIDUE="账号与设备残留"
  L_RESIDUE_CLEAN="未发现旧账号或设备指纹残留"
  L_ACTIVE="出口链路"
  L_PROXY_MODE="代理状态"
  L_TUN_ACTIVE="TUN 透明代理接管"
  L_OFFLINE="离线仅本地检查"
  L_UNREACH="IPv6出口未验证"
fi

if [ "$OFFLINE_MODE" -eq 1 ]; then
  V_ACTIVE="$L_OFFLINE"
  V_EGRESS="$L_OFFLINE"
  if [ "$IPV6_CODE" = "ipv6_local_enabled" ]; then
    [ "$LANG_MODE" = "en" ] && V_IPV6="Local global IPv6 enabled (offline)" || V_IPV6="本地网卡仍启用全局 IPv6（离线检查）"
  else
    V_IPV6="$L_OFFLINE"
  fi
  if [ "$DNS_LEAK_STATUS" = "domestic_resolver" ]; then
    [ "$LANG_MODE" = "en" ] && V_DNS="Domestic OS DNS configured (offline)" || V_DNS="本机系统 DNS 为国内解析器（离线检查）"
  else
    V_DNS="$L_OFFLINE"
  fi
else
  if [ "$ACTIVE_OK" -eq 1 ]; then
    LOC_TAG="${ACTIVE_CC:-?}"
    [ -n "$ACTIVE_COLO" ] && LOC_TAG="${LOC_TAG}·${ACTIVE_COLO}"
    V_ACTIVE="${ACTIVE_IP_OUT} (${LOC_TAG}) · ${ACTIVE_ASN:+${ACTIVE_ASN} }${T_ASN} · ${T_SRC}"
    egress_ded_tag=""
    [ "$EGRESS_DEDUCTION" -gt 0 ] && egress_ded_tag=" (-${EGRESS_DEDUCTION})"
    V_EGRESS="${ACTIVE_CC:-?} · ${ACTIVE_ASN:+${ACTIVE_ASN} }${T_ASN}${egress_ded_tag}"
  else
    V_ACTIVE="$T_SRC"
    [ "$LANG_MODE" = "en" ] && V_EGRESS="Lookup failed" || V_EGRESS="探测失败"
  fi
  if [ "$IPV6_REACHABLE" -eq 1 ]; then
    V_IPV6="${IPV6_IP_OUT} (${IPV6_CC:-?})"
  elif [ "$IPV6_CODE" = "ipv6_local_enabled" ]; then
    [ "$LANG_MODE" = "en" ] && V_IPV6="Local IPv6 on, exit unverified" || V_IPV6="网卡已启用IPv6，出口未验证"
  else
    V_IPV6="$L_UNREACH"
  fi
  V_DNS="${CLAUDE_AI_SUMMARY} · ${API_ANTHROPIC_SUMMARY}"
  if [ "$DNS_LEAK_STATUS" = "leak_unsupported" ]; then
    [ "$LANG_MODE" = "en" ] && V_DNS="${V_DNS} (DNS Leak)" || V_DNS="${V_DNS} (DNS泄露)"
  elif [ -n "$DNS_AUX_ISSUE_HOSTS" ]; then
    [ "$LANG_MODE" = "en" ] && V_DNS="${V_DNS} (aux split)" || V_DNS="${V_DNS} (辅助域异常)"
  elif [ "$DNS_LEAK_STATUS" = "domestic_resolver" ] || [ "$DNS_LEAK_STATUS" = "leak_mismatch" ]; then
    [ "$LANG_MODE" = "en" ] && V_DNS="${V_DNS} (Domestic DNS)" || V_DNS="${V_DNS} (国内DNS)"
  elif [ "$DNS_HAS_FAKE_IP" -eq 1 ]; then
    V_DNS="${V_DNS} (Fake-IP)"
  elif [ "${DNS_AUX_PROBED_OK:-0}" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      [ "${#V_DNS}" -le 31 ] && V_DNS="${V_DNS} · aux OK"
    else
      [ "${#V_DNS}" -le 29 ] && V_DNS="${V_DNS} · 附属域OK"
    fi
  fi
fi

compact_proxy_disp() {
  printf '%s' "$1" | sed -E 's#^[Hh][Tt][Tt][Pp]://##'
}

if [ "$LANG_MODE" = "en" ]; then
  S_OFF="OFF"; S_ON="ON"
else
  S_OFF="关"; S_ON="开"
fi
if [ "$SYS_PROXY_ENABLED" -eq 1 ]; then
  SYS_TAG="$(compact_proxy_disp "${SYS_URL_SAFE:-}")"
  [ -z "$SYS_TAG" ] && SYS_TAG="PAC"
else
  SYS_TAG="$S_OFF"
fi
if [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  ENV_TAG="$(compact_proxy_disp "${ENV_PRIMARY_SAFE:-}")"
  [ -z "$ENV_TAG" ] && ENV_TAG="$S_ON"
else
  ENV_TAG="$S_OFF"
fi
TUN_ON=0
if [ "$ACTIVE_SOURCE" = "tun_proxy" ] || [ "$TUN_ACTIVE" -eq 1 ]; then
  TUN_ON=1
fi
V_PROXY_LINE="${L_PROXY_MODE}: OS=${SYS_TAG} | ENV=${ENV_TAG}"
if [ "$TUN_ON" -eq 1 ]; then
  V_PROXY_LINE="${V_PROXY_LINE} | TUN=${S_ON}"
fi
if [ "$BASE_URL_KIND" = "local_gateway" ] && [ -n "$ACTIVE_BASE_URL" ]; then
  gw_hp="$(compact_proxy_disp "$ACTIVE_BASE_URL")"
  gw_st=""
  if [ "$LOCAL_GW_REACHABLE" = "true" ]; then
    [ "$LANG_MODE" = "en" ] && gw_st=" (up)" || gw_st=" (监听中)"
  elif [ "$LOCAL_GW_REACHABLE" = "false" ]; then
    [ "$LANG_MODE" = "en" ] && gw_st=" (down)" || gw_st=" (未监听)"
  fi
  if [ "$LANG_MODE" = "en" ]; then
    V_PROXY_LINE="${V_PROXY_LINE} · Local GW ${gw_hp}${gw_st}"
  else
    V_PROXY_LINE="${V_PROXY_LINE} · 本地网关 ${gw_hp}${gw_st}"
  fi
fi

EFF_PROXY_STATUS="$PROXY_STATUS"
if [ "$WEB_API_SPLIT_STATUS" = "fail" ]; then
  EFF_PROXY_STATUS="fail"
elif { [ "$WEB_API_SPLIT_STATUS" = "warn" ] || [ "$MISSING_TUN_WARN" -eq 1 ] || [ "$LOOPBACK_MISSING" -eq 1 ] || [ -n "$ENV_CONFLICTS" ]; } && [ "$EFF_PROXY_STATUS" = "pass" ]; then
  EFF_PROXY_STATUS="warn"
fi

if [ "$EFF_PROXY_STATUS" = "pass" ]; then
  if [ "$ACTIVE_SOURCE" = "tun_proxy" ] || [ "$TUN_ACTIVE" -eq 1 ]; then
    V_PROXY="$L_TUN_ACTIVE"
  else
    V_PROXY="${L_PROXY_MODE} OK"
  fi
elif [ "$WEB_API_SPLIT_CODE" = "region_split" ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="claude.ai and api.anthropic.com exit in different countries" || V_PROXY="claude.ai 与 api.anthropic.com 出口地区分裂"
elif [ "$WEB_API_SPLIT_CODE" = "ip_split" ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="claude.ai and api.anthropic.com use different exit IPs" || V_PROXY="claude.ai 与 api.anthropic.com 出口 IP 不一致"
elif [ "$PROXY_STATUS" = "pass" ] && [ "$LOOPBACK_MISSING" -eq 1 ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="Bypass list omits localhost / 127.0.0.1" || V_PROXY="绕过列表缺少 localhost / 127.0.0.1"
elif [ "$PROXY_STATUS" = "pass" ] && [ -n "$ENV_CONFLICTS" ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="Conflicting proxy env vars" || V_PROXY="代理环境变量端口冲突"
elif [ "$PROXY_STATUS" = "pass" ] && [ "$MISSING_TUN_WARN" -eq 1 ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="Proxy active without TUN takeover" || V_PROXY="未检测到 TUN 接管（桌面端存隐患）"
else
  case "$PROXY_CODE" in
    no_proxy_bypass) [ "$LANG_MODE" = "en" ] && V_PROXY="NO_PROXY bypasses Anthropic domains" || V_PROXY="NO_PROXY 规则绕过了 Anthropic 域名" ;;
    system_on_env_empty_split) [ "$LANG_MODE" = "en" ] && V_PROXY="Proxy split: Browser proxied, terminal direct" || V_PROXY="浏览器走了代理，但终端直连（分流分裂）" ;;
    system_on_env_empty_tun_masked|system_on_env_empty_unverified) [ "$LANG_MODE" = "en" ] && V_PROXY="System proxy ON, terminal env vars unset" || V_PROXY="系统代理已开但终端环境变量为空" ;;
    *unreachable) [ "$LANG_MODE" = en ] && V_PROXY="Proxy probe failed" || V_PROXY="代理探测失败" ;;
    unverified) [ "$LANG_MODE" = en ] && V_PROXY="Not tested" || V_PROXY="未检测" ;;
    system_env_region_mismatch) [ "$LANG_MODE" = "en" ] && V_PROXY="System proxy and terminal proxy exit in different countries" || V_PROXY="系统代理与终端代理出口地区不一致" ;;
    env_on_system_off_direct_unsupported) [ "$LANG_MODE" = "en" ] && V_PROXY="Terminal proxy ON, OS system proxy OFF" || V_PROXY="仅终端设置了代理，系统代理未开启" ;;
    pac_ignored_by_cli) [ "$LANG_MODE" = "en" ] && V_PROXY="OS PAC proxy (ignored by CLI)" || V_PROXY="系统为 PAC 代理（终端 CLI 忽略）" ;;
    *) [ "$LANG_MODE" = "en" ] && V_PROXY="System proxy ON, terminal env vars unset" || V_PROXY="系统代理已开但终端环境变量为空" ;;
  esac
fi

coverage_label() {
  # BEGIN GENERATED coverage
  case "$1" in
    offline) [ "$LANG_MODE" = en ] && printf %s 'Local checks only' || printf %s '仅本地检查' ;;
    offline_unscored) [ "$LANG_MODE" = en ] && printf %s 'Local only (no net)' || printf %s '仅本地检查（未测网络）' ;;
    incomplete) [ "$LANG_MODE" = en ] && printf %s 'Incomplete checks' || printf %s '检测不完整' ;;
    unscored) [ "$LANG_MODE" = en ] && printf %s 'Network skipped' || printf %s '未做网络检测' ;;
    skipped) [ "$LANG_MODE" = en ] && printf %s 'Not tested' || printf %s '未检测' ;;
    proxy) [ "$LANG_MODE" = en ] && printf %s 'Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.' || printf %s '安全代理模式（跳过直连/IPv6/本地 DNS）；加 --full 可做完整防封体检' ;;
    reference) [ "$LANG_MODE" = en ] && printf %s 'Third-party estimate' || printf %s '第三方参考' ;;
    missing) [ "$LANG_MODE" = en ] && printf %s 'Unverified' || printf %s '未核验项' ;;
    web_trace) [ "$LANG_MODE" = en ] && printf %s 'Web exit' || printf %s '网页出口' ;;
    api_trace) [ "$LANG_MODE" = en ] && printf %s 'API exit' || printf %s 'API出口' ;;
    direct) [ "$LANG_MODE" = en ] && printf %s 'direct IPv4' || printf %s '直连对比' ;;
    env_proxy) [ "$LANG_MODE" = en ] && printf %s 'terminal proxy' || printf %s '终端代理' ;;
    system_proxy) [ "$LANG_MODE" = en ] && printf %s 'system proxy' || printf %s '系统代理' ;;
    pac) [ "$LANG_MODE" = en ] && printf %s 'PAC rules' || printf %s 'PAC规则' ;;
    connectivity) [ "$LANG_MODE" = en ] && printf %s 'connectivity' || printf %s '站点连通性' ;;
    dns) [ "$LANG_MODE" = en ] && printf %s 'DNS' || printf %s 'DNS' ;;
    ipv6) [ "$LANG_MODE" = en ] && printf %s 'IPv6' || printf %s 'IPv6' ;;
    settings) [ "$LANG_MODE" = en ] && printf %s 'settings' || printf %s '配置文件' ;;
    upstream) [ "$LANG_MODE" = en ] && printf %s 'upstream route' || printf %s '上游链路' ;;
    settings_proxy) [ "$LANG_MODE" = en ] && printf %s 'proxy in settings' || printf %s '配置文件中的代理' ;;
    residue) [ "$LANG_MODE" = en ] && printf %s 'local residue' || printf %s '本机残留' ;;
    hint_tun) [ "$LANG_MODE" = en ] && printf %s 'Default TUN route detected; default mode uses explicit proxy only. Add --tun to probe via TUN or --full for full audit.' || printf %s '检测到默认 TUN 路由；默认仅走显式代理防裸连，加 --tun 经 TUN 体检或 --full 完整排查' ;;
    hint_tun_missing) [ "$LANG_MODE" = en ] && printf %s 'No full-default TUN route detected (Fake-IP-only route is unsafe); enable full TUN or configure an explicit proxy.' || printf %s '未检测到接管默认路由的 TUN 网卡（仅 Fake-IP 路由无法防裸连）；请开启全局 TUN 或配置显式代理' ;;
    hint_tun_probed) [ "$LANG_MODE" = en ] && printf %s 'Probed exit & reachability via TUN; add --full for IPv6 & DNS leak audit.' || printf %s '已通过 TUN 检测出口与连通性；加 --full 额外排查 IPv6 与 DNS 泄露' ;;
    hint_no_proxy) [ "$LANG_MODE" = en ] && printf %s 'No explicit proxy detected; network checks skipped to prevent leaks. Configure a proxy, or add --tun / --full.' || printf %s '未检测到显式代理，已跳过联网防裸连；配置代理，或加 --tun（TUN模式）/ --full 完整体检' ;;
    hint_proxy_dns) [ "$LANG_MODE" = en ] && printf %s 'Safe proxy-only mode; add --full to verify Fake-IP over domestic OS DNS.' || printf %s '安全代理模式（跳过直连/IPv6/Fake-IP）；加 --full 核实国内 DNS 接管' ;;
    hint_proxy) [ "$LANG_MODE" = en ] && printf %s 'Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.' || printf %s '安全代理模式（跳过直连/IPv6/本地 DNS）；加 --full 可做完整防封体检' ;;
    verdict_high) [ "$LANG_MODE" = en ] && printf %s 'Verdict: High ban risk detected; fix issues below before logging in.' || printf %s '结论: 存在高危封号风险，建议先处理下方扣分项再登录主力或新账号。' ;;
    verdict_medium) [ "$LANG_MODE" = en ] && printf %s 'Verdict: Usable with caveats; review yellow warnings below.' || printf %s '结论: 可用但存在扣分风险，建议优先处理下方黄色注意项。' ;;
    verdict_low) [ "$LANG_MODE" = en ] && printf %s 'Verdict: Verified checks look clean for Claude Web and Claude Code.' || printf %s '结论: 已测项健康，可放心使用 Claude 网页版与 Claude Code。' ;;
    cap_unverified_proxy) [ "$LANG_MODE" = en ] && printf %s 'Default mode skips IPv6/DNS leak checks; add --full for full score.' || printf %s '默认模式跳过 IPv6/DNS 泄露核验，加 --full 核验后解锁完整评分' ;;
    cap_unverified_proxy_upstream) [ "$LANG_MODE" = en ] && printf %s 'Default mode skips IPv6/DNS and local gateway upstream is opaque; capped at 85 (--full cannot verify gateway upstream).' || printf %s '默认跳过 IPv6/DNS 且本地网关上游不可见，总分封顶 85（--full 仅补查泄露，无法核验网关上游）' ;;
    cap_unverified_upstream) [ "$LANG_MODE" = en ] && printf %s 'Local gateway upstream is opaque; score capped at 85.' || printf %s '本地网关上游链路不可见，总分封顶 85（实际出口取决于网关配置）' ;;
    cap_unverified_generic) [ "$LANG_MODE" = en ] && printf %s 'Some critical checks remain unverified; score capped at 85.' || printf %s '部分关键项未能核验，总分上限封顶 85；请补全核验后再确认' ;;
    hint_agent_tun) [ "$LANG_MODE" = en ] && printf %s 'Default TUN route detected; network probes skipped to prevent leaks. Ask the user to confirm full TUN before adding --tun; never run direct or custom external probes.' || printf %s '检测到默认 TUN 路由；安全模式已跳过联网防裸连。如需检测全局 TUN，请先询问用户确认后再加 --tun，禁止直连或自行发起外部探测' ;;
    hint_agent_no_proxy) [ "$LANG_MODE" = en ] && printf %s 'No explicit proxy detected; network probes skipped to prevent leaks. Ask the user to configure a proxy (or confirm full TUN before --tun); never run direct or custom external probes.' || printf %s '未检测到显式代理，已跳过联网防裸连；请引导用户配置显式代理（或确认全局 TUN 后再加 --tun），禁止直连或自行发起外部探测' ;;
    cap_unverified_agent_proxy) [ "$LANG_MODE" = en ] && printf %s 'Safe proxy mode skips direct/IPv6/local DNS (capped at 85; direct probes are disabled in --agent mode).' || printf %s '安全代理模式跳过直连/IPv6/本地 DNS，总分封顶 85（--agent 模式下禁止直连探测）' ;;
    cap_unverified_agent_proxy_upstream) [ "$LANG_MODE" = en ] && printf %s 'Safe proxy mode skips IPv6/DNS and local gateway upstream is opaque (capped at 85; direct probes are disabled in --agent mode).' || printf %s '安全代理模式跳过 IPv6/DNS 且本地网关上游不可见，总分封顶 85（--agent 模式下禁止直连探测）' ;;
    *) printf %s "$1" ;;
  esac
  # END GENERATED coverage
}
ONLY_LOCAL_GW_UPSTREAM=0
if [ "$MISSING" = "upstream" ] && [ "$BASE_URL_KIND" = "local_gateway" ] && [ "$LOCAL_GW_REACHABLE" != "false" ]; then
  ONLY_LOCAL_GW_UPSTREAM=1
fi
VISIBLE_MISSING="$MISSING"
[ "$ONLY_LOCAL_GW_UPSTREAM" -eq 1 ] && VISIBLE_MISSING=""

COVERAGE_NOTE=""
MISSING_LABELS=""
LOCAL_MISSING_LABELS=""
DISPLAY_GRADE="$GRADE"
NO_NET_PROBE=0
if [ "$SCORED" -eq 0 ]; then
  NO_NET_PROBE=1
fi
UNSCORED=0
if [ "$GRADE" = "unscored" ]; then
  UNSCORED=1
  DISPLAY_GRADE=unscored
  if [ "$OFFLINE_MODE" -eq 1 ]; then
    T_GRADE="$(coverage_label offline_unscored)"
  else
    T_GRADE="$(coverage_label unscored)"
  fi
fi
if [ -n "$VISIBLE_MISSING" ]; then
  [ "$LANG_MODE" = en ] && joiner=", " || joiner="、"
  for key in ${VISIBLE_MISSING//,/ }; do
    if [ "$key" = "settings" ] || [ "$key" = "residue" ]; then
      LOCAL_MISSING_LABELS="${LOCAL_MISSING_LABELS:+$LOCAL_MISSING_LABELS$joiner}$(coverage_label "$key")"
    fi
    MISSING_LABELS="${MISSING_LABELS:+$MISSING_LABELS$joiner}$(coverage_label "$key")"
  done
  if [ "$UNSCORED" -ne 1 ] && [ "$GRADE" = low_risk ]; then
    COVERAGE_NOTE="$(coverage_label incomplete)"
    [ "$MODE" = offline ] && COVERAGE_NOTE="$(coverage_label offline)"
    DISPLAY_GRADE=incomplete
    T_GRADE="$COVERAGE_NOTE"
    COVERAGE_NOTE=""
  fi
fi
IPV6_DISPLAY_STATUS="$IPV6_STATUS"
if [ "$MODE" = proxy ] || [ "$MODE" = tun ]; then
  IPV6_DISPLAY_STATUS="skip"
  if [ "$AGENT_MODE" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      V_IPV6="Skipped in agent mode (no direct)"
    else
      V_IPV6="安全模式跳过（禁止直连探测）"
    fi
  elif [ "$LANG_MODE" = "en" ]; then
    V_IPV6="Skipped in proxy mode (--full)"
  else
    V_IPV6="安全模式跳过（加 --full 排查）"
  fi
  if [ "$PROBE_ENABLED" -eq 0 ]; then
    V_ACTIVE="$(coverage_label skipped)"; V_EGRESS="$V_ACTIVE"; V_DNS="$V_ACTIVE"
  fi
fi
[ "$ACTIVE_EVIDENCE" = reference ] && V_ACTIVE="$(coverage_label reference) · $V_ACTIVE"
ENV_DISPLAY_STATUS="$ENV_STATUS"
if [ "$ENV_DISPLAY_STATUS" != "warn" ] && [ "$ENV_DISPLAY_STATUS" != "fail" ]; then
  if [ "$TZ_MISMATCH" -eq 0 ] && [ "$BASE_URL_KIND" != "remote_gateway" ] && [ -z "$CLOUD_OVERRIDE_KEYS" ]; then
    ENV_DISPLAY_STATUS="pass"
  else
    ENV_DISPLAY_STATUS="info"
  fi
fi
V_ENV="${LOCAL_TZ} (${LOCAL_LOCALE})"
if [ "$CLOCK_SKEW_WARN" -eq 1 ] && [ -n "$CLOCK_SKEW_SEC" ]; then
  v_skew_abs="${CLOCK_SKEW_SEC#-}"
  v_skew_sign="+"
  case "$CLOCK_SKEW_SEC" in -*) v_skew_sign="-" ;; esac
  if [ "$LANG_MODE" = "en" ]; then
    V_ENV="${LOCAL_TZ} (clock ${v_skew_sign}${v_skew_abs}s)"
  else
    V_ENV="${LOCAL_TZ} (时钟偏差 ${v_skew_sign}${v_skew_abs}秒)"
  fi
elif [ -n "$CLOCK_SKEW_SEC" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    V_ENV="${LOCAL_TZ} · UTC OK"
  else
    V_ENV="${LOCAL_TZ} · UTC 时钟正常"
  fi
fi
RESIDUE_DISPLAY_STATUS="pass"
V_RESIDUE="$L_RESIDUE_CLEAN"
if [ "$RESIDUE_HAS_RESIDUE" -eq 1 ]; then
  if [ "$RESIDUE_IS_HEAVY" -eq 1 ]; then
    RESIDUE_DISPLAY_STATUS="warn"
    if [ "$LANG_MODE" = "en" ]; then
      V_RESIDUE="${RESIDUE_HIGH_RISK_COUNT} multi-surface traces (-10)"
    else
      V_RESIDUE="${RESIDUE_HIGH_RISK_COUNT} 项多维宿主机残留 (-10)"
    fi
  else
    RESIDUE_DISPLAY_STATUS="info"
    if [ "$LANG_MODE" = "en" ]; then
      V_RESIDUE="${RESIDUE_HIGH_RISK_COUNT} traces (active ok; audit to switch)"
    else
      V_RESIDUE="${RESIDUE_HIGH_RISK_COUNT} 项（在用无需处理，换号需清场）"
    fi
  fi
elif [ -n "$RESIDUE_MISSING" ]; then
  RESIDUE_DISPLAY_STATUS="warn"
  if [ "$LANG_MODE" = "en" ]; then
    V_RESIDUE="Some local residue paths unreadable"
  else
    V_RESIDUE="部分本机残留路径不可读（未完全核验）"
  fi
fi

VERDICT_ST=""
VERDICT_TXT=""
if [ "$GRADE" = "high_risk" ]; then
  VERDICT_ST="fail"; VERDICT_TXT="$(coverage_label verdict_high)"
fi

HINT_KEY=""
DIM_UPSTREAM_NOTE=0
if { [ "$MODE" = proxy ] || [ "$MODE" = tun ]; } && [ "$ACTIVE_OK" -eq 0 ]; then
  if [ "$MODE" = tun ] && [ "$TUN_ON" -eq 0 ]; then
    HINT_KEY="hint_tun_missing"
  elif [ "$TUN_ON" -eq 1 ]; then
    [ "$AGENT_MODE" -eq 1 ] && HINT_KEY="hint_agent_tun" || HINT_KEY="hint_tun"
  else
    [ "$AGENT_MODE" -eq 1 ] && HINT_KEY="hint_agent_no_proxy" || HINT_KEY="hint_no_proxy"
  fi
elif [ "$SCORE_CAP_REASON" = "unverified" ] && [ "$NO_NET_PROBE" -eq 0 ] && [ -z "$VISIBLE_MISSING" ]; then
  if [ "$ONLY_LOCAL_GW_UPSTREAM" -eq 1 ]; then
    if [ "$MODE" = proxy ] || [ "$MODE" = tun ]; then
      [ "$AGENT_MODE" -eq 1 ] && HINT_KEY="cap_unverified_agent_proxy_upstream" || HINT_KEY="cap_unverified_proxy_upstream"
    else
      HINT_KEY="cap_unverified_upstream"
    fi
  elif [ "$MODE" = proxy ] || [ "$MODE" = tun ]; then
    [ "$AGENT_MODE" -eq 1 ] && HINT_KEY="cap_unverified_agent_proxy" || HINT_KEY="cap_unverified_proxy"
  else
    HINT_KEY="cap_unverified_generic"
  fi
elif [ "$ONLY_LOCAL_GW_UPSTREAM" -eq 1 ] && [ "$NO_NET_PROBE" -eq 0 ] && [ "$GRADE" != "high_risk" ]; then
  DIM_UPSTREAM_NOTE=1
fi

SORTED_FINDINGS=""
ACTIONABLE_FINDINGS=""
ADVISORY_FINDINGS=""
if [ -n "$FINDINGS_RAW" ]; then
  SORTED_FINDINGS="$(printf '%s\n' "$FINDINGS_RAW" | LC_ALL=C awk -F'\037' '
    NF > 0 {
      rank = ($2 == "fail" ? 0 : ($2 == "warn" ? 1 : ($2 == "info" ? 2 : 3)))
      pts = ($3 + 0)
      printf "%d\t%04d\t%06d\t%s\n", rank, 9999 - pts, NR, $0
    }
  ' | LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k2,2n -k3,3n | cut -f4-)"
  ACTIONABLE_FINDINGS="$(printf '%s\n' "$SORTED_FINDINGS" | LC_ALL=C awk -F'\037' 'NF > 0 && (($3 + 0) > 0 || $2 == "fail") { print }')"
  ADVISORY_FINDINGS="$(printf '%s\n' "$SORTED_FINDINGS" | LC_ALL=C awk -F'\037' 'BEGIN { OFS = "\037" } NF > 0 && !(($3 + 0) > 0 || $2 == "fail") { $2 = "info"; print }')"
fi

clear_progress

# Feed structured lines to reusable 74-column CJK-accurate Unicode box renderer
{
  printf 'HEADER%s%s%sv%s\n' "$US_SEP" "$T_TITLE" "$US_SEP" "$VERSION"
  printf 'DIM%s%s\n' "$US_SEP" "$T_SUBTITLE"
  printf 'SEP\n'
  SCORE_DISP="$SCORE"
  [ "$SCORED" -eq 0 ] && SCORE_DISP="--"
  printf 'SCORE%s%s%s%s%s%s%s%s\n' "$US_SEP" "$T_SCORE_LABEL" "$US_SEP" "$SCORE_DISP" "$US_SEP" "$DISPLAY_GRADE" "$US_SEP" "$T_GRADE"
  [ -n "$VERDICT_TXT" ] && printf 'VERDICT%s%s%s%s\n' "$US_SEP" "$VERDICT_ST" "$US_SEP" "$VERDICT_TXT"
  printf 'META%s%s: %s\n' "$US_SEP" "$L_ACTIVE" "$V_ACTIVE"
  printf 'DIM%s%s\n' "$US_SEP" "$V_PROXY_LINE"
  [ -n "$HINT_KEY" ] && printf 'WRAP_CYAN%s%s\n' "$US_SEP" "$(coverage_label "$HINT_KEY")"
  [ "$DIM_UPSTREAM_NOTE" -eq 1 ] && printf 'WRAP_DIM%s%s: %s\n' "$US_SEP" "$(coverage_label missing)" "$(coverage_label upstream)"
  if [ -n "$VISIBLE_MISSING" ]; then
    if [ "$NO_NET_PROBE" -eq 1 ]; then
      if [ "$UNSCORED" -ne 1 ]; then
        no_net_base="$(coverage_label unscored)"
        [ "$OFFLINE_MODE" -eq 1 ] && no_net_base="$(coverage_label offline)"
        if [ -n "$LOCAL_MISSING_LABELS" ]; then
          printf 'WARN_WRAP%s%s\n' "$US_SEP" "${no_net_base} · $(coverage_label missing): ${LOCAL_MISSING_LABELS}"
        else
          printf 'WARN_WRAP%s%s\n' "$US_SEP" "$no_net_base"
        fi
      elif [ -n "$LOCAL_MISSING_LABELS" ]; then
        printf 'WRAP_DIM%s%s\n' "$US_SEP" "$(coverage_label missing): ${LOCAL_MISSING_LABELS}"
      fi
    elif [ "$GRADE" != "low_risk" ]; then
      if [ -n "$MISSING_LABELS" ]; then
        printf 'WARN_WRAP%s%s\n' "$US_SEP" "$(coverage_label incomplete) · $(coverage_label missing): ${MISSING_LABELS}"
      else
        printf 'WARN_WRAP%s%s\n' "$US_SEP" "$(coverage_label incomplete)"
      fi
    elif [ -n "$MISSING_LABELS" ]; then
      printf 'WRAP_DIM%s%s\n' "$US_SEP" "$(coverage_label missing): ${MISSING_LABELS}"
    fi
  fi
  printf 'SEP\n'
  printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_CHECKS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$EGRESS_STATUS" "$US_SEP" "$L_EGRESS" "$US_SEP" "$V_EGRESS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$IPV6_DISPLAY_STATUS" "$US_SEP" "$L_IPV6" "$US_SEP" "$V_IPV6"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$EFF_PROXY_STATUS" "$US_SEP" "$L_PROXY" "$US_SEP" "$V_PROXY"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$DNS_STATUS" "$US_SEP" "$L_DNS" "$US_SEP" "$V_DNS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$ENV_DISPLAY_STATUS" "$US_SEP" "$L_ENV" "$US_SEP" "$V_ENV"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$RESIDUE_DISPLAY_STATUS" "$US_SEP" "$L_RESIDUE" "$US_SEP" "$V_RESIDUE"
  if [ -n "$ACTIONABLE_FINDINGS" ] || [ -n "$ADVISORY_FINDINGS" ]; then
    printf 'SEP\n'
    if [ -n "$ACTIONABLE_FINDINGS" ]; then
      printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_ACTIONABLE"
      while IFS= read -r row; do
        [ -z "$row" ] && continue
        printf 'FINDING%s%s\n' "$US_SEP" "$row"
      done <<EOF_FINDINGS_ACT
$ACTIONABLE_FINDINGS
EOF_FINDINGS_ACT
    fi
    if [ -n "$ACTIONABLE_FINDINGS" ] && [ -n "$ADVISORY_FINDINGS" ]; then
      printf 'BLANK\n'
    fi
    if [ -n "$ADVISORY_FINDINGS" ]; then
      printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_ADVISORY"
      while IFS= read -r row; do
        [ -z "$row" ] && continue
        printf 'FINDING%s%s\n' "$US_SEP" "$row"
      done <<EOF_FINDINGS_ADV
$ADVISORY_FINDINGS
EOF_FINDINGS_ADV
    fi
  fi
  if [ "$TZ_MISMATCH" -eq 1 ] || [ "$HAS_FAIL" -eq 1 ]; then
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_MYTH"
    printf 'WRAP_DIM%s%s\n' "$US_SEP" "$T_ANTI_MYTH"
  fi
  printf 'SEP\n'
  printf 'DIM%s%s\n' "$US_SEP" "$T_FOOTER"
} | render_box_stream

if [ "$STRICT_MODE" -eq 1 ] && { [ -n "$MISSING" ] || [ "$GRADE" = "high_risk" ] || [ "$HAS_FAIL" -eq 1 ]; }; then
  exit 1
fi
exit 0
