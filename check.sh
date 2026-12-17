#!/usr/bin/env bash
# claude-env-check v0.1.0 - Zero-dependency, read-only Claude network & environment check
# Compatible with macOS /bin/bash 3.2+ and Linux Bash.
# Privacy guarantee: 100% read-only; never reads ~/.claude.json, credentials, cookies, tokens, or API keys.

set -u

VERSION="0.2.0"
LANG_MODE="zh"
JSON_MODE=0
NO_COLOR_MODE=0
MASK_IP_MODE=1
OFFLINE_MODE=0
STRICT_MODE=0
TIMEOUT_MS=5000

if [ -n "${NO_COLOR:-}" ]; then
  NO_COLOR_MODE=1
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
  --show-ip        Show full unmasked IP addresses (IPs are masked by default)
  --mask-ip        Mask IP addresses (default behavior, kept for compatibility)
  --offline        Run local-only checks without external network requests
  --strict         Exit with code 1 if high_risk or any check fails
  --timeout <ms>   Probe timeout in milliseconds (default: 5000)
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
  --show-ip        显示完整公网 IP 明文（默认已自动遮罩）
  --mask-ip        对输出中的 IP 进行部分遮罩（默认已开启）
  --offline        离线模式（仅检查本地代理配置与环境变量，不联网）
  --strict         存在高危项或评分处于高风险区间时返回退出码 1
  --timeout <ms>   单次探测超时毫秒数（默认: 5000）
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
    --show-ip|--full-ip) MASK_IP_MODE=0 ;;
    --offline) OFFLINE_MODE=1 ;;
    --strict) STRICT_MODE=1 ;;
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
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -v|--version)
      echo "$VERSION"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
  shift
done

TIMEOUT_SEC=$(LC_ALL=C awk "BEGIN { printf \"%.2f\", $TIMEOUT_MS / 1000 }")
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
  local raw="$1"
  if [ -z "$raw" ]; then
    printf ''
    return
  fi
  printf '%s' "$raw" | sed -E 's#^([a-zA-Z][a-zA-Z0-9+.-]*://)?[^/@[:space:]]+@#\1***@#'
}

redact_base_url() {
  local raw="$1"
  if [ -z "$raw" ]; then
    printf ''
    return
  fi
  printf '%s' "$raw" | sed -E 's#^([a-zA-Z][a-zA-Z0-9+.-]*://)?([^/@[:space:]]+@)?([^/?#]+).*#\1\3#'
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
                if (esc == "n") val = val "\n"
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

classify_asn() {
  local raw_asn="$1"
  local org="$2"
  local isp="$3"
  local asn_num=""
  asn_num="$(printf '%s' "$raw_asn" | sed -E 's/^[Aa][Ss]//; s/[^0-9].*$//')"
  local label_lc
  label_lc="$(to_lower "$org $isp")"

  if printf '%s' "$label_lc" | grep -Eq '(^|[^a-z])(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|cloudflare warp|tailscale|hide\.me|ipvanish|warp)([^a-z]|$)'; then
    printf 'vpn'
    return
  fi

  case "$asn_num" in
    136787|209103|39351|206092|40021) printf 'vpn'; return ;;
    7922|7018|701|20115|22773|4713|2516|17676|7473|4657|2856|5089|3320|3215|1221|812|577|852|3462|4766|9318|4134|4837|9808|133357|33659)
      printf 'residential'; return ;;
    16509|14618|15169|396982|8075|14061|20473|63949|24940|16276|31898|45102|132203|136907|9009|212238|60068|25820|906|54574|60781|28753|51167|12876|36352|13335|209242|46562|53667|398101|174|3223|49505|49981|62240|54600|21859|40676|46844|35916|63473|917|3214|138997|397373|398493|141039)
      printf 'datacenter'; return ;;
  esac

  if printf '%s' "$label_lc" | grep -Eq '(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|hosting|cloud|datacenter|data center|vps|colocation|dedicated server)'; then
    printf 'datacenter'
    return
  fi

  if printf '%s' "$label_lc" | grep -Eq '(residential|broadband|fiber|fibre|cable|telecom|telecommunications|communications|wireless|mobile|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile)'; then
    printf 'residential'
    return
  fi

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
    clean="$(printf '%s' "$tok" | sed -E 's/^\.//; s/:[0-9]+$//')"
    case "$clean" in
      claude.ai|*.claude.ai|api.anthropic.com|anthropic.com|*.anthropic.com)
        NO_PROXY_BYPASSED=1
        NO_PROXY_MATCHED="${NO_PROXY_MATCHED:+$NO_PROXY_MATCHED, }$tok"
        ;;
    esac
  done
  IFS="$old_ifs"
}

# --- 1. Detect System & Terminal Proxy ---

SYS_PROXY_ENABLED=0
SYS_PROXY_URL=""
SYS_PROXY_PAC=0

if [ "$PLATFORM" = "darwin" ] && command -v scutil >/dev/null 2>&1; then
  SCUTIL_OUT="$(scutil --proxy 2>/dev/null || true)"
  HTTP_EN="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPEnable\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  HTTP_HOST="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPProxy\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  HTTP_PORT="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPPort\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  HTTPS_EN="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPSEnable\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  HTTPS_HOST="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPSProxy\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  HTTPS_PORT="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*HTTPSPort\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  SOCKS_EN="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*SOCKSEnable\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  SOCKS_HOST="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*SOCKSProxy\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  SOCKS_PORT="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*SOCKSPort\s*:/ {print $2; exit}' | tr -d '[:space:]')"
  PAC_EN="$(printf '%s\n' "$SCUTIL_OUT" | awk -F': ' '/^\s*ProxyAutoConfigEnable\s*:/ {print $2; exit}' | tr -d '[:space:]')"

  if [ "$HTTPS_EN" = "1" ] && [ -n "$HTTPS_HOST" ] && [ -n "$HTTPS_PORT" ]; then
    SYS_PROXY_URL="http://${HTTPS_HOST}:${HTTPS_PORT}"
  elif [ "$HTTP_EN" = "1" ] && [ -n "$HTTP_HOST" ] && [ -n "$HTTP_PORT" ]; then
    SYS_PROXY_URL="http://${HTTP_HOST}:${HTTP_PORT}"
  elif [ "$SOCKS_EN" = "1" ] && [ -n "$SOCKS_HOST" ] && [ -n "$SOCKS_PORT" ]; then
    SYS_PROXY_URL="socks5://${SOCKS_HOST}:${SOCKS_PORT}"
  fi
  if [ "$PAC_EN" = "1" ]; then
    SYS_PROXY_PAC=1
  fi
  if [ -n "$SYS_PROXY_URL" ] || [ "$SYS_PROXY_PAC" -eq 1 ]; then
    SYS_PROXY_ENABLED=1
  fi
elif [ "$PLATFORM" = "linux" ] && command -v gsettings >/dev/null 2>&1; then
  GMODE="$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'[:space:]" || true)"
  if [ "$GMODE" = "manual" ] || [ "$GMODE" = "auto" ]; then
    G_HTTPS_H="$(gsettings get org.gnome.system.proxy.https host 2>/dev/null | tr -d "'[:space:]" || true)"
    G_HTTPS_P="$(gsettings get org.gnome.system.proxy.https port 2>/dev/null | tr -d "'[:space:]" || true)"
    G_HTTP_H="$(gsettings get org.gnome.system.proxy.http host 2>/dev/null | tr -d "'[:space:]" || true)"
    G_HTTP_P="$(gsettings get org.gnome.system.proxy.http port 2>/dev/null | tr -d "'[:space:]" || true)"
    G_SOCKS_H="$(gsettings get org.gnome.system.proxy.socks host 2>/dev/null | tr -d "'[:space:]" || true)"
    G_SOCKS_P="$(gsettings get org.gnome.system.proxy.socks port 2>/dev/null | tr -d "'[:space:]" || true)"
    if [ -n "$G_HTTPS_H" ] && [ "${G_HTTPS_P:-0}" -gt 0 ] 2>/dev/null; then
      SYS_PROXY_URL="http://${G_HTTPS_H}:${G_HTTPS_P}"
    elif [ -n "$G_HTTP_H" ] && [ "${G_HTTP_P:-0}" -gt 0 ] 2>/dev/null; then
      SYS_PROXY_URL="http://${G_HTTP_H}:${G_HTTP_P}"
    elif [ -n "$G_SOCKS_H" ] && [ "${G_SOCKS_P:-0}" -gt 0 ] 2>/dev/null; then
      SYS_PROXY_URL="socks5://${G_SOCKS_H}:${G_SOCKS_P}"
    fi
    [ "$GMODE" = "auto" ] && SYS_PROXY_PAC=1
    if [ -n "$SYS_PROXY_URL" ] || [ "$SYS_PROXY_PAC" -eq 1 ]; then
      SYS_PROXY_ENABLED=1
    fi
  fi
fi

ENV_HTTPS_PROXY="${HTTPS_PROXY:-${https_proxy:-}}"
ENV_HTTP_PROXY="${HTTP_PROXY:-${http_proxy:-}}"
ENV_ALL_PROXY="${ALL_PROXY:-${all_proxy:-}}"
ENV_NO_PROXY="${NO_PROXY:-${no_proxy:-}}"
ENV_RAW_PRIMARY="${ENV_HTTPS_PROXY:-${ENV_ALL_PROXY:-${ENV_HTTP_PROXY:-}}}"
ENV_PROXY_ENABLED=0
[ -n "$ENV_RAW_PRIMARY" ] && ENV_PROXY_ENABLED=1

ENV_PRIMARY_SAFE="$(redact_proxy_url "$ENV_RAW_PRIMARY")"
SYS_URL_SAFE="$(redact_proxy_url "$SYS_PROXY_URL")"

check_no_proxy_risk "$ENV_NO_PROXY"

# --- 2. Egress IPv4 Probes (claude.ai trace primary + IP enrichment + fallback) ---

enrich_ip_meta() {
  local target_ip="$1"
  local proxy_arg="$2"
  local e_body=""
  if [ -n "$proxy_arg" ]; then
    e_body="$(curl -fsS --max-time 4 -x "$proxy_arg" "https://ipwho.is/${target_ip}" 2>/dev/null || true)"
  else
    e_body="$(curl -4 --noproxy '*' -fsS --max-time 4 "https://ipwho.is/${target_ip}" 2>/dev/null || true)"
  fi
  if [ -n "$e_body" ] && [ "$(json_get_path "$e_body" "success")" != "false" ] && [ -n "$(json_get_path "$e_body" "ip")" ]; then
    local asn_raw
    asn_raw="$(json_get_path "$e_body" "connection.asn")"
    [ -n "$asn_raw" ] && RES_ASN="AS$asn_raw"
    RES_ORG="$(json_get_path "$e_body" "connection.org")"
    RES_ISP="$(json_get_path "$e_body" "connection.isp")"
    RES_TZ="$(json_get_path "$e_body" "timezone.id")"
    [ -z "$RES_CC" ] && RES_CC="$(to_upper "$(json_get_path "$e_body" "country_code")")"
    return 0
  fi

  if [ -n "$proxy_arg" ]; then
    e_body="$(curl -fsS --max-time 4 -x "$proxy_arg" "https://ipinfo.io/${target_ip}/json" 2>/dev/null || true)"
  else
    e_body="$(curl -4 --noproxy '*' -fsS --max-time 4 "https://ipinfo.io/${target_ip}/json" 2>/dev/null || true)"
  fi
  if [ -n "$e_body" ] && [ -n "$(json_get_path "$e_body" "ip")" ]; then
    local org_full
    org_full="$(json_get_path "$e_body" "org")"
    RES_ASN="$(printf '%s' "$org_full" | sed -nE 's/^([Aa][Ss][0-9]+)[[:space:]]*.*$/\1/p' | tr '[:lower:]' '[:upper:]')"
    RES_ORG="$(printf '%s' "$org_full" | sed -E 's/^[Aa][Ss][0-9]+[[:space:]]*//')"
    [ -z "$RES_ORG" ] && RES_ORG="$org_full"
    RES_TZ="$(json_get_path "$e_body" "timezone")"
    [ -z "$RES_CC" ] && RES_CC="$(to_upper "$(json_get_path "$e_body" "country")")"
    return 0
  fi
  return 1
}

probe_egress_v4() {
  local proxy_arg="$1"
  RES_OK=0
  RES_IP=""
  RES_CC=""
  RES_COLO=""
  RES_WARP=""
  RES_ASN=""
  RES_ORG=""
  RES_ISP=""
  RES_TZ=""
  RES_REGION_STATUS="unknown"
  RES_ASN_TYPE="unknown"

  local body=""
  # 0) Primary: claude.ai/cdn-cgi/trace (true Anthropic-facing exit under rule mode)
  if [ -n "$proxy_arg" ]; then
    body="$(curl -fsS --max-time "$TIMEOUT_SEC" -x "$proxy_arg" "https://claude.ai/cdn-cgi/trace" 2>/dev/null || true)"
  else
    body="$(curl -4 --noproxy '*' -fsS --max-time "$TIMEOUT_SEC" "https://claude.ai/cdn-cgi/trace" 2>/dev/null || true)"
  fi
  if [ -n "$body" ]; then
    RES_IP="$(printf '%s\n' "$body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
    if [ -n "$RES_IP" ]; then
      RES_OK=1
      RES_CC="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
      RES_COLO="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="colo" {print $2; exit}' | tr -d '\r')")"
      RES_WARP="$(to_lower "$(printf '%s\n' "$body" | awk -F= '$1=="warp" {print $2; exit}' | tr -d '\r')")"
      enrich_ip_meta "$RES_IP" "$proxy_arg" || true
    fi
  fi

  # 1) ipwho.is fallback
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$proxy_arg" ]; then
      body="$(curl -fsS --max-time "$TIMEOUT_SEC" -x "$proxy_arg" "https://ipwho.is/" 2>/dev/null || true)"
    else
      body="$(curl -4 --noproxy '*' -fsS --max-time "$TIMEOUT_SEC" "https://ipwho.is/" 2>/dev/null || true)"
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
        RES_TZ="$(json_get_path "$body" "timezone.id")"
      fi
    fi
  fi

  # 2) ipinfo.io
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$proxy_arg" ]; then
      body="$(curl -fsS --max-time "$TIMEOUT_SEC" -x "$proxy_arg" "https://ipinfo.io/json" 2>/dev/null || true)"
    else
      body="$(curl -4 --noproxy '*' -fsS --max-time "$TIMEOUT_SEC" "https://ipinfo.io/json" 2>/dev/null || true)"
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
        RES_TZ="$(json_get_path "$body" "timezone")"
      fi
    fi
  fi

  # 3) ipapi.co
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$proxy_arg" ]; then
      body="$(curl -fsS --max-time "$TIMEOUT_SEC" -x "$proxy_arg" "https://ipapi.co/json/" 2>/dev/null || true)"
    else
      body="$(curl -4 --noproxy '*' -fsS --max-time "$TIMEOUT_SEC" "https://ipapi.co/json/" 2>/dev/null || true)"
    fi
    if [ -n "$body" ] && [ -z "$(json_get_path "$body" "error")" ]; then
      RES_IP="$(json_get_path "$body" "ip")"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(json_get_path "$body" "country_code")")"
        RES_ASN="$(to_upper "$(json_get_path "$body" "asn")")"
        RES_ORG="$(json_get_path "$body" "org")"
        RES_ISP="$RES_ORG"
        RES_TZ="$(json_get_path "$body" "timezone")"
      fi
    fi
  fi

  # 4) cloudflare trace
  if [ "$RES_OK" -ne 1 ]; then
    if [ -n "$proxy_arg" ]; then
      body="$(curl -fsS --max-time "$TIMEOUT_SEC" -x "$proxy_arg" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    else
      body="$(curl -4 --noproxy '*' -fsS --max-time "$TIMEOUT_SEC" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    fi
    if [ -n "$body" ]; then
      RES_IP="$(printf '%s\n' "$body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      if [ -n "$RES_IP" ]; then
        RES_OK=1
        RES_CC="$(to_upper "$(printf '%s\n' "$body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
      fi
    fi
  fi

  if [ "$RES_OK" -eq 1 ]; then
    RES_REGION_STATUS="$(classify_region "$RES_CC")"
    if [ "$RES_WARP" = "on" ] || [ "$RES_WARP" = "plus" ]; then
      RES_ASN_TYPE="vpn"
    else
      RES_ASN_TYPE="$(classify_asn "$RES_ASN" "$RES_ORG" "$RES_ISP")"
    fi
  fi
}

DIRECT_OK=0; DIRECT_IP=""; DIRECT_CC=""; DIRECT_COLO=""; DIRECT_ASN=""; DIRECT_ORG=""; DIRECT_REGION_STATUS="unknown"; DIRECT_ASN_TYPE="unknown"
ENV_OK=0; ENV_IP=""; ENV_CC=""; ENV_COLO=""; ENV_ASN=""; ENV_ORG=""; ENV_REGION_STATUS="unknown"; ENV_ASN_TYPE="unknown"
SYS_OK=0; SYS_IP=""; SYS_CC=""; SYS_COLO=""; SYS_ASN=""; SYS_ORG=""; SYS_REGION_STATUS="unknown"; SYS_ASN_TYPE="unknown"

ACTIVE_OK=0; ACTIVE_IP=""; ACTIVE_CC=""; ACTIVE_COLO=""; ACTIVE_ASN=""; ACTIVE_ORG=""; ACTIVE_REGION_STATUS="unknown"; ACTIVE_ASN_TYPE="unknown"
ACTIVE_SOURCE="offline"
ACTIVE_PROXY_URL=""
EGRESS_STATUS="info"
API_TRACE_IP=""
API_TRACE_CC=""
WEB_API_SPLIT_STATUS="pass"
WEB_API_SPLIT_CODE="aligned"

if [ "$OFFLINE_MODE" -ne 1 ]; then
  probe_egress_v4 ""
  DIRECT_OK=$RES_OK; DIRECT_IP="$RES_IP"; DIRECT_CC="$RES_CC"; DIRECT_COLO="$RES_COLO"; DIRECT_ASN="$RES_ASN"; DIRECT_ORG="$RES_ORG"; DIRECT_REGION_STATUS="$RES_REGION_STATUS"; DIRECT_ASN_TYPE="$RES_ASN_TYPE"

  if [ -n "$ENV_RAW_PRIMARY" ]; then
    probe_egress_v4 "$ENV_RAW_PRIMARY"
    ENV_OK=$RES_OK; ENV_IP="$RES_IP"; ENV_CC="$RES_CC"; ENV_COLO="$RES_COLO"; ENV_ASN="$RES_ASN"; ENV_ORG="$RES_ORG"; ENV_REGION_STATUS="$RES_REGION_STATUS"; ENV_ASN_TYPE="$RES_ASN_TYPE"
  fi

  if [ -n "$SYS_PROXY_URL" ]; then
    if [ "$SYS_PROXY_URL" = "$ENV_RAW_PRIMARY" ]; then
      SYS_OK=$ENV_OK; SYS_IP="$ENV_IP"; SYS_CC="$ENV_CC"; SYS_COLO="$ENV_COLO"; SYS_ASN="$ENV_ASN"; SYS_ORG="$ENV_ORG"; SYS_REGION_STATUS="$ENV_REGION_STATUS"; SYS_ASN_TYPE="$ENV_ASN_TYPE"
    else
      probe_egress_v4 "$SYS_PROXY_URL"
      SYS_OK=$RES_OK; SYS_IP="$RES_IP"; SYS_CC="$RES_CC"; SYS_COLO="$RES_COLO"; SYS_ASN="$RES_ASN"; SYS_ORG="$RES_ORG"; SYS_REGION_STATUS="$RES_REGION_STATUS"; SYS_ASN_TYPE="$RES_ASN_TYPE"
    fi
  fi

  if [ -n "$ENV_RAW_PRIMARY" ] && [ "$ENV_OK" -eq 1 ]; then
    ACTIVE_SOURCE="env_proxy"; ACTIVE_PROXY_URL="$ENV_RAW_PRIMARY"
    ACTIVE_OK=$ENV_OK; ACTIVE_IP="$ENV_IP"; ACTIVE_CC="$ENV_CC"; ACTIVE_COLO="$ENV_COLO"; ACTIVE_ASN="$ENV_ASN"; ACTIVE_ORG="$ENV_ORG"; ACTIVE_REGION_STATUS="$ENV_REGION_STATUS"; ACTIVE_ASN_TYPE="$ENV_ASN_TYPE"
  elif [ -n "$SYS_PROXY_URL" ] && [ "$SYS_OK" -eq 1 ]; then
    ACTIVE_SOURCE="system_proxy"; ACTIVE_PROXY_URL="$SYS_PROXY_URL"
    ACTIVE_OK=$SYS_OK; ACTIVE_IP="$SYS_IP"; ACTIVE_CC="$SYS_CC"; ACTIVE_COLO="$SYS_COLO"; ACTIVE_ASN="$SYS_ASN"; ACTIVE_ORG="$SYS_ORG"; ACTIVE_REGION_STATUS="$SYS_REGION_STATUS"; ACTIVE_ASN_TYPE="$SYS_ASN_TYPE"
  elif [ -n "$ENV_RAW_PRIMARY" ]; then
    ACTIVE_SOURCE="env_proxy"; ACTIVE_PROXY_URL="$ENV_RAW_PRIMARY"
    ACTIVE_OK=$ENV_OK
  elif [ -n "$SYS_PROXY_URL" ]; then
    ACTIVE_SOURCE="system_proxy"; ACTIVE_PROXY_URL="$SYS_PROXY_URL"
    ACTIVE_OK=$SYS_OK
  else
    ACTIVE_SOURCE="direct"; ACTIVE_PROXY_URL=""
    ACTIVE_OK=$DIRECT_OK; ACTIVE_IP="$DIRECT_IP"; ACTIVE_CC="$DIRECT_CC"; ACTIVE_COLO="$DIRECT_COLO"; ACTIVE_ASN="$DIRECT_ASN"; ACTIVE_ORG="$DIRECT_ORG"; ACTIVE_REGION_STATUS="$DIRECT_REGION_STATUS"; ACTIVE_ASN_TYPE="$DIRECT_ASN_TYPE"
  fi

  # Probe api.anthropic.com/cdn-cgi/trace to catch Web vs API split under rule-based proxies
  if [ "$ACTIVE_OK" -eq 1 ]; then
    if [ -n "$ACTIVE_PROXY_URL" ]; then
      api_body="$(curl -fsS --max-time 4 -x "$ACTIVE_PROXY_URL" "https://api.anthropic.com/cdn-cgi/trace" 2>/dev/null || true)"
    else
      api_body="$(curl -4 --noproxy '*' -fsS --max-time 4 "https://api.anthropic.com/cdn-cgi/trace" 2>/dev/null || true)"
    fi
    if [ -n "$api_body" ]; then
      API_TRACE_IP="$(printf '%s\n' "$api_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      API_TRACE_CC="$(to_upper "$(printf '%s\n' "$api_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
      if [ -n "$ACTIVE_CC" ] && [ -n "$API_TRACE_CC" ] && [ "$ACTIVE_CC" != "$API_TRACE_CC" ]; then
        WEB_API_SPLIT_STATUS="fail"
        WEB_API_SPLIT_CODE="region_split"
      elif [ -n "$ACTIVE_IP" ] && [ -n "$API_TRACE_IP" ] && [ "$ACTIVE_IP" != "$API_TRACE_IP" ]; then
        WEB_API_SPLIT_STATUS="warn"
        WEB_API_SPLIT_CODE="ip_split"
      fi
    fi
  fi

  if [ "$ACTIVE_OK" -ne 1 ]; then
    EGRESS_STATUS="warn"
  elif [ "$ACTIVE_REGION_STATUS" = "unsupported" ] || [ "$WEB_API_SPLIT_STATUS" = "fail" ]; then
    EGRESS_STATUS="fail"
  elif [ "$ACTIVE_REGION_STATUS" = "unknown" ] || [ "$ACTIVE_ASN_TYPE" = "datacenter" ] || [ "$ACTIVE_ASN_TYPE" = "vpn" ] || [ "$WEB_API_SPLIT_STATUS" = "warn" ]; then
    EGRESS_STATUS="warn"
  else
    EGRESS_STATUS="pass"
  fi
fi

# --- 3. Evaluate Proxy Split ---

PROXY_STATUS="pass"
PROXY_CODE="direct_or_tun"

if [ "$NO_PROXY_BYPASSED" -eq 1 ] && [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  PROXY_STATUS="fail"
  PROXY_CODE="no_proxy_bypass"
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

IPV6_STATUS="info"
IPV6_CODE="offline"
IPV6_REACHABLE=0
IPV6_IP=""
IPV6_CC=""

if [ "$OFFLINE_MODE" -ne 1 ]; then
  v6_body="$(curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://claude.ai/cdn-cgi/trace" 2>/dev/null || true)"
  if [ -n "$v6_body" ]; then
    v6_ip="$(printf '%s\n' "$v6_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
    case "$v6_ip" in
      *:*)
        IPV6_REACHABLE=1
        IPV6_IP="$v6_ip"
        IPV6_CC="$(to_upper "$(printf '%s\n' "$v6_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
        ;;
    esac
  fi

  if [ "$IPV6_REACHABLE" -ne 1 ]; then
    v6_body="$(curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://api6.ip.sb/geoip" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(json_get_path "$v6_body" "ip")"
      case "$v6_ip" in
        *:*)
          IPV6_REACHABLE=1
          IPV6_IP="$v6_ip"
          IPV6_CC="$(to_upper "$(json_get_path "$v6_body" "country_code")")"
          ;;
      esac
    fi
  fi

  if [ "$IPV6_REACHABLE" -ne 1 ]; then
    v6_body="$(curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(printf '%s\n' "$v6_body" | awk -F= '$1=="ip" {print $2; exit}' | tr -d '\r')"
      case "$v6_ip" in
        *:*)
          IPV6_REACHABLE=1
          IPV6_IP="$v6_ip"
          IPV6_CC="$(to_upper "$(printf '%s\n' "$v6_body" | awk -F= '$1=="loc" {print $2; exit}' | tr -d '\r')")"
          ;;
      esac
    fi
  fi

  if [ "$IPV6_REACHABLE" -ne 1 ]; then
    v6_body="$(curl -6 --noproxy '*' -fsS --max-time "$IPV6_TIMEOUT_SEC" "https://api6.ipify.org?format=json" 2>/dev/null || true)"
    if [ -n "$v6_body" ]; then
      v6_ip="$(json_get_path "$v6_body" "ip")"
      case "$v6_ip" in
        *:*)
          IPV6_REACHABLE=1
          IPV6_IP="$v6_ip"
          IPV6_CC=""
          ;;
      esac
    fi
  fi

  if [ "$IPV6_REACHABLE" -ne 1 ]; then
    IPV6_STATUS="pass"
    IPV6_CODE="ipv6_unreachable"
  else
    v6_reg="$(classify_region "$IPV6_CC")"
    if [ "$v6_reg" = "unsupported" ]; then
      IPV6_STATUS="fail"
      IPV6_CODE="ipv6_unsupported_leak"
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
DNS_HAS_TLS_ERR=0
DNS_UNREACHABLE_HOSTS=""
DNS_MAX_RTT=0
CLAUDE_AI_SUMMARY=""
API_ANTHROPIC_SUMMARY=""

probe_endpoint() {
  local host="$1"
  local short_name="$2"
  local ips
  ips="$(resolve_host_ips "$host" || true)"
  local hijack=0
  local fake=0
  for ip in $ips; do
    local cls
    cls="$(classify_resolved_ip "$ip")"
    if [ "$cls" = "loopback" ] || [ "$cls" = "unspecified" ] || [ "$cls" = "private" ]; then
      hijack=1
    elif [ "$cls" = "fake_ip" ]; then
      fake=1
    fi
  done

  [ "$hijack" -eq 1 ] && DNS_HAS_HIJACK=1
  [ "$fake" -eq 1 ] && DNS_HAS_FAKE_IP=1

  local curl_out=""
  local curl_rc=0
  if [ -n "$ACTIVE_PROXY_URL" ]; then
    curl_out="$(curl -sS -I --max-time "$TIMEOUT_SEC" -x "$ACTIVE_PROXY_URL" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
  else
    curl_out="$(curl -sS -I --noproxy '*' --max-time "$TIMEOUT_SEC" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
  fi

  local code="000"
  local rtt_ms="0"
  if [ "$curl_rc" -eq 0 ]; then
    code="$(printf '%s' "$curl_out" | awk '{print $1}')"
    rtt_ms="$(printf '%s' "$curl_out" | awk '{printf "%d", $2 * 1000}')"
    if [ "$code" = "405" ]; then
      if [ -n "$ACTIVE_PROXY_URL" ]; then
        curl_out="$(curl -sS --max-time "$TIMEOUT_SEC" -x "$ACTIVE_PROXY_URL" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
      else
        curl_out="$(curl -sS --noproxy '*' --max-time "$TIMEOUT_SEC" -o /dev/null -w "%{http_code} %{time_total}" "https://${host}/" 2>&1)" || curl_rc=$?
      fi
      if [ "$curl_rc" -eq 0 ]; then
        code="$(printf '%s' "$curl_out" | awk '{print $1}')"
        rtt_ms="$(printf '%s' "$curl_out" | awk '{printf "%d", $2 * 1000}')"
      fi
    fi
  fi

  local ep_summary=""
  if [ "$hijack" -eq 1 ]; then
    ep_summary="${short_name}:hijack"
  elif [ "$curl_rc" -eq 35 ] || [ "$curl_rc" -eq 51 ] || [ "$curl_rc" -eq 60 ] || [ "$curl_rc" -eq 77 ]; then
    DNS_HAS_TLS_ERR=1
    ep_summary="${short_name}:tls_err"
  elif [ "$curl_rc" -ne 0 ] || [ "$code" = "000" ] || [ "$code" = "451" ]; then
    DNS_UNREACHABLE_HOSTS="${DNS_UNREACHABLE_HOSTS:+$DNS_UNREACHABLE_HOSTS, }${host}"
    ep_summary="${short_name}:err"
  else
    ep_summary="${short_name}:${rtt_ms}ms"
    if [ "$rtt_ms" -gt "$DNS_MAX_RTT" ]; then
      DNS_MAX_RTT="$rtt_ms"
    fi
  fi

  if [ "$short_name" = "claude.ai" ]; then
    CLAUDE_AI_SUMMARY="$ep_summary"
  else
    API_ANTHROPIC_SUMMARY="$ep_summary"
  fi
}

if [ "$OFFLINE_MODE" -ne 1 ]; then
  probe_endpoint "claude.ai" "claude.ai"
  probe_endpoint "api.anthropic.com" "api"

  if [ "$DNS_HAS_HIJACK" -eq 1 ] || [ "$DNS_HAS_TLS_ERR" -eq 1 ] || [ -n "$DNS_UNREACHABLE_HOSTS" ]; then
    DNS_STATUS="fail"
  elif [ "$DNS_MAX_RTT" -gt 2000 ]; then
    DNS_STATUS="warn"
  else
    DNS_STATUS="pass"
  fi

  if [ "$ACTIVE_SOURCE" = "direct" ] && [ "$DNS_HAS_FAKE_IP" -eq 1 ]; then
    ACTIVE_SOURCE="tun_proxy"
  fi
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
    America/Toronto|America/Vancouver) printf 'CA' ;;
    America/*|EST|EDT|PST|PDT|CST6CDT) printf 'US' ;;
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
  host="$(printf '%s' "$u" | sed -E 's#^[a-zA-Z][a-zA-Z0-9+.-]*://##; s#^\[([^]]+)\].*#\1#; s#[:/?#].*$##' | tr '[:upper:]' '[:lower:]')"
  case "$host" in
    api.anthropic.com) printf 'official' ;;
    127.0.0.1|localhost|::1|0.0.0.0) printf 'local_gateway' ;;
    *) printf 'remote_gateway' ;;
  esac
}

ENV_BASE_URL="$(redact_base_url "${ANTHROPIC_BASE_URL:-}")"
SETTINGS_BASE_URL=""
SETTINGS_PROXY=""
SETTINGS_NO_PROXY=""
SETTINGS_PATH="${HOME}/.claude/settings.json"

# Allowlist-only read of non-secret network fields from ~/.claude/settings.json
if [ -f "$SETTINGS_PATH" ]; then
  SETTINGS_RAW="$(cat "$SETTINGS_PATH" 2>/dev/null || true)"
  if [ -n "$SETTINGS_RAW" ]; then
    RAW_S_BASE="$(json_get_path "$SETTINGS_RAW" "env.ANTHROPIC_BASE_URL")"
    [ -n "$RAW_S_BASE" ] && SETTINGS_BASE_URL="$(redact_base_url "$RAW_S_BASE")"

    RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.HTTPS_PROXY")"
    [ -z "$RAW_S_PROXY" ] && RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.https_proxy")"
    [ -z "$RAW_S_PROXY" ] && RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.HTTP_PROXY")"
    [ -z "$RAW_S_PROXY" ] && RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.http_proxy")"
    [ -z "$RAW_S_PROXY" ] && RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.ALL_PROXY")"
    [ -z "$RAW_S_PROXY" ] && RAW_S_PROXY="$(json_get_path "$SETTINGS_RAW" "env.all_proxy")"
    [ -n "$RAW_S_PROXY" ] && SETTINGS_PROXY="$(redact_proxy_url "$RAW_S_PROXY")"

    SETTINGS_NO_PROXY="$(json_get_path "$SETTINGS_RAW" "env.NO_PROXY")"
    [ -z "$SETTINGS_NO_PROXY" ] && SETTINGS_NO_PROXY="$(json_get_path "$SETTINGS_RAW" "env.no_proxy")"
  fi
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
if [ -n "$SETTINGS_PROXY" ] && [ -n "$ENV_PRIMARY_SAFE" ] && [ "$SETTINGS_PROXY" != "$ENV_PRIMARY_SAFE" ]; then
  SETTINGS_PROXY_CONFLICT=1
fi

ACTIVE_BASE_URL="${SETTINGS_BASE_URL:-$ENV_BASE_URL}"
BASE_URL_SOURCE=""
if [ -n "$SETTINGS_BASE_URL" ]; then
  BASE_URL_SOURCE="~/.claude/settings.json"
elif [ -n "$ENV_BASE_URL" ]; then
  BASE_URL_SOURCE="env"
fi
BASE_URL_KIND="$(classify_base_url "$ACTIVE_BASE_URL")"

ENV_STATUS="pass"
if [ "$SETTINGS_NO_PROXY_BYPASS" -eq 1 ] || [ "$SETTINGS_PROXY_CONFLICT" -eq 1 ]; then
  ENV_STATUS="warn"
elif [ "$TZ_MISMATCH" -eq 1 ] || { [ -n "$BASE_URL_KIND" ] && [ "$BASE_URL_KIND" != "official" ]; }; then
  ENV_STATUS="info"
fi

# --- 7. Scoring & Findings Accumulation ---

SCORE=100
HAS_FAIL=0
HAS_WARN_OR_FAIL=0
FINDINGS_RAW=""

US_SEP="$(printf '\037')"

add_finding() {
  local id="$1"
  local sev="$2"
  local pts="$3"
  local title="$4"
  local detail="$5"
  local fix="$6"
  if [ "$pts" -gt 0 ]; then
    SCORE=$((SCORE - pts))
  fi
  [ "$sev" = "fail" ] && HAS_FAIL=1
  if [ "$sev" = "warn" ] || [ "$sev" = "fail" ]; then
    HAS_WARN_OR_FAIL=1
  fi
  FINDINGS_RAW="${FINDINGS_RAW}${id}${US_SEP}${sev}${US_SEP}${pts}${US_SEP}${title}${US_SEP}${detail}${US_SEP}${fix}
"
}

if [ "$OFFLINE_MODE" -ne 1 ]; then
  if [ "$ACTIVE_OK" -ne 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "egress_probe_failed" "warn" 25 \
        "Could not determine public egress IP" \
        "All public IP lookup providers failed or timed out. Verify proxy reachability or raise --timeout." \
        "--timeout 8000"
    else
      add_finding "egress_probe_failed" "warn" 25 \
        "无法探测当前出口 IP" \
        "所有公网 IP 查询源均超时或失败，请检查代理端口是否存活或放宽 --timeout。" \
        "--timeout 8000"
    fi
  else
    if [ "$ACTIVE_REGION_STATUS" = "unsupported" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_unsupported_region" "fail" 45 \
          "Egress country is unsupported by Anthropic" \
          "Active egress is in ${ACTIVE_CC:-unknown}, which triggers region blocks or account bans." \
          "Switch your proxy node to a supported country (e.g., US, JP, SG, GB)."
      else
        add_finding "egress_unsupported_region" "fail" 45 \
          "出口地区不在 Anthropic 支持列表内" \
          "当前主出口地区为 ${ACTIVE_CC:-未知}，直接访问会触发风控拦截或封号。" \
          "请将代理切换至 US / JP / SG / GB 等受支持地区节点。"
      fi
    elif [ "$ACTIVE_REGION_STATUS" = "unknown" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_unknown_region" "warn" 10 \
          "Egress country could not be verified" \
          "Reported country code \"${ACTIVE_CC:-unknown}\". Confirm node exit location manually." ""
      else
        add_finding "egress_unknown_region" "warn" 10 \
          "出口地区未能明确识别" \
          "探测到的地区代码为 ${ACTIVE_CC:-未知}，请核实节点实际落地位置。" ""
      fi
    fi

    if [ "$ACTIVE_ASN_TYPE" = "datacenter" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_datacenter_asn" "warn" 20 \
          "Exit IP belongs to a Datacenter / VPS ASN" \
          "Owner: ${ACTIVE_ASN} ${ACTIVE_ORG}. Shared cloud/VPS ranges are more likely to trigger extra verification than residential ISPs." ""
      else
        add_finding "egress_datacenter_asn" "warn" 20 \
          "当前出口为常见机房 / VPS ASN" \
          "归属 ${ACTIVE_ASN} ${ACTIVE_ORG}。机房共享 IP 易被多人共用触发频繁验证或降权，建议优先选住宅宽带或干净独享线路。" ""
      fi
    elif [ "$ACTIVE_ASN_TYPE" = "vpn" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        add_finding "egress_vpn_asn" "warn" 20 \
          "Exit IP belongs to a commercial VPN ASN" \
          "Owner: ${ACTIVE_ASN} ${ACTIVE_ORG}. Shared public VPN exits face higher abuse/risk scoring." ""
      else
        add_finding "egress_vpn_asn" "warn" 20 \
          "当前出口为商业 VPN 公共出口" \
          "归属 ${ACTIVE_ASN} ${ACTIVE_ORG}。公共 VPN 出口并发混杂度高，更容易遇到风控校验。" ""
      fi
    elif [ "$ACTIVE_ASN_TYPE" = "unknown" ]; then
      if [ "$LANG_MODE" = "en" ]; then
        if [ -n "$ACTIVE_ASN" ] || [ -n "$ACTIVE_ORG" ]; then
          add_finding "egress_unknown_asn" "info" 0 \
            "Egress ASN not yet in built-in list" \
            "Reported owner: ${ACTIVE_ASN:+${ACTIVE_ASN} }${ACTIVE_ORG}. Not matched as residential or datacenter; verify your line type manually." ""
        else
          add_finding "egress_unknown_asn" "info" 0 \
            "Egress ASN not yet in built-in list" \
            "IP provider did not return ASN or org metadata." ""
        fi
      else
        if [ -n "$ACTIVE_ASN" ] || [ -n "$ACTIVE_ORG" ]; then
          add_finding "egress_unknown_asn" "info" 0 \
            "出口 ASN 暂未收录于内置规则库" \
            "探测归属为 ${ACTIVE_ASN:+${ACTIVE_ASN} }${ACTIVE_ORG}，暂无法自动判定住宅或机房性质，请结合线路来源自行确认。" ""
        else
          add_finding "egress_unknown_asn" "info" 0 \
            "出口 ASN 暂未收录于内置规则库" \
            "当前查询源未返回 ASN 与组织信息，请结合实际线路自行确认。" ""
        fi
      fi
    fi
  fi

  if [ "$WEB_API_SPLIT_CODE" = "region_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "anthropic_web_api_region_split" "fail" 25 \
        "claude.ai and api.anthropic.com exit in different countries" \
        "claude.ai exits in ${ACTIVE_CC:-?} while api.anthropic.com exits in ${API_TRACE_CC:-?}. Often caused by rules matching claude.ai but missing anthropic.com." \
        "Route both claude.ai and anthropic.com to the same proxy group/region."
    else
      add_finding "anthropic_web_api_region_split" "fail" 25 \
        "claude.ai 与 api.anthropic.com 出口地区分裂" \
        "网页端出口在 ${ACTIVE_CC:-?}，但 API 接口出口在 ${API_TRACE_CC:-?}；常见于分流规则只配了 claude.ai 而漏了 api.anthropic.com。" \
        "请将 DOMAIN-SUFFIX,anthropic.com 与 DOMAIN-SUFFIX,claude.ai 统一指向同一地区策略组。"
    fi
  elif [ "$WEB_API_SPLIT_CODE" = "ip_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "anthropic_web_api_ip_split" "warn" 10 \
        "claude.ai and api.anthropic.com use different exit IPs" \
        "Both resolve to the same country but hit different exit IPs; verify both domains share one proxy node." ""
    else
      add_finding "anthropic_web_api_ip_split" "warn" 10 \
        "claude.ai 与 api.anthropic.com 出口 IP 不一致" \
        "网页端与 API 接口虽然同国但落在了不同出口 IP，建议检查分流策略是否指向同一节点。" ""
    fi
  fi

  if [ "$IPV6_CODE" = "ipv6_unsupported_leak" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "ipv6_unsupported_leak" "fail" 30 \
        "Direct IPv6 leak into unsupported region" \
        "Direct IPv6 resolves from ${IPV6_CC:-unsupported region} while your proxy only covers IPv4." \
        "Disable IPv6 on the active interface or route IPv6 through your proxy/TUN."
    else
      add_finding "ipv6_unsupported_leak" "fail" 30 \
        "检测到 IPv6 裸连泄露（高危）" \
        "直连 IPv6 出口落在 ${IPV6_CC:-不受支持地区}，而代理仅接管了 IPv4；双栈请求可能直接暴露真实地区。" \
        "macOS 排查命令: networksetup -setv6off \"Wi-Fi\"  (或在代理中开启 IPv6 接管)"
    fi
  elif [ "$IPV6_CODE" = "ipv6_region_split" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "ipv6_region_split" "warn" 15 \
        "IPv4 and IPv6 egress countries differ" \
        "IPv4 exits in ${ACTIVE_CC:-?} while direct IPv6 exits in ${IPV6_CC:-?}." \
        "Disable local IPv6 or ensure IPv6 uses the same exit region as IPv4."
    else
      add_finding "ipv6_region_split" "warn" 15 \
        "IPv4 与 IPv6 出口地区不一致" \
        "IPv4 出口在 ${ACTIVE_CC:-?}，但直连 IPv6 出口在 ${IPV6_CC:-?}，双栈切换易触发会话异常。" \
        "建议关闭系统 IPv6 或确保代理同时接管 IPv6 流量。"
    fi
  fi
fi

case "$PROXY_CODE" in
  no_proxy_bypass)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "no_proxy_bypass" "fail" 25 \
        "NO_PROXY bypasses Anthropic domains" \
        "Matched pattern(s): ${NO_PROXY_MATCHED}. Terminal tools will bypass your proxy." \
        "Remove * and anthropic.com / claude.ai from NO_PROXY."
    else
      add_finding "no_proxy_bypass" "fail" 25 \
        "NO_PROXY 规则绕过了 Anthropic 域名" \
        "命中规则: ${NO_PROXY_MATCHED}。这会导致 Claude Code 终端无视代理直接裸连。" \
        "请从 NO_PROXY 中移除 * 或 anthropic.com / claude.ai。"
    fi
    ;;
  system_on_env_empty_split)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_split_system_vs_terminal" "fail" 25 \
        "Proxy split: Browser proxied, terminal direct" \
        "System proxy is ON (${SYS_CC:-?}) while terminal proxy env is empty (direct ${DIRECT_CC:-?}). Claude Web works, but Claude Code leaks direct." \
        "export HTTPS_PROXY=http://127.0.0.1:<PORT> HTTP_PROXY=http://127.0.0.1:<PORT>"
    else
      add_finding "proxy_split_system_vs_terminal" "fail" 25 \
        "浏览器走了代理，但终端直连（分流分裂）" \
        "系统代理已开启（出口 ${SYS_CC:-?}），但终端未设置 HTTP(S)_PROXY（直连出口 ${DIRECT_CC:-?}）。Claude 网页版正常，Claude Code 会直接裸连封号。" \
        "export HTTPS_PROXY=http://127.0.0.1:<端口> HTTP_PROXY=http://127.0.0.1:<端口>"
    fi
    ;;
  system_on_env_empty_tun_masked|system_on_env_empty_unverified)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_env_missing_tun_masked" "warn" 10 \
        "System proxy ON, terminal env vars unset" \
        "Direct IP matches system proxy (likely masked by TUN mode) or unverified offline. Disabling TUN would expose Claude Code." \
        "Also export HTTPS_PROXY / ALL_PROXY in your shell profile as a safeguard."
    else
      add_finding "proxy_env_missing_tun_masked" "warn" 10 \
        "系统代理已开但终端环境变量为空" \
        "当前直连与系统代理同出口（可能开启了 TUN 模式）或离线未联网核对。若关闭 TUN，Claude Code 将直接裸连。" \
        "建议同时在 ~/.zshrc 配置 HTTPS_PROXY / ALL_PROXY，或确保 TUN 始终开启。"
    fi
    ;;
  system_env_region_mismatch)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_system_env_mismatch" "warn" 10 \
        "System proxy and terminal proxy exit in different countries" \
        "System proxy exits in ${SYS_CC:-?}, terminal env exits in ${ENV_CC:-?}." \
        "Point both OS system proxy and terminal env vars to the same local proxy port."
    else
      add_finding "proxy_system_env_mismatch" "warn" 10 \
        "系统代理与终端代理出口地区不一致" \
        "系统代理出口为 ${SYS_CC:-?}，终端环境变量出口为 ${ENV_CC:-?}，网页与 Claude Code 同号双地登录易触发风控。" \
        "请统一浏览器系统代理与终端环境变量指向同一本地代理端口。"
    fi
    ;;
  env_on_system_off_direct_unsupported)
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "proxy_env_only_browser_risk" "warn" 10 \
        "Terminal proxy ON, OS system proxy OFF" \
        "Direct IPv4 is in ${DIRECT_CC:-?} (unsupported). Claude Web/Desktop may leak unless TUN or browser extension is active." \
        "Enable OS system proxy or TUN mode before opening Claude Web or Desktop."
    else
      add_finding "proxy_env_only_browser_risk" "warn" 10 \
        "仅终端设置了代理，系统代理未开启" \
        "裸连出口为 ${DIRECT_CC:-?}（非支持区）。若未开启 TUN 或浏览器插件代理，网页端与桌面端会裸连。" \
        "使用网页端或桌面端前，请确认系统代理或 TUN 模式已开启。"
    fi
    ;;
esac

if [ "$OFFLINE_MODE" -ne 1 ]; then
  if [ "$DNS_HAS_HIJACK" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "dns_hijack" "fail" 25 \
        "Anthropic DNS resolves to loopback or private IP" \
        "claude.ai or api.anthropic.com resolved to a local/private address (possible hosts override or DNS hijack)." \
        "grep -E \"claude|anthropic\" /etc/hosts"
    else
      add_finding "dns_hijack" "fail" 25 \
        "Claude 域名解析异常（疑似 DNS 污染或 hosts 劫持）" \
        "claude.ai 或 api.anthropic.com 被解析到了本地回环/私网地址，请检查本机 hosts 或 DNS 设置。" \
        "检查命令: grep -E \"claude|anthropic\" /etc/hosts"
    fi
  elif [ "$DNS_HAS_TLS_ERR" -eq 1 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "tls_verification_failed" "fail" 25 \
        "TLS certificate verification failed" \
        "TLS validation failed when connecting to Anthropic endpoints (possible MITM or broken proxy CA)." ""
    else
      add_finding "tls_verification_failed" "fail" 25 \
        "HTTPS 证书校验失败" \
        "连接 Anthropic 时 TLS 证书不可信，可能存在中间人拦截、代理证书问题或链路劫持。" ""
    fi
  elif [ -n "$DNS_UNREACHABLE_HOSTS" ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "endpoint_unreachable" "fail" 20 \
        "Anthropic endpoint unreachable" \
        "Failed to reach: ${DNS_UNREACHABLE_HOSTS} (timeout, reset, or HTTP 451)." \
        "Verify your active proxy node can reach https://claude.ai and https://api.anthropic.com."
    else
      add_finding "endpoint_unreachable" "fail" 20 \
        "Anthropic 核心域名不可达" \
        "无法建立安全连接: ${DNS_UNREACHABLE_HOSTS}（可能超时、被重置或返回 451）。" \
        "请确认当前代理节点可正常访问 https://claude.ai 与 https://api.anthropic.com。"
    fi
  elif [ "$DNS_MAX_RTT" -gt 2000 ]; then
    if [ "$LANG_MODE" = "en" ]; then
      add_finding "endpoint_high_latency" "warn" 5 \
        "High round-trip latency to Anthropic" \
        "Peak RTT was ${DNS_MAX_RTT} ms, which may slow down streaming responses." ""
    else
      add_finding "endpoint_high_latency" "warn" 5 \
        "Anthropic 接口往返延迟偏高" \
        "探测最高往返耗时 ${DNS_MAX_RTT} ms，日常对话或 Claude Code 流式输出可能卡顿。" ""
    fi
  fi
fi

if [ "$SETTINGS_NO_PROXY_BYPASS" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_settings_no_proxy_bypass" "warn" 10 \
      "NO_PROXY in ~/.claude/settings.json bypasses Anthropic" \
      "env.NO_PROXY inside Claude Code settings will force direct connections." \
      "Remove Anthropic/wildcard entries from env.NO_PROXY in ~/.claude/settings.json."
  else
    add_finding "claude_settings_no_proxy_bypass" "warn" 10 \
      "~/.claude/settings.json 中的 NO_PROXY 绕过了 Anthropic" \
      "Claude Code 配置文件内的 env.NO_PROXY 会覆盖直连策略导致裸连。" \
      "请检查 ~/.claude/settings.json 中的 env.NO_PROXY 字段（无需改任何密钥）。"
  fi
fi

if [ "$SETTINGS_PROXY_CONFLICT" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_settings_proxy_conflict" "warn" 5 \
      "~/.claude/settings.json proxy differs from shell proxy" \
      "settings.json sets ${SETTINGS_PROXY}, which differs from your active shell proxy." ""
  else
    add_finding "claude_settings_proxy_conflict" "warn" 5 \
      "~/.claude/settings.json 代理配置与终端不一致" \
      "settings.json 指定了 ${SETTINGS_PROXY}，与当前终端代理不一致。" ""
  fi
fi

if [ "$BASE_URL_KIND" = "local_gateway" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_local_gateway" "info" 0 \
      "Local loopback gateway configured (ANTHROPIC_BASE_URL)" \
      "Points to ${ACTIVE_BASE_URL} (from ${BASE_URL_SOURCE}, common with cc-switch/local routers); upstream may still use official API depending on that service's proxy." ""
  else
    add_finding "claude_local_gateway" "info" 0 \
      "检测到本地代理/切换网关 (ANTHROPIC_BASE_URL)" \
      "当前指向 ${ACTIVE_BASE_URL}（来自${BASE_URL_SOURCE}，常见于 cc-switch 等工具），上游仍可能走官方接口，实际出口取决于该服务自身代理配置。" ""
  fi
elif [ "$BASE_URL_KIND" = "remote_gateway" ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "claude_custom_base_url" "info" 0 \
      "Remote custom gateway configured (ANTHROPIC_BASE_URL)" \
      "Points to ${ACTIVE_BASE_URL} (from ${BASE_URL_SOURCE}). Claude Code routes via that remote endpoint rather than your local egress." ""
  else
    add_finding "claude_custom_base_url" "info" 0 \
      "检测到远程自定义 API 网关 (ANTHROPIC_BASE_URL)" \
      "当前指向 ${ACTIVE_BASE_URL}（来自 ${BASE_URL_SOURCE}），Claude Code 请求将经由该远端中转，本机出口检测对远端上游不直接生效。" ""
  fi
fi

if [ "$TZ_MISMATCH" -eq 1 ]; then
  if [ "$LANG_MODE" = "en" ]; then
    add_finding "timezone_mismatch_harmless" "info" 0 \
      "Local timezone differs from egress region (Harmless)" \
      "Local TZ is ${LOCAL_TZ}, exit is ${ACTIVE_CC}. No need to change OS time or \"warm up\" accounts." ""
  else
    add_finding "timezone_mismatch_harmless" "info" 0 \
      "本地时区与出口地区不同（无需处理）" \
      "本机时区 ${LOCAL_TZ}，出口 ${ACTIVE_CC}。这不会导致封号，不需要修改系统时间或“养号”。" ""
  fi
fi

[ "$SCORE" -lt 0 ] && SCORE=0
[ "$SCORE" -gt 100 ] && SCORE=100

GRADE="low_risk"
if [ "$SCORE" -lt 60 ]; then
  GRADE="high_risk"
elif [ "$SCORE" -lt 85 ]; then
  GRADE="medium_risk"
fi

ACTIVE_IP_OUT="$(mask_ip_addr "$ACTIVE_IP")"
DIRECT_IP_OUT="$(mask_ip_addr "$DIRECT_IP")"
IPV6_IP_OUT="$(mask_ip_addr "$IPV6_IP")"

# --- 8. JSON Output Mode ---

if [ "$JSON_MODE" -eq 1 ]; then
  TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "")"
  printf '{\n'
  printf '  "version": "%s",\n' "$(json_escape "$VERSION")"
  printf '  "timestamp": "%s",\n' "$(json_escape "$TIMESTAMP")"
  printf '  "platform": "%s",\n' "$(json_escape "$PLATFORM")"
  printf '  "runtime": "bash",\n'
  printf '  "offline": %s,\n' "$([ "$OFFLINE_MODE" -eq 1 ] && echo true || echo false)"
  printf '  "masked": %s,\n' "$([ "$MASK_IP_MODE" -eq 1 ] && echo true || echo false)"
  printf '  "score": %d,\n' "$SCORE"
  printf '  "grade": "%s",\n' "$GRADE"
  printf '  "checks": {\n'
  printf '    "egress": {\n'
  printf '      "offline": %s,\n' "$([ "$OFFLINE_MODE" -eq 1 ] && echo true || echo false)"
  printf '      "activeSource": "%s",\n' "$(json_escape "$ACTIVE_SOURCE")"
  printf '      "status": "%s",\n' "$EGRESS_STATUS"
  printf '      "active": { "ok": %s, "ip": "%s", "countryCode": "%s", "asn": "%s", "org": "%s", "regionStatus": "%s", "asnType": "%s" },\n' \
    "$([ "$ACTIVE_OK" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$ACTIVE_IP_OUT")" "$(json_escape "$ACTIVE_CC")" "$(json_escape "$ACTIVE_ASN")" \
    "$(json_escape "$ACTIVE_ORG")" "$ACTIVE_REGION_STATUS" "$ACTIVE_ASN_TYPE"
  printf '      "direct": { "ok": %s, "ip": "%s", "countryCode": "%s", "regionStatus": "%s" }\n' \
    "$([ "$DIRECT_OK" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$DIRECT_IP_OUT")" "$(json_escape "$DIRECT_CC")" "$DIRECT_REGION_STATUS"
  printf '    },\n'
  printf '    "ipv6": { "reachable": %s, "ip": "%s", "countryCode": "%s", "status": "%s", "code": "%s" },\n' \
    "$([ "$IPV6_REACHABLE" -eq 1 ] && echo true || echo false)" \
    "$(json_escape "$IPV6_IP_OUT")" "$(json_escape "$IPV6_CC")" "$IPV6_STATUS" "$IPV6_CODE"
  printf '    "proxy": {\n'
  printf '      "status": "%s", "code": "%s",\n' "$PROXY_STATUS" "$PROXY_CODE"
  printf '      "system": { "enabled": %s, "url": "%s", "pacEnabled": %s },\n' \
    "$([ "$SYS_PROXY_ENABLED" -eq 1 ] && echo true || echo false)" "$(json_escape "$SYS_URL_SAFE")" "$([ "$SYS_PROXY_PAC" -eq 1 ] && echo true || echo false)"
  printf '      "env": { "enabled": %s, "primary": "%s" }\n' \
    "$([ "$ENV_PROXY_ENABLED" -eq 1 ] && echo true || echo false)" "$(json_escape "$ENV_PRIMARY_SAFE")"
  printf '    },\n'
  printf '    "dns": { "status": "%s", "hasFakeIp": %s, "hasHijack": %s, "maxRttMs": %d },\n' \
    "$DNS_STATUS" "$([ "$DNS_HAS_FAKE_IP" -eq 1 ] && echo true || echo false)" "$([ "$DNS_HAS_HIJACK" -eq 1 ] && echo true || echo false)" "$DNS_MAX_RTT"
  printf '    "env": { "localTimezone": "%s", "localLocale": "%s", "timezoneMismatch": %s, "status": "%s" }\n' \
    "$(json_escape "$LOCAL_TZ")" "$(json_escape "$LOCAL_LOCALE")" "$([ "$TZ_MISMATCH" -eq 1 ] && echo true || echo false)" "$ENV_STATUS"
  printf '  },\n'
  printf '  "findings": ['
  first_f=1
  OLD_IFS="$IFS"
  IFS='
'
  for row in $FINDINGS_RAW; do
    [ -z "$row" ] && continue
    fid="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $1}')"
    fsev="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $2}')"
    fpts="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $3}')"
    ftitle="$(printf '%s' "$row" | awk -F"$US_SEP" '{print $4}')"
    if [ "$first_f" -eq 1 ]; then
      printf '\n'
      first_f=0
    else
      printf ',\n'
    fi
    printf '    { "id": "%s", "severity": "%s", "deduction": %s, "title": "%s" }' \
      "$(json_escape "$fid")" "$(json_escape "$fsev")" "$fpts" "$(json_escape "$ftitle")"
  done
  IFS="$OLD_IFS"
  if [ "$first_f" -eq 0 ]; then
    printf '\n  '
  fi
  printf ']\n}\n'

  if [ "$STRICT_MODE" -eq 1 ] && { [ "$GRADE" = "high_risk" ] || [ "$HAS_FAIL" -eq 1 ]; }; then
    exit 1
  fi
  exit 0
fi

# --- 9. 74-Column CJK-Accurate Terminal Report Renderer (LC_ALL=C awk) ---

if [ "$LANG_MODE" = "en" ]; then
  T_TITLE="Claude Environment & Network Check"
  T_SUBTITLE="Read-only local check · Zero credentials or history accessed"
  T_SCORE_LABEL="Health Score"
  case "$GRADE" in
    low_risk) T_GRADE="Low Risk (Clean)" ;;
    medium_risk) T_GRADE="Medium Risk (Review)" ;;
    *) T_GRADE="High Risk (Action Needed)" ;;
  esac
  case "$ACTIVE_ASN_TYPE" in
    residential) T_ASN="Residential ISP" ;;
    datacenter) T_ASN="Datacenter / VPS" ;;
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
  T_SEC_FINDINGS="Findings & Fixes"
  T_SEC_MYTH="Reality Check"
  T_ANTI_MYTH="OS timezone/locale differences are normal and do NOT require changing your system clock or \"warming up\" an account for 2-3 days. Focus on avoiding unsupported direct traffic, proxy splits, and IPv6 leaks."
  T_FOOTER="100% read-only · IP masked by default · --zh | --show-ip | --json"
  L_EGRESS="Egress IP & ASN"
  L_IPV6="IPv6 Leak Guard"
  L_PROXY="Proxy Split Check"
  L_DNS="DNS & Connectivity"
  L_ENV="Env Consistency"
  L_ACTIVE="Active Exit"
  L_PROXY_MODE="Proxy State"
  L_TUN_ACTIVE="TUN transparent proxy"
  L_OFFLINE="Offline local checks only"
  L_ON="ON"; L_OFF="OFF"
  L_UNREACH="Unreachable (Safe)"
  B_PASS="PASS"; B_WARN="WARN"; B_FAIL="FAIL"; B_INFO="INFO"
else
  T_TITLE="Claude 环境与网络健康体检"
  T_SUBTITLE="仅本地只读检测 · 不读写凭证与历史记录"
  T_SCORE_LABEL="健康评分"
  case "$GRADE" in
    low_risk) T_GRADE="低风险（环境健康）" ;;
    medium_risk) T_GRADE="中风险（建议排查）" ;;
    *) T_GRADE="高风险（存在封号雷区）" ;;
  esac
  case "$ACTIVE_ASN_TYPE" in
    residential) T_ASN="住宅/消费级宽带" ;;
    datacenter) T_ASN="机房/VPS 节点" ;;
    vpn) T_ASN="商业 VPN 节点" ;;
    *) T_ASN="未知网络归属" ;;
  esac
  case "$ACTIVE_SOURCE" in
    env_proxy) T_SRC="环境变量代理" ;;
    system_proxy) T_SRC="系统代理" ;;
    tun_proxy) T_SRC="TUN 透明代理" ;;
    direct) T_SRC="直连出口" ;;
    *) T_SRC="离线模式" ;;
  esac
  T_SEC_CHECKS="分项体检结果"
  T_SEC_FINDINGS="风险与建议"
  T_SEC_MYTH="客观说明"
  T_ANTI_MYTH="本地系统时区/语言与出口不一致属正常现象，无需修改电脑时间，也无需所谓“养号 2-3 天”。核心在于避免不受支持地区直连、代理分流漏流量与 IPv6 裸连。"
  T_FOOTER="全程只读 · 默认遮罩IP · --en 英文 | --show-ip 完整IP | --json"
  L_EGRESS="出口地区与归属"
  L_IPV6="IPv6 裸连泄露"
  L_PROXY="代理分流一致性"
  L_DNS="DNS 与链路可达"
  L_ENV="本地环境一致性"
  L_ACTIVE="当前主出口"
  L_PROXY_MODE="代理状态"
  L_TUN_ACTIVE="TUN 透明代理接管"
  L_OFFLINE="离线仅本地检查"
  L_ON="已开启"; L_OFF="未设置"
  L_UNREACH="不可达（无泄露）"
  B_PASS="正常"; B_WARN="注意"; B_FAIL="高危"; B_INFO="提示"
fi

if [ "$OFFLINE_MODE" -eq 1 ]; then
  V_ACTIVE="$L_OFFLINE"
  V_EGRESS="$L_OFFLINE"
  V_IPV6="$L_OFFLINE"
  V_DNS="$L_OFFLINE"
else
  if [ "$ACTIVE_OK" -eq 1 ]; then
    LOC_TAG="${ACTIVE_CC:-?}"
    [ -n "$ACTIVE_COLO" ] && LOC_TAG="${LOC_TAG}·${ACTIVE_COLO}"
    V_ACTIVE="${ACTIVE_IP_OUT} (${LOC_TAG}) · ${T_ASN} · ${T_SRC}"
    V_EGRESS="${ACTIVE_CC:-?} · ${ACTIVE_ASN:+${ACTIVE_ASN} }${T_ASN}"
  else
    V_ACTIVE="$T_SRC"
    V_EGRESS="Lookup failed"
  fi
  if [ "$IPV6_REACHABLE" -eq 1 ]; then
    V_IPV6="${IPV6_IP_OUT} (${IPV6_CC:-?})"
  else
    V_IPV6="$L_UNREACH"
  fi
  V_DNS="${CLAUDE_AI_SUMMARY} · ${API_ANTHROPIC_SUMMARY}"
  [ "$DNS_HAS_FAKE_IP" -eq 1 ] && V_DNS="${V_DNS} (Fake-IP)"
fi

if [ "$SYS_PROXY_ENABLED" -eq 1 ]; then
  SYS_TAG="${L_ON} (${SYS_URL_SAFE:-PAC})"
else
  SYS_TAG="$L_OFF"
fi
if [ "$ENV_PROXY_ENABLED" -eq 1 ]; then
  ENV_TAG="${L_ON} (${ENV_PRIMARY_SAFE})"
else
  ENV_TAG="$L_OFF"
fi
V_PROXY_LINE="${L_PROXY_MODE}: OS=${SYS_TAG} | ENV=${ENV_TAG}"
if [ "$ACTIVE_SOURCE" = "tun_proxy" ]; then
  V_PROXY_LINE="${V_PROXY_LINE} (${T_SRC})"
fi

EFF_PROXY_STATUS="$PROXY_STATUS"
if [ "$WEB_API_SPLIT_STATUS" = "fail" ]; then
  EFF_PROXY_STATUS="fail"
elif [ "$WEB_API_SPLIT_STATUS" = "warn" ] && [ "$EFF_PROXY_STATUS" = "pass" ]; then
  EFF_PROXY_STATUS="warn"
fi

if [ "$EFF_PROXY_STATUS" = "pass" ]; then
  if [ "$ACTIVE_SOURCE" = "tun_proxy" ]; then
    V_PROXY="$L_TUN_ACTIVE"
  else
    V_PROXY="${L_PROXY_MODE} OK"
  fi
elif [ "$WEB_API_SPLIT_CODE" = "region_split" ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="claude.ai and api.anthropic.com exit in different countries" || V_PROXY="claude.ai 与 api.anthropic.com 出口地区分裂"
elif [ "$WEB_API_SPLIT_CODE" = "ip_split" ]; then
  [ "$LANG_MODE" = "en" ] && V_PROXY="claude.ai and api.anthropic.com use different exit IPs" || V_PROXY="claude.ai 与 api.anthropic.com 出口 IP 不一致"
else
  case "$PROXY_CODE" in
    no_proxy_bypass) [ "$LANG_MODE" = "en" ] && V_PROXY="NO_PROXY bypasses Anthropic domains" || V_PROXY="NO_PROXY 规则绕过了 Anthropic 域名" ;;
    system_on_env_empty_split) [ "$LANG_MODE" = "en" ] && V_PROXY="Proxy split: Browser proxied, terminal direct" || V_PROXY="浏览器走了代理，但终端直连（分流分裂）" ;;
    system_env_region_mismatch) [ "$LANG_MODE" = "en" ] && V_PROXY="System proxy and terminal proxy exit in different countries" || V_PROXY="系统代理与终端代理出口地区不一致" ;;
    env_on_system_off_direct_unsupported) [ "$LANG_MODE" = "en" ] && V_PROXY="Terminal proxy ON, OS system proxy OFF" || V_PROXY="仅终端设置了代理，系统代理未开启" ;;
    *) [ "$LANG_MODE" = "en" ] && V_PROXY="System proxy ON, terminal env vars unset" || V_PROXY="系统代理已开但终端环境变量为空" ;;
  esac
fi

V_ENV="${LOCAL_TZ} (${LOCAL_LOCALE})"

# Feed structured lines to LC_ALL=C awk box renderer using ASCII Unit Separator (\037)
{
  printf 'HEADER%s%s%sv%s\n' "$US_SEP" "$T_TITLE" "$US_SEP" "$VERSION"
  printf 'DIM%s%s\n' "$US_SEP" "$T_SUBTITLE"
  printf 'SEP\n'
  printf 'SCORE%s%s%s%d%s%s%s%s\n' "$US_SEP" "$T_SCORE_LABEL" "$US_SEP" "$SCORE" "$US_SEP" "$GRADE" "$US_SEP" "$T_GRADE"
  printf 'META%s%s: %s\n' "$US_SEP" "$L_ACTIVE" "$V_ACTIVE"
  printf 'DIM%s%s\n' "$US_SEP" "$V_PROXY_LINE"
  printf 'SEP\n'
  printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_CHECKS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$EGRESS_STATUS" "$US_SEP" "$L_EGRESS" "$US_SEP" "$V_EGRESS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$IPV6_STATUS" "$US_SEP" "$L_IPV6" "$US_SEP" "$V_IPV6"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$EFF_PROXY_STATUS" "$US_SEP" "$L_PROXY" "$US_SEP" "$V_PROXY"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$DNS_STATUS" "$US_SEP" "$L_DNS" "$US_SEP" "$V_DNS"
  printf 'ROW%s%s%s%s%s%s\n' "$US_SEP" "$ENV_STATUS" "$US_SEP" "$L_ENV" "$US_SEP" "$V_ENV"
  if [ -n "$FINDINGS_RAW" ]; then
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_FINDINGS"
    OLD_IFS="$IFS"
    IFS='
'
    for row in $FINDINGS_RAW; do
      [ -z "$row" ] && continue
      printf 'FINDING%s%s\n' "$US_SEP" "$row"
    done
    IFS="$OLD_IFS"
  fi
  if [ "$TZ_MISMATCH" -eq 1 ] || [ "$HAS_WARN_OR_FAIL" -eq 1 ]; then
    printf 'SEP\n'
    printf 'BOLD%s%s\n' "$US_SEP" "$T_SEC_MYTH"
    printf 'WRAP_DIM%s%s\n' "$US_SEP" "$T_ANTI_MYTH"
  fi
  printf 'SEP\n'
  printf 'DIM%s%s\n' "$US_SEP" "$T_FOOTER"
} | LC_ALL=C awk \
  -v use_color="$([ "$NO_COLOR_MODE" -eq 1 ] && echo 0 || echo 1)" \
  -v b_pass="$B_PASS" -v b_warn="$B_WARN" -v b_fail="$B_FAIL" -v b_info="$B_INFO" '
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

# Measure visual width of raw UTF-8 string (strips ANSI SGR first)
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

function wrap_emit(text, max_w, prefix, color_open, color_close,   n, i, b, cp, ch, cw, cur, cur_w, prev_cur, last_ch, ls_pos, sp_idx, rem) {
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", text)
  if (text == "") return
  n = length(text)
  i = 1; cur = ""; cur_w = 0; prev_cur = ""; last_ch = ""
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
      ls_pos = 0
      for (sp_idx = length(cur); sp_idx >= 1; sp_idx--) {
        if (substr(cur, sp_idx, 1) == " ") { ls_pos = sp_idx; break }
      }
      if (ls_pos > int(length(cur) * 0.72) && ch != " " && !is_no_line_start(ch)) {
        push_line(prefix color_open substr(cur, 1, ls_pos - 1) color_close)
        rem = substr(cur, ls_pos + 1) ch
        cur = rem
        cur_w = disp_w(rem)
        prev_cur = substr(cur, 1, length(cur) - length(ch))
        last_ch = ch
      } else if (is_no_line_start(ch) && prev_cur != "" && last_ch != "") {
        push_line(prefix color_open prev_cur color_close)
        cur = last_ch ch
        cur_w = disp_w(cur)
        prev_cur = last_ch
        last_ch = ch
      } else {
        push_line(prefix color_open cur color_close)
        if (ch == " ") {
          cur = ""; cur_w = 0; prev_cur = ""; last_ch = ""
        } else {
          cur = ch; cur_w = cw; prev_cur = ""; last_ch = ch
        }
      }
    } else {
      prev_cur = cur
      last_ch = ch
      cur = cur ch
      cur_w += cw
    }
  }
  if (cur != "") {
    push_line(prefix color_open cur color_close)
  }
}

function sev_color(st) {
  if (st == "pass") return C_GRN
  if (st == "warn") return C_YLW
  if (st == "fail") return C_RED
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
  return b_info
}

{
  split($0, f, "\037")
  kind = f[1]
  if (kind == "SEP") {
    print MID_BORDER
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
  } else if (kind == "META") {
    split(f[2], m, ": ")
    prefix_plain = m[1] ": "
    rest_plain = substr(f[2], length(prefix_plain) + 1)
    max_r = INNER_W - disp_w(prefix_plain)
    push_line(C_DIM prefix_plain C_RST trunc_w(rest_plain, max_r))
  } else if (kind == "SCORE") {
    sc_label = f[2]
    sc_val = f[3] + 0
    sc_grade = f[4]
    sc_verdict = f[5]
    gc = (sc_grade == "low_risk" ? C_GRN : (sc_grade == "medium_risk" ? C_YLW : C_RED))
    filled = int((sc_val / 100) * 16 + 0.5)
    empty = 16 - filled
    bar_f = ""; bar_e = ""
    for (k = 0; k < filled; k++) bar_f = bar_f "█"
    for (k = 0; k < empty; k++) bar_e = bar_e "░"
    score_txt = pad_l(sc_val "", 3) " / 100"
    push_line(C_BOLD sc_label C_RST ": " gc C_BOLD score_txt C_RST "  " gc bar_f C_RST C_GRY bar_e C_RST "  " gc C_BOLD sc_verdict C_RST)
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
    # id|sev|pts|title|detail|fix -> fields f[2]..f[7]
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
      wrap_emit("▸ " f_fix, INNER_W - 2, "  ", C_CYN, C_RST)
    }
  } else if (kind == "WRAP_DIM") {
    wrap_emit(f[2], INNER_W, "", C_DIM, C_RST)
  }
}

END {
  print BOT_BORDER
}
'

if [ "$STRICT_MODE" -eq 1 ] && { [ "$GRADE" = "high_risk" ] || [ "$HAS_FAIL" -eq 1 ]; }; then
  exit 1
fi
exit 0
