<#
.SYNOPSIS
  claude-env-check v0.7.1 - Zero-dependency, read-only Claude network & environment check (Windows PowerShell 5.1+ / 7+).
  Reads settings locally. Reports presence flags for nonempty auth fields.

.EXAMPLE
  irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
  $env:CLAUDE_ENV_CHECK_ARGS="--en --cleanup-check"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
#>

$ErrorActionPreference = 'Continue'

function Invoke-ClaudeEnvCheck {
  param([string[]]$RawArgs)

  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
  try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
  function _U([string]$s) {
    if (-not $s -or $s.IndexOf('\u') -lt 0) { return $s }
    return [regex]::Replace($s, '\\u([0-9a-fA-F]{4})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) })
  }

  $Version = '0.7.1'
  $Lang = 'zh'
  $JsonMode = $false
  $NoColor = [bool]$env:NO_COLOR
  $MaskIp = $true
  $ShowIpExplicit = $false
  $AgentMode = [bool]($env:CLAUDE_ENV_CHECK_AGENT -and ($env:CLAUDE_ENV_CHECK_AGENT.Trim() -match '^(?i)(1|true|yes)$'))
  $Offline = $false
  $TunMode = $false
  $Full = $false
  $Strict = $false
  $TimeoutMs = 5000
  $TimeoutExplicit = $false
  $WatchMode = $false
  $WatchIntervalSec = 3
  $WatchCount = 0
  $CleanupMode = $false
  $HelpMode = $false
  $VersionMode = $false

  $argList = @()
  if ($RawArgs) { $argList += $RawArgs }
  if ($env:CLAUDE_ENV_CHECK_ARGS) {
    $argList += ($env:CLAUDE_ENV_CHECK_ARGS -split '\s+' | Where-Object { $_ -ne '' })
    if (-not $env:CLAUDE_ENV_CHECK_KEEP_ARGS) {
      Remove-Item Env:CLAUDE_ENV_CHECK_ARGS -ErrorAction SilentlyContinue
    }
  }

  for ($i = 0; $i -lt $argList.Count; $i++) {
    $a = $argList[$i]
    switch -Regex ($a) {
      '^(--en|-En)$'       { $Lang = 'en'; continue }
      '^(--zh|-Zh)$'       { $Lang = 'zh'; continue }
      '^(--lang|-Lang)$'   {
        $i++
        if ($i -ge $argList.Count -or ($argList[$i] -ne 'zh' -and $argList[$i] -ne 'en')) {
          throw "Invalid --lang value (expected zh or en)"
        }
        $Lang = $argList[$i]; continue
      }
      '^(--json|-Json)$'       { $JsonMode = $true; continue }
      '^(--no-color|-NoColor)$'{ $NoColor = $true; continue }
      '^(--mask-ip|-MaskIp)$'  { $MaskIp = $true; continue }
      '^(--show-ip|--full-ip|-ShowIp)$' { $MaskIp = $false; $ShowIpExplicit = $true; continue }
      '^(--agent|-Agent)$' { $AgentMode = $true; continue }
      '^(--tun|-Tun)$' { $TunMode = $true; continue }
      '^(--full|-Full)$' { $Full = $true; continue }
      '^(--offline|-Offline)$' { $Offline = $true; continue }
      '^(--strict|-Strict)$'   { $Strict = $true; continue }
      '^(--watch|-Watch)$'     { $WatchMode = $true; continue }
      '^(--cleanup-check|--residue|-CleanupCheck)$' { $CleanupMode = $true; continue }
      '^(--interval|-Interval)$' {
        $i++
        $sec = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$sec) -or $sec -lt 1 -or $sec -gt 60) {
          throw "Invalid --interval value (1-60 s)"
        }
        $WatchIntervalSec = $sec; continue
      }
      '^(--count|-Count)$' {
        $i++
        $cnt = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$cnt) -or $cnt -lt 0 -or $cnt -gt 10000) {
          throw "Invalid --count value (0-10000)"
        }
        $WatchCount = $cnt; continue
      }
      '^(--timeout|-TimeoutMs)$' {
        $i++
        $ms = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$ms) -or $ms -lt 500 -or $ms -gt 60000) {
          throw "Invalid --timeout value (500-60000 ms)"
        }
        $TimeoutMs = $ms; $TimeoutExplicit = $true; continue
      }
      '^(-h|--help|-Help)$' { $HelpMode = $true; continue }
      '^(-v|--version|-Version)$' { $VersionMode = $true; continue }
      default { throw "Unknown option: $a" }
    }
  }

  if ($VersionMode) { Write-Host $Version; return }
  if ($HelpMode) {
    $flagsEn = if ($AgentMode) {
      '--en, --zh, --json, --no-color, --mask-ip, --agent, --tun, --offline, --strict, --timeout <ms>, --watch, --interval <s>, --count <n>, --cleanup-check'
    } else {
      '--en, --zh, --json, --no-color, --mask-ip, --show-ip, --agent, --tun, --full, --offline, --strict, --timeout <ms>, --watch, --interval <s>, --count <n>, --cleanup-check'
    }
    $flagsZh = if ($AgentMode) {
      '--en, --zh, --json, --no-color, --mask-ip, --agent, --tun, --offline, --strict, --timeout <ms>, --watch, --interval <\u79d2>, --count <\u6b21>, --cleanup-check'
    } else {
      '--en, --zh, --json, --no-color, --mask-ip, --show-ip, --agent, --tun, --full, --offline, --strict, --timeout <ms>, --watch, --interval <\u79d2>, --count <\u6b21>, --cleanup-check'
    }
    if ($Lang -eq 'en') {
      Write-Host "claude-env-check v$Version`nUsage: irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex`nFlags: $flagsEn"
    } else {
      Write-Host (_U "claude-env-check v$Version`n\u7528\u6cd5: irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex`n\u53c2\u6570: $flagsZh")
    }
    return
  }

  if ($AgentMode) {
    if ($Full) {
      $msg = if ($Lang -eq 'en') {
        'Policy error: --full is blocked in --agent mode to prevent direct IP/DNS leaks. Ask the user to run in an interactive terminal if a full leak audit is needed.'
      } else {
        (_U 'Policy error: --agent \u6a21\u5f0f\u4e0b\u7981\u6b62\u4f7f\u7528 --full\uff0c\u4ee5\u9632\u76f4\u8fde\u6cc4\u9732\u771f\u5b9e IP/DNS\u3002\u5982\u9700\u5b8c\u6574\u6cc4\u9732\u6392\u67e5\uff0c\u8bf7\u7531\u7528\u6237\u5728\u4ea4\u4e92\u7ec8\u7aef\u624b\u52a8\u6267\u884c\u3002')
      }
      [Console]::Error.WriteLine($msg)
      exit 2
    }
    if ($ShowIpExplicit) {
      $msg = if ($Lang -eq 'en') {
        'Policy error: --show-ip is blocked in --agent mode; IP masking is enforced.'
      } else {
        (_U 'Policy error: --agent \u6a21\u5f0f\u4e0b\u7981\u6b62\u4f7f\u7528 --show-ip\uff0c\u5df2\u5f3a\u5236\u5f00\u542f IP \u8131\u654f\u906e\u7f69\u3002')
      }
      [Console]::Error.WriteLine($msg)
      exit 2
    }
    $MaskIp = $true
  }

  if ($Offline -and ($Full -or $WatchMode -or $TunMode)) { throw '--offline conflicts with --watch, --full, and --tun' }
  if ($TunMode -and $Full) { throw '--tun conflicts with --full' }
  if ($WatchMode -and $CleanupMode) {
    throw "Error: --watch and --cleanup-check cannot be combined"
  }
  if ($Full) {
    $isInteractiveTty = $false
    try {
      $isInteractiveTty = (-not [Console]::IsInputRedirected) -or (-not [Console]::IsOutputRedirected) -or (-not [Console]::IsErrorRedirected)
    } catch { $isInteractiveTty = $false }
    if (-not $isInteractiveTty -and $env:CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY -ne '1') {
      $msg = if ($Lang -eq 'en') {
        'Policy error: --full requires an interactive terminal (TTY) to prevent automated tools from triggering direct IP/DNS leaks. Run interactively, or use default proxy / --offline / --tun mode.'
      } else {
        (_U 'Policy error: --full \u9700\u8981\u5728\u4ea4\u4e92\u7ec8\u7aef\uff08TTY\uff09\u4e2d\u8fd0\u884c\uff0c\u4ee5\u9632\u81ea\u52a8\u5316\u811a\u672c\u6216\u4ee3\u7406\u5de5\u5177\u8bef\u89e6\u53d1\u76f4\u8fde\u6cc4\u9732\u3002\u8bf7\u5728\u4ea4\u4e92\u7ec8\u7aef\u624b\u52a8\u6267\u884c\uff0c\u6216\u6539\u7528\u9ed8\u8ba4\u663e\u5f0f\u4ee3\u7406 / --offline / --tun \u6a21\u5f0f\u3002')
      }
      [Console]::Error.WriteLine($msg)
      exit 2
    }
  }
  $modeName = if ($Offline) { 'offline' } elseif ($Full) { 'full' } elseif ($TunMode) { 'tun' } else { 'proxy' }
  if ($Full -and -not $JsonMode) {
    if ($Lang -eq 'en') { Write-Warning 'Direct probes may expose your real IP.' }
    else { Write-Warning (_U '\u5b8c\u6574\u6a21\u5f0f\u53ef\u80fd\u66b4\u9732\u771f\u5b9eIP\u3002') }
  } elseif ($TunMode -and -not $JsonMode) {
    if ($Lang -eq 'en') { Write-Warning 'TUN mode sends IPv4 probes without an explicit proxy; ensure TUN remains active.' }
    else { Write-Warning (_U 'TUN \u6a21\u5f0f\u5c06\u7ecf\u7cfb\u7edf\u9ed8\u8ba4 TUN \u8def\u7531\u53d1\u8d77 IPv4 \u63a2\u6d4b\uff08\u65e0\u663e\u5f0f\u4ee3\u7406\uff09\uff0c\u8bf7\u786e\u8ba4 TUN \u4fdd\u6301\u5f00\u542f\u3002') }
  }

  $FastTimeoutMs = [math]::Min($TimeoutMs, 3000)

  # Load System.Net.Http for Windows PowerShell 5.1 compatibility
  try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch {}

  # Enable ANSI color only when terminal supports VT sequences and --no-color is not set
  $UseAnsi = (-not $NoColor) -and (
    ($PSVersionTable.PSVersion.Major -ge 7) -or
    [bool]$env:WT_SESSION -or
    [bool]$env:TERM_PROGRAM -or
    [bool]$env:ANSICON -or
    ($env:ConEmuANSI -eq 'ON')
  )
  $ESC = [string][char]27
  function C-Wrap([string]$code, [string]$txt) {
    if (-not $UseAnsi -or -not $txt) { return $txt }
    return ($ESC + '[' + $code + 'm' + $txt + $ESC + '[0m')
  }

  function Redact-ProxyUrl([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $clean = $Raw.Trim() -replace '^([a-zA-Z][a-zA-Z0-9+.-]*://)?[^/\s]+@', '$1***@'
    if ($clean -match '^([a-zA-Z][a-zA-Z0-9+.-]*://)?([^/?#\s]+)') { return $Matches[0] }
    return '[invalid-url]'
  }

  function Rewrite-SocksProxyForCurl([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $Raw }
    return ($Raw.Trim() -replace '(?i)^socks5?://', 'socks5h://')
  }

  function Redact-BaseUrl([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    try {
      $u = [Uri]$Raw.Trim()
      return "$($u.Scheme)://$($u.Authority)"
    } catch { return '[invalid-url]' }
  }

  function Normalize-ProxyHp([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    try {
      $s = if ($Raw.Trim() -match '://') { $Raw.Trim() } else { "http://$($Raw.Trim())" }
      $u = [Uri]$s
      $p = if ($u.Port -gt 0) { $u.Port } elseif ($u.Scheme -eq 'https') { 443 } else { 80 }
      $h = $u.Host.Trim('[', ']').ToLowerInvariant()
      return "${h}:$p"
    } catch {
      return $Raw.Trim().ToLowerInvariant()
    }
  }

  function Is-AdjacentLoopbackDualPort([string]$A, [string]$B) {
    if ([string]::IsNullOrWhiteSpace($A) -or [string]::IsNullOrWhiteSpace($B)) { return $false }
    try {
      $sa = if ($A.Trim() -match '://') { $A.Trim() } else { "http://$($A.Trim())" }
      $sb = if ($B.Trim() -match '://') { $B.Trim() } else { "http://$($B.Trim())" }
      $ua = [Uri]$sa; $ub = [Uri]$sb
      $aHttp = $ua.Scheme -in @('http', 'https')
      $bHttp = $ub.Scheme -in @('http', 'https')
      $aSocks = $ua.Scheme -in @('socks', 'socks5', 'socks5h', 'socks4', 'socks4a')
      $bSocks = $ub.Scheme -in @('socks', 'socks5', 'socks5h', 'socks4', 'socks4a')
      if (-not (($aHttp -and $bSocks) -or ($aSocks -and $bHttp))) { return $false }
      $ha = $ua.Host.Trim('[', ']').ToLowerInvariant()
      $hb = $ub.Host.Trim('[', ']').ToLowerInvariant()
      $loopHosts = @('127.0.0.1', 'localhost', '::1')
      if (($loopHosts -notcontains $ha) -or ($loopHosts -notcontains $hb)) { return $false }
      $pa = $ua.Port; $pb = $ub.Port
      if ($pa -le 0 -or $pb -le 0) { return $false }
      return ([math]::Abs($pa - $pb) -eq 1)
    } catch { return $false }
  }

  function Mask-Ip([string]$Ip) {
    if (-not $MaskIp -or [string]::IsNullOrWhiteSpace($Ip)) { return $Ip }
    if ($Ip.Contains(':')) {
      $parts = $Ip.Split(':') | Where-Object { $_ -ne '' }
      if ($parts.Count -ge 2) { return "$($parts[0]):$($parts[1]):*:*" }
      return '*:*:*'
    }
    $oct = $Ip.Split('.')
    if ($oct.Count -eq 4) { return "$($oct[0]).$($oct[1]).*.*" }
    return $Ip
  }

  function Get-DispW([string]$s) {
    $clean = $s -replace '\x1b\[[0-9;]*m', ''
    $w = 0
    foreach ($ch in $clean.ToCharArray()) {
      $cp = [int][char]$ch
      if (($cp -ge 0x1100 -and $cp -le 0x115F) -or ($cp -ge 0x2E80 -and $cp -le 0x9FFF) -or ($cp -ge 0xAC00 -and $cp -le 0xD7A3) -or ($cp -ge 0xF900 -and $cp -le 0xFAFF) -or ($cp -ge 0xFF01 -and $cp -le 0xFF60)) { $w += 2 }
      else { $w += 1 }
    }
    return $w
  }
  function Pad-R([string]$s, [int]$target) { $w = Get-DispW $s; if ($w -ge $target) { return $s }; return $s + (' ' * ($target - $w)) }
  function Trunc-W([string]$s, [int]$maxW) {
    if ((Get-DispW $s) -le $maxW) { return $s }
    $acc = ''; $w = 0; $i = 0; $len = $s.Length; $hadAnsi = $false
    while ($i -lt $len) {
      if ([int]$s[$i] -eq 27 -and ($i + 1) -lt $len -and $s[$i + 1] -eq '[') {
        $m = [regex]::Match($s.Substring($i), '^\x1b\[[0-9;]*m')
        if ($m.Success) { $acc += $m.Value; $i += $m.Length; $hadAnsi = $true; continue }
      }
      $ch = [string]$s[$i]
      $cw = Get-DispW $ch
      if ($w + $cw -gt ($maxW - 1)) {
        $end = if ($hadAnsi) { $ESC + '[0m' } else { '' }
        return ($acc + [char]0x2026 + $end)
      }
      $acc += $ch; $w += $cw; $i++
    }
    return $acc
  }
  function Is-AsciiWord([char]$c) {
    $n = [int]$c
    return (($n -ge 48 -and $n -le 57) -or ($n -ge 65 -and $n -le 90) -or ($n -ge 97 -and $n -le 122) -or ($n -eq 46) -or ($n -eq 45) -or ($n -eq 95))
  }
  function Wrap-Emit([string]$text, [int]$maxW, [string]$prefix, [string]$contPrefix = '', [string]$colorCode = '') {
    $t = $text.Trim()
    if (-not $t) { return }
    if ($contPrefix -eq '') { $contPrefix = $prefix }
    $noStart = (_U '\u3002\uff0c\u3001\uff1b\uff1a\uff01\uff1f\uff09\u300b\u3011\u300d\u300f\u201d\u2019') + '.,;:!?)'
    $cur = ''; $cw = 0; $emitted = $false
    foreach ($ch in $t.ToCharArray()) {
      if ($ch -eq "`n") {
        $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' ')
        Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
        $emitted = $true; $cur = ''; $cw = 0
        continue
      }
      $w = Get-DispW ([string]$ch)
      if ($cw + $w -gt $maxW) {
        $handled = $false
        if ($ch -eq ' ') {
          $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' ')
          Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
          $emitted = $true; $cur = ''; $cw = 0
          $handled = $true
        } elseif ((Is-AsciiWord $ch) -and $cur.Length -gt 0 -and (Is-AsciiWord $cur[$cur.Length - 1])) {
          $idx = $cur.Length - 1
          while ($idx -gt 0 -and (Is-AsciiWord $cur[$idx - 1])) { $idx-- }
          $wordLen = $cur.Length - $idx
          if ($idx -gt 0 -and $wordLen -le [int]($maxW * 0.45)) {
            $head = $cur.Substring(0, $idx).TrimEnd(' ')
            if ($head) {
              $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $head
              Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
              $emitted = $true
              $cur = $cur.Substring($idx) + $ch
              $cw = Get-DispW $cur
              $handled = $true
            }
          }
        } elseif ($noStart.IndexOf($ch) -ge 0 -and $cur.Length -ge 2) {
          $idx = $cur.Length
          $moved = 0
          while ($idx -gt 1 -and $moved -lt 4 -and $noStart.IndexOf($cur[$idx - 1]) -ge 0) { $idx--; $moved++ }
          if ($idx -gt 1 -and $moved -lt 4 -and $cur[$idx - 1] -ne ' ') {
            $idx--; $moved++
            if (Is-AsciiWord $cur[$idx]) {
              while ($idx -gt 1 -and $moved -lt [int]($maxW * 0.45) -and (Is-AsciiWord $cur[$idx - 1])) { $idx--; $moved++ }
            }
          }
          $head = $cur.Substring(0, $idx).TrimEnd(' ')
          if ($head) {
            $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $head
            Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
            $emitted = $true
            $cur = $cur.Substring($idx) + $ch
            $cw = Get-DispW $cur
            $handled = $true
          }
        }
        if (-not $handled) {
          $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' ')
          Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
          $emitted = $true
          $cur = [string]$ch; $cw = $w
        }
      } else {
        $cur += $ch; $cw += $w
      }
    }
    if ($cur) {
      $lineOut = $(if ($emitted) { $contPrefix } else { $prefix }) + $cur
      Box-Line $(if ($colorCode) { C-Wrap $colorCode $lineOut } else { $lineOut })
    }
  }
  $INNER = 70
  $chH = [string][char]0x2500; $chV = [string][char]0x2502
  $top = C-Wrap '2' (([string][char]0x256D) + ($chH * 72) + ([string][char]0x256E))
  $mid = C-Wrap '2' (([string][char]0x251C) + ($chH * 72) + ([string][char]0x2524))
  $bot = C-Wrap '2' (([string][char]0x2570) + ($chH * 72) + ([string][char]0x256F))
  $bdrV = C-Wrap '2' $chV
  function Box-Line([string]$c) { Write-Host ($bdrV + " " + (Pad-R (Trunc-W $c $INNER) $INNER) + " " + $bdrV) }

  # --- Classification Tables (mirrors src/data/rules.json) ---
  $UnsupportedRegions = @('CN','HK','MO','RU','BY','KP','IR','SY','CU','VE','AF','SD','SS','MM','LY','YE','SO','CF','CD','ER','IQ','LB','NI','ZW')
  $SupportedRegions = @('US','CA','GB','JP','SG','KR','TW','AU','NZ','DE','FR','NL','SE','CH','IE','ES','IT','PL','FI','NO','DK','BE','AT','PT','CZ','GR','HU','RO','BG','HR','SK','SI','EE','LV','LT','LU','MT','CY','IS','IL','IN','ID','MY','PH','TH','VN','BD','LK','NP','PK','BR','MX','AR','CL','CO','PE','CR','PA','UY','EC','DO','GT','ZA','NG','KE','EG','MA','GH','AE','SA','QA','KW','OM','BH','JO','TR','UA')

  function Classify-Region([string]$Code) {
    if ([string]::IsNullOrWhiteSpace($Code)) { return 'unknown' }
    $c = $Code.Trim().ToUpperInvariant()
    if ($c -eq 'XX' -or $c -eq 'T1') { return 'unknown' }
    if ($UnsupportedRegions -contains $c) { return 'unsupported' }
    if ($SupportedRegions -contains $c) { return 'supported' }
    return 'unknown'
  }

  $VpnAsns = @(136787,209103,39351,206092,40021)
  $CellularAsns = @(21928,20057,22394,6167)
  $ResAsns = @(7922,33659,7015,7018,701,20115,10796,11351,11427,20001,22773,209,5650,6128,21928,20057,22394,6167,21949,16591,14593,4713,2516,17676,2518,17511,7473,4657,4773,2856,5089,5607,3320,3215,12322,3303,1221,812,577,852,3462,4766,9318,3786,4134,4837,9808,133357)
  $TransitAsns = @(3257,174,6939,1299,2914,6453,3356)
  $DcAsns = @(16509,14618,15169,396982,8075,14061,20473,63949,24940,16276,31898,45102,132203,136907,9009,212238,60068,25820,906,54574,60781,28753,51167,12876,36352,13335,209242,46562,53667,398101,3223,49505,49981,62240,54600,21859,40676,46844,35916,63473,917,3214,138997,397373,398493,141039,199524,202425,49544,396356,47583,210644,50673,202053,8560,19318,36007,46606,139341,140061,209588,204957,62563,213230,398324)
  $RelayVpsAsns = @(25820,906,54574,54600,20473,14061,16509,14618,15169,396982,8075,63949,24940,16276,31898,45102,132203,9009,212238,60068,36352,53667,199524,917,3214,21859,60781,51167,49544)
  $DomesticDnsIps = @('114.114.114.114','114.114.115.115','223.5.5.5','223.6.6.6','119.29.29.29','119.28.28.28','182.254.116.116','180.76.76.76','1.2.4.8','210.2.4.8','101.226.4.6','218.30.118.6','123.125.81.6','140.207.198.6','180.184.1.1','180.184.2.2','117.50.10.10','117.50.20.20')

  function Get-AsnNum([string]$Asn) {
    $num = 0
    if ($Asn -match '(\d+)') { [void][int]::TryParse($Matches[1], [ref]$num) }
    return $num
  }

  function Is-RelayVpsAsn([string]$Asn) {
    return ($RelayVpsAsns -contains (Get-AsnNum $Asn))
  }

  function Is-CellularAsn([string]$Asn) {
    return ($CellularAsns -contains (Get-AsnNum $Asn))
  }

  function Classify-AsnHighConf([string]$Asn, [string]$Org, [string]$Isp) {
    $num = Get-AsnNum $Asn
    $label = "$Org $Isp".ToLowerInvariant()
    if ($label -match '\b(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|warp|cloudflare warp|tailscale|hide\.me|ipvanish)\b') { return 'vpn' }
    if ($VpnAsns -contains $num) { return 'vpn' }
    if ($ResAsns -contains $num) { return 'residential' }
    if ($TransitAsns -contains $num) { return 'transit' }
    if ($DcAsns -contains $num) { return 'datacenter' }
    return 'unknown'
  }

  function Classify-Asn([string]$Asn, [string]$Org, [string]$Isp) {
    $hc = Classify-AsnHighConf $Asn $Org $Isp
    if ($hc -ne 'unknown') { return $hc }
    $label = "$Org $Isp".ToLowerInvariant()
    if ($label -match '\b(gtt communications|cogent|hurricane electric|arelion|level ?3)\b') { return 'transit' }
    if ($label -match '\b(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|g-core|gcore|aeza|hostinger|kamatera|upcloud|ionos|interserver|serverius|i3d|clawcloud|greencloud|spartanhost|gthost|datapacket|v\.ps|hosting|cloud|datacenter|data center|vps|colocation|colo|dedicated server|server hosting|cloudways)\b') { return 'datacenter' }
    if ($label -match '\b(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile|starlink)\b') { return 'residential' }
    return 'unknown'
  }

  function Test-ProbeIp([string]$Value) {
    if ($Value -notmatch '^([0-9a-f:]+:[0-9a-f:]+|([0-9]{1,3}\.){3}[0-9]{1,3})$') { return $false }
    $parsed = $null
    return [Net.IPAddress]::TryParse($Value, [ref]$parsed)
  }
  $CurlCmd = Get-Command curl.exe -ErrorAction SilentlyContinue

  $refused = [Collections.Generic.Dictionary[string,bool]]::new([StringComparer]::Ordinal)
  $script:allowTunDirect = $false
  function Invoke-HttpProbe([string]$Url, [string]$ProxyUrl, [string]$Method = 'GET', [int]$ReqTimeoutMs = 5000, [int]$Family = 0) {
    if ($ProxyUrl -and $refused[$ProxyUrl] -and -not $WatchMode) { return @{ ok = $false; error = 'proxy_down' } }
    if ($Offline -or (-not $Full -and -not $script:allowTunDirect -and [string]::IsNullOrWhiteSpace($ProxyUrl))) {
      return @{ ok = $false; statusCode = 0; error = 'proxy_down' }
    }
    if ($ProxyUrl -match '://' -and $ProxyUrl -notmatch '^(https?|socks5?h?)://') {
      return @{ ok = $false; statusCode = 0; error = 'proxy_down' }
    }
    if ($providerClock) {
      $left = $reqMs - $providerClock.ElapsedMilliseconds
      if ($left -le 0) { return @{ ok = $false; statusCode = 0; error = 'timeout' } }
      $ReqTimeoutMs = [math]::Min($ReqTimeoutMs, [int]$left)
    }
    $useCurl = [bool]$CurlCmd
    if (-not $useCurl -and $ProxyUrl -match '^socks') {
      return @{ ok = $false; statusCode = 0; error = 'proxy_down' }
    }
    if ($useCurl) {
      $sw = [System.Diagnostics.Stopwatch]::StartNew()
      try {
        $sec = ($ReqTimeoutMs / 1000.0).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture)
        $cArgs = @('-q', '-s', '--max-time', "$sec", '-A', "claude-env-check/$Version")
        if ($ProxyUrl) {
          # PS 5.1 drops empty native arguments. This reserved name matches no probe.
          $cArgs += @('--noproxy', 'no-bypass.invalid', '-x', (Rewrite-SocksProxyForCurl $ProxyUrl))
        } else {
          $cArgs += @('--noproxy', '*')
          if ($Family -ne 6) { $cArgs += '-4' }
        }
        if ($Method -eq 'HEAD') { $cArgs += @('-I', '-o', 'NUL', '-w', '%{http_code}', $Url) }
        else { $cArgs += @('-w', "`n__CEC_CODE__:%{http_code}", $Url) }
        $rawOut = (& curl.exe @cArgs 2>$null) -join "`n"
        $curlExit = $LASTEXITCODE
        $sw.Stop()
        if ($curlExit -ne 0 -and $curlExit -notin @(35,51,60,77)) {
          $cause = if ($curlExit -eq 28) { 'timeout' } elseif ($ProxyUrl -and $curlExit -in @(5,7,97)) { 'proxy_down' } else { 'unknown' }
          if ($cause -eq 'proxy_down' -and -not $WatchMode) { $refused[$ProxyUrl] = $true }
          return @{ ok = $false; statusCode = 0; body = ''; error = $cause }
        }
        if ($curlExit -in @(35, 51, 60, 77)) {
          return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = "TLS certificate verification failed (curl exit $curlExit)" }
        }
        if ($Method -eq 'HEAD') {
          $sc = 0
          [void][int]::TryParse($rawOut.Trim(), [ref]$sc)
          return @{ ok = ($sc -gt 0); statusCode = $sc; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $(if($sc -eq 0){"curl failed ($curlExit)"}else{$null}) }
        }
        $idx = $rawOut.LastIndexOf('__CEC_CODE__:')
        if ($idx -ge 0) {
          $sc = 0
          [void][int]::TryParse($rawOut.Substring($idx + 13).Trim(), [ref]$sc)
          $bText = $rawOut.Substring(0, $idx).TrimEnd("`r", "`n")
          return @{ ok = ($sc -gt 0); statusCode = $sc; body = $bText; timingMs = [int]$sw.ElapsedMilliseconds; error = $(if($sc -eq 0){"curl failed ($curlExit)"}else{$null}) }
        }
        return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = "curl failed ($curlExit)" }
      } catch {
        $sw.Stop()
        return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $_.Exception.Message }
      }
    }

    $handler = New-Object System.Net.Http.HttpClientHandler
    if ([string]::IsNullOrWhiteSpace($ProxyUrl)) {
      $handler.UseProxy = $false
    } else {
      $handler.UseProxy = $true
      try {
        $pUri = [Uri]$ProxyUrl
        if ($pUri.UserInfo) {
          $cleanProxyUri = "$($pUri.Scheme)://$($pUri.Authority)"
          $wp = New-Object System.Net.WebProxy($cleanProxyUri)
          $colonIdx = $pUri.UserInfo.IndexOf(':')
          if ($colonIdx -ge 0) {
            $uName = [Uri]::UnescapeDataString($pUri.UserInfo.Substring(0, $colonIdx))
            $uPass = [Uri]::UnescapeDataString($pUri.UserInfo.Substring($colonIdx + 1))
          } else {
            $uName = [Uri]::UnescapeDataString($pUri.UserInfo)
            $uPass = ''
          }
          $wp.Credentials = New-Object System.Net.NetworkCredential($uName, $uPass)
          $handler.Proxy = $wp
        } else {
          $handler.Proxy = New-Object System.Net.WebProxy($ProxyUrl)
        }
      } catch {
        $handler.Proxy = New-Object System.Net.WebProxy($ProxyUrl)
      }
    }
    $handler.AllowAutoRedirect = $false
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMilliseconds($ReqTimeoutMs)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd("claude-env-check/$Version")
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
      $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::new($Method), $Url)
      $resp = $client.SendAsync($req).GetAwaiter().GetResult()
      $body = if ($Method -eq 'GET') { $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult() } else { '' }
      $sw.Stop()
      return @{ ok = $true; statusCode = [int]$resp.StatusCode; body = $body; timingMs = [int]$sw.ElapsedMilliseconds; error = $null }
    } catch {
      $sw.Stop()
      $errMsg = $_.Exception.Message
      $inner = $_.Exception.InnerException
      while ($inner) {
        $errMsg = "$errMsg $($inner.Message)"
        $inner = $inner.InnerException
      }
      return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $errMsg }
    } finally {
      $client.Dispose()
      $handler.Dispose()
    }
  }

  function Check-NoProxyRisk([string]$NoProxy) {
    $matched = @()
    if ([string]::IsNullOrWhiteSpace($NoProxy)) { return @{ bypassed = $false; matched = @() } }
    foreach ($tok in ($NoProxy -split ',')) {
      $t = $tok.Trim().ToLowerInvariant()
      if (-not $t) { continue }
      if ($t -eq '*') { $matched += '*'; continue }
      $clean = ($t -replace '^(\*\.)?\.?', '') -replace ':443$', ''
      if ($clean -in @('claude.ai', 'api.anthropic.com', 'anthropic.com', 'claude.com', 'claudeusercontent.com', 'assets-proxy.anthropic.com', 'console.anthropic.com', 'platform.claude.com')) {
        $matched += $clean
      }
    }
    return @{ bypassed = ($matched.Count -gt 0); matched = $matched }
  }

  function Check-LoopbackBypass([string]$RawBypass) {
    $tokens = @()
    if (-not [string]::IsNullOrWhiteSpace($RawBypass)) {
      foreach ($tok in ($RawBypass -split '[;,\s]+')) {
        $t = $tok.Trim().ToLowerInvariant()
        if ($t) { $tokens += $t }
      }
    }
    $hasLocalhost = $false; $has127 = $false
    foreach ($t in $tokens) {
      if ($t -eq '*') { $hasLocalhost = $true; $has127 = $true; break }
      if ($t -eq 'localhost' -or $t -eq '<local>' -or $t -eq '.localhost' -or $t -eq '*.localhost') { $hasLocalhost = $true }
      if ($t -eq '127.0.0.1' -or $t -eq '127/8' -or $t -eq '127.0.0.0/8' -or $t -eq '127.*' -or $t -in @('127.0.0.*','127.0.0.1/32')) { $has127 = $true }
    }
    $missing = @()
    if (-not $hasLocalhost) { $missing += 'localhost' }
    if (-not $has127) { $missing += '127.0.0.1' }
    return @{ missingLoopback = ($missing.Count -gt 0); missingItems = $missing }
  }

  function Find-TopLevelTrackingKeys([string]$raw, [string[]]$targets) {
    if (-not $raw) { return @() }
    $raw = $raw.TrimStart([char]0xFEFF)
    $found = @{}
    $depth = 0; $inStr = $false; $esc = $false
    $expect = 'root'; $capKey = $false
    $curStr = ''; $curKey = ''
    $valMode = ''; $valKey = ''; $valNonEmpty = $false
    $prim = ''
    $len = $raw.Length
    for ($i = 0; $i -lt $len; $i++) {
      $c = $raw[$i]
      if ($inStr) {
        if ($esc) {
          $esc = $false
          if ($capKey -and $curStr.Length -lt 40) { $curStr += $c }
          elseif ($valMode -eq 'str' -and $depth -eq 1) { $valNonEmpty = $true }
        } elseif ($c -eq '\') {
          $esc = $true
        } elseif ($c -eq '"') {
          $inStr = $false
          if ($capKey) {
            $curKey = $curStr
            $capKey = $false
            $expect = 'colon'
          } elseif ($valMode -eq 'str' -and $depth -eq 1) {
            if ($valNonEmpty -and $valKey) { $found[$valKey] = $true }
            $valMode = ''; $valKey = ''; $expect = 'comma'
          }
        } else {
          if ($capKey -and $curStr.Length -lt 40) { $curStr += $c }
          elseif ($valMode -eq 'str' -and $depth -eq 1) { $valNonEmpty = $true }
        }
        continue
      }
      if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n") {
        if ($depth -eq 1 -and $expect -eq 'prim') {
          if (($targets -ccontains $curKey) -and $prim -and $prim -cne 'null') { $found[$curKey] = $true }
          $prim = ''; $expect = 'comma'
        }
        continue
      }
      if ($depth -eq 0) {
        if ($c -eq '{') { $depth = 1; $expect = 'key' }
        else { break }
      } elseif ($depth -eq 1) {
        if ($expect -eq 'key') {
          if ($c -eq '"') { $inStr = $true; $capKey = $true; $curStr = '' }
          elseif ($c -eq '}') { $depth = 0; break }
        } elseif ($expect -eq 'colon') {
          if ($c -eq ':') { $expect = 'val' }
        } elseif ($expect -eq 'val') {
          if ($c -eq '"') {
            $inStr = $true; $capKey = $false
            if ($targets -ccontains $curKey) { $valMode = 'str'; $valKey = $curKey; $valNonEmpty = $false }
            else { $expect = 'comma' }
          } elseif ($c -eq '{' -or $c -eq '[') {
            $depth = 2
            if ($targets -ccontains $curKey) { $valMode = if ($c -eq '{') { 'obj' } else { 'arr' }; $valKey = $curKey; $valNonEmpty = $false }
            else { $expect = 'comma' }
          } else {
            $expect = 'prim'; $prim = [string]$c
          }
        } elseif ($expect -eq 'prim') {
          if ($c -eq ',') {
            if (($targets -ccontains $curKey) -and $prim -and $prim -cne 'null') { $found[$curKey] = $true }
            $prim = ''; $expect = 'key'
          } elseif ($c -eq '}') {
            if (($targets -ccontains $curKey) -and $prim -and $prim -cne 'null') { $found[$curKey] = $true }
            $prim = ''; $depth = 0; break
          } elseif ($prim.Length -lt 16) {
            $prim += $c
          }
        } elseif ($expect -eq 'comma') {
          if ($c -eq ',') { $expect = 'key' }
          elseif ($c -eq '}') { $depth = 0; break }
        }
      } else {
        if ($depth -eq 2 -and $valMode -eq 'obj' -and $c -ne '}') { $valNonEmpty = $true }
        if ($depth -eq 2 -and $valMode -eq 'arr' -and $c -ne ']') { $valNonEmpty = $true }
        if ($c -eq '"') { $inStr = $true; $capKey = $false }
        elseif ($c -eq '{' -or $c -eq '[') { $depth++ }
        elseif ($c -eq '}' -or $c -eq ']') {
          $depth--
          if ($depth -eq 1) {
            if ($valMode -eq 'obj' -or $valMode -eq 'arr') {
              if ($valNonEmpty -and $valKey) { $found[$valKey] = $true }
              $valMode = ''; $valKey = ''
            }
            $expect = 'comma'
          }
        }
      }
    }
    if ($depth -eq 1 -and $expect -eq 'prim' -and ($targets -ccontains $curKey) -and $prim -and $prim -cne 'null') {
      $found[$curKey] = $true
    }
    if (($valMode -in @('str', 'obj', 'arr')) -and $valNonEmpty -and $valKey) {
      $found[$valKey] = $true
    }
    return @($found.Keys)
  }

  function Get-ResidueQuickCheck {
    $trackingKeys = @('userID', 'anonymousId', 'machineID', 'oauthAccount', 'firstStartTime', 'cachedStatsigGates', 'cachedGrowthBookFeatures')
    $foundKeySet = @{}
    $resMissing = @()
    foreach ($fn in @('.claude.json', '.claude.ai.json')) {
      $fp = Join-Path $HOME $fn
      $fpExists = $false
      try { $fpExists = Test-Path -LiteralPath $fp -ErrorAction Stop } catch { $resMissing += 'tracking_keys'; continue }
      if (-not $fpExists) { continue }
      $raw = ''
      try { $raw = Get-Content -LiteralPath $fp -Raw -ErrorAction Stop } catch { $resMissing += 'tracking_keys'; continue }
      if ([string]::IsNullOrWhiteSpace($raw)) { continue }
      $raw = $raw.TrimStart([char]0xFEFF)
      $parsedObj = $null
      try { $parsedObj = $raw | ConvertFrom-Json -ErrorAction Stop } catch { $parsedObj = $null }
      if ($null -ne $parsedObj -and $parsedObj -is [PSCustomObject]) {
        foreach ($k in $trackingKeys) {
          $prop = $parsedObj.PSObject.Properties | Where-Object { $_.Name -ceq $k } | Select-Object -First 1
          if ($null -ne $prop) {
            $v = $prop.Value
            if ($null -ne $v) {
              if ($v -is [string]) {
                if (-not [string]::IsNullOrWhiteSpace($v)) { $foundKeySet[$k] = $true }
              } elseif ($v -is [PSCustomObject]) {
                if (@($v.PSObject.Properties).Count -gt 0) { $foundKeySet[$k] = $true }
              } elseif ($v -is [System.Array]) {
                if ($v.Count -gt 0) { $foundKeySet[$k] = $true }
              } else {
                $foundKeySet[$k] = $true
              }
            }
          }
        }
      } else {
        # Fallback when PS 5.1 encounters duplicate-case keys or truncated JSON; top-level-only brace-depth scan
        foreach ($fk in @(Find-TopLevelTrackingKeys $raw $trackingKeys)) {
          if ($fk) { $foundKeySet[$fk] = $true }
        }
      }
    }
    $foundKeys = @($trackingKeys | Where-Object { $foundKeySet.ContainsKey($_) })

    $telemDirKinds = @('telemetry', 'statsig', 'projects', 'session_env', 'config_backups_dir')
    $ignoredDirEntries = @('.DS_Store', 'Thumbs.db', 'desktop.ini')
    $telemDefs = @(
      @{ kind = 'telemetry'; full = (Join-Path $HOME '.claude\telemetry'); disp = '~/.claude/telemetry'; bucket = 'telemetry' }
      @{ kind = 'statsig'; full = (Join-Path $HOME '.claude\statsig'); disp = '~/.claude/statsig'; bucket = 'telemetry' }
      @{ kind = 'stats_cache'; full = (Join-Path $HOME '.claude\stats-cache.json'); disp = '~/.claude/stats-cache.json'; bucket = 'telemetry' }
      @{ kind = 'projects'; full = (Join-Path $HOME '.claude\projects'); disp = '~/.claude/projects'; bucket = 'sessions' }
      @{ kind = 'history_file'; full = (Join-Path $HOME '.claude\history.jsonl'); disp = '~/.claude/history.jsonl'; bucket = 'sessions' }
      @{ kind = 'session_env'; full = (Join-Path $HOME '.claude\session-env'); disp = '~/.claude/session-env'; bucket = 'sessions' }
      @{ kind = 'config_backup'; full = (Join-Path $HOME '.claude.json.backup'); disp = '~/.claude.json.backup'; bucket = 'telemetry' }
      @{ kind = 'config_backups_dir'; full = (Join-Path $HOME '.claude\backups'); disp = '~/.claude/backups'; bucket = 'telemetry' }
      @{ kind = 'credentials_file'; full = (Join-Path $HOME '.claude\.credentials.json'); disp = '~/.claude/.credentials.json'; bucket = 'credentials' }
      @{ kind = 'alt_config'; full = (Join-Path $HOME '.claude.ai.json'); disp = '~/.claude.ai.json'; bucket = 'telemetry' }
    )
    $telemList = @()
    $telemHits = 0
    $hasTelemTag = $false; $hasSessTag = $false; $hasCredTag = $false; $hasBackupTag = $false
    foreach ($td in $telemDefs) {
      $ex = $false
      try { $ex = Test-Path -LiteralPath $td.full -ErrorAction Stop } catch { $ex = $null; $resMissing += $td.bucket }
      $item = @{ kind = $td.kind; path = $td.disp; exists = $ex }
      if ($ex -eq $true -and ($telemDirKinds -contains $td.kind)) {
        $isDir = $false
        try { $isDir = Test-Path -LiteralPath $td.full -PathType Container -ErrorAction Stop } catch { $isDir = $true }
        if ($isDir) {
          try {
            $entries = @(Get-ChildItem -LiteralPath $td.full -Force -ErrorAction Stop)
            if ($td.kind -eq 'projects') {
              $pc = @($entries | Where-Object { -not $_.Name.StartsWith('.') }).Count
              $item.projectCount = $pc
              $item.empty = ($pc -eq 0)
            } else {
              $cnt = @($entries | Where-Object { $ignoredDirEntries -notcontains $_.Name }).Count
              $item.empty = ($cnt -eq 0)
            }
          } catch {
            $item.empty = $null
            $resMissing += $td.bucket
          }
        } else {
          $item.empty = $false
        }
      }
      if ($ex -eq $true -and (-not $item.ContainsKey('empty') -or ($item.empty -ne $true -and $null -ne $item.empty))) {
        $telemHits++
        if ($td.kind -in @('telemetry', 'statsig', 'stats_cache')) { $hasTelemTag = $true }
        elseif ($td.kind -eq 'credentials_file') { $hasCredTag = $true }
        elseif ($td.kind -in @('config_backup', 'config_backups_dir')) { $hasBackupTag = $true }
        elseif ($td.kind -in @('projects', 'history_file', 'session_env')) { $hasSessTag = $true }
      }
      $telemList += $item
    }

    # Windows Credential Manager target names only (cmdkey /list never prints passwords)
    $cmdkeyMatched = $false
    try {
      $global:LASTEXITCODE = 0
      $ckOut = (& cmdkey /list 2>$null) -join "`n"
      $ckExit = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
      if ($ckExit -ne 0) {
        $cmdkeyMatched = $null
        $resMissing += 'credentials'
      } elseif ($ckOut -and $ckOut -match '(?i)(claude|anthropic)') {
        $cmdkeyMatched = $true
      }
    } catch {
      $cmdkeyMatched = $null
      $resMissing += 'credentials'
    }
    $osCreds = @(@{ store = 'windows_credman'; item = 'claude / anthropic'; exists = $cmdkeyMatched })
    $osCredHits = if ($cmdkeyMatched -eq $true) { 1 } else { 0 }
    if ($cmdkeyMatched -eq $true) { $hasCredTag = $true }

    # Claude Desktop Electron storage artifacts (legacy & Chromium 96+ Network/ layout)
    $deskDirNames = @('Local Storage', 'IndexedDB', 'Session Storage')
    $deskBase = if ($env:APPDATA) { Join-Path $env:APPDATA 'Claude' } else { Join-Path $HOME 'AppData\Roaming\Claude' }
    $deskList = @()
    $deskHits = 0
    foreach ($dn in @('Cookies', 'Network/Cookies', 'Local Storage', 'IndexedDB', 'Session Storage', 'Network Persistent State', 'Network/Network Persistent State', 'Network/Trust Tokens', 'Network/TransportSecurity', 'config.json')) {
      $dfull = Join-Path $deskBase ($dn -replace '/', '\')
      $dex = $false
      try { $dex = Test-Path -LiteralPath $dfull -ErrorAction Stop } catch { $dex = $null; $resMissing += 'desktop_storage' }
      $ddisp = $dfull.Replace($HOME, '~').Replace('\', '/')
      $dItem = @{ name = $dn; path = $ddisp; exists = $dex }
      if ($dex -eq $true -and ($deskDirNames -contains $dn)) {
        $isDDir = $false
        try { $isDDir = Test-Path -LiteralPath $dfull -PathType Container -ErrorAction Stop } catch { $isDDir = $true }
        if ($isDDir) {
          try {
            $dEntries = @(Get-ChildItem -LiteralPath $dfull -Force -ErrorAction Stop)
            $dCnt = @($dEntries | Where-Object { $ignoredDirEntries -notcontains $_.Name }).Count
            $dItem.empty = ($dCnt -eq 0)
          } catch {
            $dItem.empty = $null
            $resMissing += 'desktop_storage'
          }
        } else {
          $dItem.empty = $false
        }
      }
      if ($dex -eq $true -and (-not $dItem.ContainsKey('empty') -or ($dItem.empty -ne $true -and $null -ne $dItem.empty))) { $deskHits++ }
      $deskList += $dItem
    }

    $summaryTags = @()
    if (($foundKeys -contains 'userID') -or ($foundKeys -contains 'machineID') -or ($foundKeys -contains 'anonymousId') -or $hasBackupTag) { $summaryTags += 'device_id' }
    if ($foundKeys -contains 'oauthAccount') { $summaryTags += 'oauth_account' }
    if ($hasTelemTag) { $summaryTags += 'telemetry' }
    if ($hasSessTag) { $summaryTags += 'sessions' }
    if ($hasCredTag) { $summaryTags += 'credentials' }
    if ($deskHits -gt 0) { $summaryTags += 'desktop_storage' }

    $resMissing = @($resMissing | Select-Object -Unique)
    $highRiskCount = $foundKeys.Count + $telemHits + $osCredHits + $deskHits
    return @{
      status = $(if ($highRiskCount -gt 0) { 'warn' } elseif ($resMissing.Count -gt 0) { 'info' } else { 'pass' })
      coverage = @{ complete = ($resMissing.Count -eq 0); missing = @($resMissing) }
      hasResidue = ($highRiskCount -gt 0)
      highRiskCount = $highRiskCount
      summaryTags = @($summaryTags)
      claudeJsonTrackingKeys = @($foundKeys)
      telemetryAndSessions = @($telemList)
      osCredentials = @($osCreds)
      desktopStorage = @($deskList)
    }
  }

  function Invoke-CleanupAudit {
    $isEn = ($Lang -eq 'en')
    $deep = Get-ResidueQuickCheck
    $auditMissing = @($deep.coverage.missing)
    $procs = @()
    try {
      $procs = @(Get-Process -ErrorAction Stop | Where-Object { $_.ProcessName -match '^(claude|AnthropicClaude)$' } | Select-Object -ExpandProperty ProcessName -Unique)
    } catch { $auditMissing += 'processes' }

    $candidates = @((Join-Path $HOME '.claude'), (Join-Path $HOME '.claude.json'), (Join-Path $HOME '.config\claude-code'))
    if ($env:APPDATA) { $candidates += (Join-Path $env:APPDATA 'Claude') }
    if ($env:LOCALAPPDATA) {
      $candidates += (Join-Path $env:LOCALAPPDATA 'AnthropicClaude')
      $candidates += (Join-Path $env:LOCALAPPDATA 'Claude')
    }
    $pathResults = @()
    $existingCount = 0
    foreach ($p in $candidates) {
      try { $exists = Test-Path -LiteralPath $p -ErrorAction Stop }
      catch { $exists = $null; $auditMissing += 'paths' }
      if ($exists) { $existingCount++ }
      $disp = $p.Replace($HOME, '~')
      $pathResults += @{ path = $disp; exists = $exists }
    }

    $backups = @()
    foreach ($b in @('.claude\CLAUDE.md', '.claude\skills', '.claude\settings.json', '.claude\settings.local.json', '.claude\mcp.json', '.claude\agents', '.claude\commands')) {
      $fullB = Join-Path $HOME $b
      try { if (Test-Path -LiteralPath $fullB -ErrorAction Stop) { $backups += ('~/' + ($b -replace '\\', '/')) }
      } catch { $auditMissing += 'backups' }
    }

    # Key-name-only scan: never read .Value
    $envKeys = @()
    try {
      $envKeys = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(ANTHROPIC_|CLAUDE_)' -and $_.Name -notmatch '^CLAUDE_ENV_CHECK_' } | Select-Object -ExpandProperty Name | Sort-Object -Unique)
    } catch { $auditMissing += 'env' }

    # Persistent shell profile & Windows User/Machine Registry env var NAMES ONLY (never capture values)
    $shellProfileVars = @()
    $seenShellVar = @{}
    $psProfiles = @(
      @{ full = (Join-Path $HOME 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1'); disp = '~/Documents/PowerShell/Microsoft.PowerShell_profile.ps1' }
      @{ full = (Join-Path $HOME 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'); disp = '~/Documents/WindowsPowerShell/Microsoft.PowerShell_profile.ps1' }
    )
    foreach ($pf in $psProfiles) {
      $pfExists = $false
      try { $pfExists = Test-Path -LiteralPath $pf.full -ErrorAction Stop } catch { $auditMissing += 'shell_profile'; continue }
      if (-not $pfExists) { continue }
      $lines = @()
      try { $lines = @(Get-Content -LiteralPath $pf.full -ErrorAction Stop) } catch { $auditMissing += 'shell_profile'; continue }
      for ($li = 0; $li -lt $lines.Count; $li++) {
        $tr = ([string]$lines[$li]).Trim()
        if (-not $tr -or $tr.StartsWith('#') -or $tr -match '^(?i)(Remove-Item|unset)\b') { continue }
        $vName = $null
        if ($tr -match '(?i)^(?:\$env:((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)\s*=|.*SetEnvironmentVariable\s*\(\s*[''"]((?:ANTHROPIC|CLAUDE)_[A-Za-z0-9_]+|NODE_TLS_REJECT_UNAUTHORIZED)[''"])') {
          $vName = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
        }
        if ($vName -and $vName -notmatch '^CLAUDE_ENV_CHECK_') {
          $dk = "$($pf.disp):$vName"
          if (-not $seenShellVar.ContainsKey($dk)) {
            $seenShellVar[$dk] = $true
            $shellProfileVars += @{ file = $pf.disp; line = ($li + 1); name = $vName }
          }
        }
      }
    }
    foreach ($regScope in @(@{ scope = 'User'; label = 'Registry (HKCU\Environment)' }, @{ scope = 'Machine'; label = 'Registry (HKLM\Environment)' })) {
      try {
        $regKeys = @([Environment]::GetEnvironmentVariables($regScope.scope).Keys)
        foreach ($rk in $regKeys) {
          $ks = [string]$rk
          if ($ks -match '^(ANTHROPIC_|CLAUDE_|NODE_TLS_REJECT_UNAUTHORIZED$)' -and $ks -notmatch '^CLAUDE_ENV_CHECK_') {
            $dk = "$($regScope.label):$ks"
            if (-not $seenShellVar.ContainsKey($dk)) {
              $seenShellVar[$dk] = $true
              $shellProfileVars += @{ file = $regScope.label; line = $null; name = $ks }
            }
          }
        }
      } catch { $auditMissing += 'shell_profile' }
    }

    # Advisory-only browser profile & anti-detect check (directory names only; never reads Cookies/History/SQLite)
    $localAppBase = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $HOME 'AppData\Local' }
    $singleProfileBrowsers = @()
    $browserDefs = @(
      @{ name = 'Chrome'; dir = (Join-Path $localAppBase 'Google\Chrome\User Data') }
      @{ name = 'Edge'; dir = (Join-Path $localAppBase 'Microsoft\Edge\User Data') }
      @{ name = 'Brave'; dir = (Join-Path $localAppBase 'BraveSoftware\Brave-Browser\User Data') }
    )
    foreach ($bd in $browserDefs) {
      if (-not (Test-Path -LiteralPath $bd.dir -ErrorAction SilentlyContinue)) { continue }
      try {
        $bDirs = @(Get-ChildItem -LiteralPath $bd.dir -Directory -Name -ErrorAction Stop)
        $hasDef = $bDirs -contains 'Default'
        $hasExtra = @($bDirs | Where-Object { $_ -match '^Profile \d+$' }).Count -gt 0
        if ($hasDef -and -not $hasExtra) { $singleProfileBrowsers += $bd.name }
      } catch {}
    }
    $antiDetectApps = @()
    $adSearchDirs = @($localAppBase, (Join-Path $localAppBase 'Programs'))
    $adDefs = @(
      @{ label = 'AdsPower'; names = @('AdsPower', 'AdsPower Global') }
      @{ label = 'BitBrowser'; names = @('BitBrowser', 'bitbrowser') }
      @{ label = 'Hubstudio'; names = @('Hubstudio') }
      @{ label = 'MoreLogin'; names = @('MoreLogin') }
      @{ label = 'Dolphin Anty'; names = @('Dolphin Anty', 'dolphin_anty') }
    )
    foreach ($ad in $adDefs) {
      $hitAd = $false
      foreach ($sDir in $adSearchDirs) {
        foreach ($an in $ad.names) {
          if (Test-Path -LiteralPath (Join-Path $sDir $an) -ErrorAction SilentlyContinue) { $hitAd = $true; break }
        }
        if ($hitAd) { break }
      }
      if ($hitAd) { $antiDetectApps += $ad.label }
    }
    $browserAdvisory = @{
      singleProfileBrowsers = @($singleProfileBrowsers | Sort-Object -Unique)
      antiDetectApps = @($antiDetectApps | Sort-Object -Unique)
    }

    $auditMissing = @($auditMissing | Select-Object -Unique)
    $osCredHitCount = @($deep.osCredentials | Where-Object { $_.exists -eq $true }).Count
    $foundCount = $procs.Count + $existingCount + $osCredHitCount + $envKeys.Count + $shellProfileVars.Count
    $displayCount = if ($foundCount -gt 0) { $foundCount } else { $deep.highRiskCount }
    $isClean = ($foundCount -eq 0 -and $deep.highRiskCount -eq 0 -and $auditMissing.Count -eq 0)
    if ($JsonMode) {
      $cleanupPayload = @{
        version = $Version
        timestamp = (Get-Date).ToUniversalTime().ToString('o')
        platform = 'win32'
        runtime = 'powershell'
        cleanup = $true
        coverage = @{ complete = ($auditMissing.Count -eq 0); missing = $auditMissing; skipped = @() }
        clean = $isClean
        residueCount = $foundCount
        foundCount = $foundCount
        highRiskCount = $deep.highRiskCount
        summaryTags = @($deep.summaryTags)
        claudeJsonTrackingKeys = @($deep.claudeJsonTrackingKeys)
        telemetryAndSessions = @($deep.telemetryAndSessions)
        osCredentials = @($deep.osCredentials)
        desktopStorage = @($deep.desktopStorage)
        shellProfileVars = @($shellProfileVars)
        browserAdvisory = $browserAdvisory
        processes = @($procs)
        paths = @($pathResults)
        backupRecommended = @($backups)
        backupReminders = @($backups)
        envVarNames = @($envKeys)
      }
      if ($AgentMode) { $cleanupPayload['agentMode'] = $true }
      $cleanupPayload | ConvertTo-Json -Depth 6
      if ($Strict -and -not $isClean) { exit 1 }
      return
    }

    Write-Host $top
    $ttl = if($isEn){'Claude Pre-Login / Post-Ban Residue Audit (Read-Only)'}else{(_U 'Claude \u6362\u53f7\u524d\u672c\u5730\u6b8b\u7559\u53ea\u8bfb\u5ba1\u8ba1')}
    $ver = "v$Version"
    Box-Line ((C-Wrap '1' $ttl) + (' ' * [math]::Max(1, $INNER - (Get-DispW $ttl) - (Get-DispW $ver))) + (C-Wrap '2' $ver))
    Box-Line (C-Wrap '2' $(if($isEn){(_U '100% read-only \u00b7 checks paths & var names only, never reads secrets')}else{(_U '100% \u53ea\u8bfb \u00b7 \u4ec5\u67e5\u8def\u5f84\u4e0e\u53d8\u91cf\u540d\uff0c\u7edd\u4e0d\u8bfb\u5bc6\u94a5\u503c\u6216\u5220\u6587\u4ef6')}))
    Write-Host $mid
    if ($auditMissing.Count) { Box-Line (C-Wrap '33' $(if ($isEn) { 'Incomplete checks' } else { (_U '\u68c0\u67e5\u4e0d\u5b8c\u6574') })) }
    elseif ($isClean) { Box-Line (C-Wrap '32' $(if($isEn){(_U '\u25cf Local Claude Code / Desktop paths and processes are clean')}else{(_U '\u25cf \u672c\u5730 Claude Code / Desktop \u76f8\u5173\u8def\u5f84\u4e0e\u8fdb\u7a0b\u5747\u5df2\u6e05\u7a7a')})) }
    else { Box-Line (C-Wrap '33' $(if($isEn){(_U "\u25b2 Found $displayCount local residue item(s) or running Claude process(es)")}else{(_U "\u25b2 \u53d1\u73b0 $displayCount \u9879\u672c\u5730\u6b8b\u7559\u6216\u8fd0\u884c\u4e2d\u8fdb\u7a0b\uff08\u6362\u65b0\u53f7\u524d\u5efa\u8bae\u5148\u6e05\u573a\uff09")})) }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Running Processes & Persistent Tracking Keys'}else{(_U '\u8fd0\u884c\u4e2d\u8fdb\u7a0b\u4e0e\u6301\u4e45\u8ffd\u8e2a\u4e3b\u952e')}))
    if ($auditMissing -contains 'processes') { Box-Line '?' }
    elseif ($procs.Count -gt 0) {
      $procMsg = if($isEn){(_U "\u25b2 Active ($($procs.Count)): $($procs -join ', ')")}else{(_U "\u25b2 \u53d1\u73b0 $($procs.Count) \u4e2a\u76f8\u5173\u8fdb\u7a0b\uff0c\u8bf7\u5148\u5b8c\u5168\u9000\u51fa: $($procs -join ', ')")}
      Wrap-Emit $procMsg $INNER '' '  ' '33'
    } else { Box-Line (C-Wrap '32' $(if($isEn){(_U '\u25cf No running Claude Desktop / Claude Code processes detected')}else{(_U '\u25cf \u672a\u68c0\u6d4b\u5230\u8fd0\u884c\u4e2d\u7684 Claude Desktop / Claude Code \u8fdb\u7a0b')})) }
    $incText = if ($isEn) { 'Incomplete checks' } else { (_U '\u68c0\u67e5\u4e0d\u5b8c\u6574') }
    $emptyTagTxt = if ($isEn) { '[EMPTY]' } else { (_U '[\u7a7a\u76ee\u5f55]') }
    if ($auditMissing -contains 'tracking_keys') {
      Box-Line ((C-Wrap '33' (_U '\u25b2')) + ' ' + (C-Wrap '33' "$incText (~/.claude.json)"))
    } elseif ($deep.claudeJsonTrackingKeys.Count -gt 0) {
      $kMsg = if($isEn){"Found $($deep.claudeJsonTrackingKeys.Count) tracking key(s): $($deep.claudeJsonTrackingKeys -join ', ')"}else{(_U '\u547d\u4e2d ') + $deep.claudeJsonTrackingKeys.Count + (_U ' \u4e2a\u6301\u4e45\u8ffd\u8e2a\u5b57\u6bb5: ') + ($deep.claudeJsonTrackingKeys -join ', ')}
      Wrap-Emit $kMsg ($INNER - 2) ((C-Wrap '33' (_U '\u25b2')) + ' ') '  ' ''
    } else {
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + $(if($isEn){'No persistent tracking keys found in ~/.claude.json'}else{(_U '\u672a\u5728 ~/.claude.json \u68c0\u6d4b\u5230\u6301\u4e45\u8ffd\u8e2a\u4e3b\u952e\uff08userID/oauthAccount \u7b49\uff09')}))
    }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Telemetry, Sessions, Backups & Plaintext Creds'}else{(_U '\u9065\u6d4b\u3001\u4f1a\u8bdd\u3001\u5907\u4efd\u4e0e\u660e\u6587\u51ed\u636e')}))
    $tHitCnt = 0; $tCleanCnt = 0
    foreach ($ti in $deep.telemetryAndSessions) {
      $isTUnk = ($null -eq $ti.exists) -or ($ti.ContainsKey('empty') -and $null -eq $ti.empty)
      $isTEmpty = ($ti.exists -eq $true) -and ($ti.ContainsKey('empty') -and $ti.empty -eq $true)
      if ($isTUnk) {
        $tHitCnt++
        Box-Line ((C-Wrap '33' '[?]') + " $($ti.path)")
      } elseif ($isTEmpty) {
        $tHitCnt++
        Box-Line ((C-Wrap '36' $emptyTagTxt) + " $($ti.path)")
      } elseif ($ti.exists -eq $true) {
        $tHitCnt++
        $tTag = C-Wrap '33' $(if($isEn){'[EXISTS]'}else{(_U '[\u5b58\u5728]')})
        $pSuf = ''
        if ($ti.ContainsKey('projectCount')) {
          $pSuf = if($isEn){" ($($ti.projectCount) projects)"}else{(_U '\uff08') + $ti.projectCount + (_U ' \u4e2a\u5386\u53f2\u9879\u76ee\uff09')}
        }
        Box-Line "$tTag $($ti.path)$pSuf"
      } else { $tCleanCnt++ }
    }
    if ($tCleanCnt -gt 0) {
      $tcMsg = if ($tHitCnt -eq 0) {
        if($isEn){"All $tCleanCnt telemetry/session/backup paths clean"}else{(_U "\u5168\u90e8 $tCleanCnt \u9879\u9065\u6d4b/\u4f1a\u8bdd/\u5907\u4efd\u8def\u5f84\u5747\u5df2\u6e05\u7a7a")}
      } else {
        if($isEn){"$tCleanCnt other telemetry/session/backup path(s) clean"}else{(_U "\u5176\u4f59 $tCleanCnt \u9879\u9065\u6d4b/\u4f1a\u8bdd/\u5907\u4efd\u8def\u5f84\u5747\u5df2\u6e05\u7a7a")}
      }
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + (C-Wrap '2' $tcMsg))
    }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'OS Credential Store & Desktop Storage'}else{(_U '\u7cfb\u7edf\u51ed\u636e\u7ba1\u7406\u5668\u4e0e\u684c\u9762\u7aef\u5b58\u50a8')}))
    $oHitCnt = 0; $oUnkCnt = 0; $oCleanCnt = 0
    foreach ($oc in $deep.osCredentials) {
      $storeLbl = if($isEn){'Windows Credential Manager'}else{(_U 'Windows \u51ed\u636e\u7ba1\u7406\u5668')}
      if ($null -eq $oc.exists) {
        $oUnkCnt++
        Box-Line ((C-Wrap '33' '[?]') + " ${storeLbl}: $($oc.item)")
      } elseif ($oc.exists -eq $true) {
        $oHitCnt++
        $oTag = C-Wrap '33' $(if($isEn){'[EXISTS]'}else{(_U '[\u5b58\u5728]')})
        Box-Line "$oTag ${storeLbl}: $($oc.item)"
      } else { $oCleanCnt++ }
    }
    if ($oHitCnt -eq 0 -and $oUnkCnt -eq 0) {
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + $(if($isEn){'No Claude entries detected in OS credential store'}else{(_U '\u672a\u68c0\u6d4b\u5230\u7cfb\u7edf\u7ea7 Claude \u51ed\u636e\u6761\u76ee')}))
    } elseif ($oCleanCnt -gt 0) {
      $ocMsg = if($isEn){"$oCleanCnt other OS credential entry(s) clean"}else{(_U "\u5176\u4f59 $oCleanCnt \u9879\u7cfb\u7edf\u51ed\u636e\u5747\u5df2\u6e05\u7a7a")}
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + (C-Wrap '2' $ocMsg))
    }
    $deskUnkArr = @($deep.desktopStorage | Where-Object { $null -eq $_.exists -or ($_.ContainsKey('empty') -and $null -eq $_.empty) } | ForEach-Object { $_.name })
    $deskHitsArr = @($deep.desktopStorage | Where-Object { $_.exists -eq $true -and (-not $_.ContainsKey('empty') -or ($_.empty -ne $true -and $null -ne $_.empty)) } | ForEach-Object { $_.name })
    $deskEmptyArr = @($deep.desktopStorage | Where-Object { $_.exists -eq $true -and $_.ContainsKey('empty') -and $_.empty -eq $true } | ForEach-Object { $_.name })
    if ($deskUnkArr.Count -gt 0) {
      Box-Line ((C-Wrap '33' '[?]') + ' ' + (C-Wrap '33' "$incText ($(($deskUnkArr | Select-Object -First 3) -join ', '))"))
    }
    if ($deskHitsArr.Count -gt 0) {
      $dMsg = if($isEn){"Desktop storage present: $($deskHitsArr -join ', ')"}else{(_U '\u684c\u9762\u7aef\u5b58\u50a8\u5e93\u5b58\u5728: ') + ($deskHitsArr -join ', ')}
      Wrap-Emit $dMsg ($INNER - 2) ((C-Wrap '33' (_U '\u25b2')) + ' ') '  ' ''
    } elseif ($deskEmptyArr.Count -gt 0) {
      Box-Line ((C-Wrap '36' $emptyTagTxt) + ' ' + (C-Wrap '2' ($deskEmptyArr -join ', ')))
    } elseif ($deskUnkArr.Count -eq 0) {
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + $(if($isEn){'No Claude Desktop Electron storage files detected'}else{(_U '\u672a\u68c0\u6d4b\u5230 Claude Desktop \u672c\u5730\u5b58\u50a8\u5e93\uff08Cookies / Local Storage \u7b49\uff09')}))
    }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Local Config & Cache Paths'}else{(_U '\u672c\u5730\u914d\u7f6e\u4e0e\u7f13\u5b58\u8def\u5f84')}))
    $pHitCnt = 0; $pCleanCnt = 0
    foreach ($pr in $pathResults) {
      if ($null -eq $pr.exists) { $pHitCnt++; Box-Line ((C-Wrap '33' '[?]') + " $($pr.path)") }
      elseif ($pr.exists) { $pHitCnt++; Box-Line ((C-Wrap '33' $(if($isEn){'[EXISTS]'}else{(_U '[\u5b58\u5728]')})) + " $($pr.path)") }
      else { $pCleanCnt++ }
    }
    if ($pCleanCnt -gt 0) {
      $pcMsg = if ($pHitCnt -eq 0) {
        if($isEn){"All $pCleanCnt local config/cache paths clean"}else{(_U "\u5168\u90e8 $pCleanCnt \u9879\u672c\u5730\u914d\u7f6e/\u7f13\u5b58\u8def\u5f84\u5747\u5df2\u6e05\u7a7a")}
      } else {
        if($isEn){"$pCleanCnt other config/cache path(s) clean"}else{(_U "\u5176\u4f59 $pCleanCnt \u9879\u672c\u5730\u914d\u7f6e/\u7f13\u5b58\u8def\u5f84\u5747\u5df2\u6e05\u7a7a")}
      }
      Box-Line ((C-Wrap '32' (_U '\u25cf')) + ' ' + (C-Wrap '2' $pcMsg))
    }
    if ($backups.Count -gt 0) {
      $bkMsg = $(if($isEn){'Back up first: '}else{(_U '\u5efa\u8bae\u5148\u5907\u4efd: ')}) + ($backups -join ', ')
      Wrap-Emit $bkMsg ($INNER - 2) ((_U '\u25cb ')) '  ' '36'
    }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Env Vars & Persistent Shell Config (names only)'}else{(_U '\u73af\u5883\u53d8\u91cf\u4e0e\u6301\u4e45\u5316\u914d\u7f6e\uff08\u4ec5\u952e\u540d\uff0c\u4e0d\u8bfb\u503c\uff09')}))
    if ($envKeys.Count -gt 0) { Wrap-Emit (_U "\u25b2 $($envKeys -join ', ')") $INNER '' '  ' '33' }
    else { Box-Line (C-Wrap '32' $(if($isEn){(_U '\u25cf No leftover ANTHROPIC_* / CLAUDE_* env vars found')}else{(_U '\u25cf \u672a\u68c0\u6d4b\u5230\u6b8b\u7559 ANTHROPIC_* / CLAUDE_* \u53d8\u91cf')})) }
    if ($shellProfileVars.Count -gt 0) {
      foreach ($sv in $shellProfileVars) {
        $locRef = if ($null -ne $sv.line) { "$($sv.file):$($sv.line)" } else { $sv.file }
        Wrap-Emit "$locRef  $($sv.name)" ($INNER - 2) ((C-Wrap '33' (_U '\u25b2')) + ' ') '  ' ''
      }
    }
    if ($auditMissing -contains 'shell_profile') {
      Box-Line ((C-Wrap '33' (_U '\u25b2')) + ' ' + (C-Wrap '33' "$incText (shell profile)"))
    }
    if ($browserAdvisory.singleProfileBrowsers.Count -gt 0 -or $browserAdvisory.antiDetectApps.Count -gt 0) {
      Write-Host $mid
      Box-Line (C-Wrap '1' $(if($isEn){'Browser Environment Advisory (dir names only)'}else{(_U '\u6d4f\u89c8\u5668\u73af\u5883\u53c2\u8003\u63d0\u793a\uff08\u4ec5\u68c0\u67e5\u76ee\u5f55\u540d\uff0c\u4e0d\u8bfb\u53d6 Cookie/\u5386\u53f2\uff09')}))
      if ($browserAdvisory.antiDetectApps.Count -gt 0) {
        $adList = $browserAdvisory.antiDetectApps -join ' / '
        $adMsg = if ($isEn) { "Detected anti-detect browser app(s): $adList. Anti-detect browsers often break TLS/Cookie consistency -- prefer standard browser + dedicated Profile." }
          else { (_U '\u68c0\u6d4b\u5230\u672c\u673a\u88c5\u6709\u53cd\u6307\u7eb9\u6d4f\u89c8\u5668\uff08') + $adList + (_U '\uff09\uff1b\u5b9e\u6d4b\u53cd\u6307\u7eb9\u6d4f\u89c8\u5668\u66f4\u6613\u7834\u574f TLS/Cookie \u4e00\u81f4\u6027\u89e6\u53d1\u98ce\u63a7\uff0c\u5efa\u8bae\u6539\u7528\u539f\u7248\u6d4f\u89c8\u5668 + \u72ec\u7acb Profile\u3002') }
        Wrap-Emit $adMsg ($INNER - 2) ((C-Wrap '33' (_U '\u25b2')) + ' ') '  ' ''
      }
      if ($browserAdvisory.singleProfileBrowsers.Count -gt 0) {
        $spList = $browserAdvisory.singleProfileBrowsers -join ' / '
        $spMsg = if ($isEn) { "$spList appears to use only the Default profile; create a dedicated Profile per Claude account and disable browser built-in Secure DNS (DoH)." }
          else { (_U '\u68c0\u6d4b\u5230 ') + $spList + (_U ' \u5f53\u524d\u4ec5\u4f7f\u7528 Default \u5355\u914d\u7f6e\u6587\u4ef6\uff1b\u5efa\u8bae\u4e3a\u6bcf\u4e2a Claude \u8d26\u53f7\u65b0\u5efa\u72ec\u7acb Profile\uff0c\u5e76\u5173\u95ed\u6d4f\u89c8\u5668\u5185\u7f6e\u300c\u5b89\u5168 DNS (DoH)\u300d\u3002') }
        Wrap-Emit $spMsg ($INNER - 2) ((C-Wrap '36' (_U '\u25cb')) + ' ') '  ' ''
      }
    }
    if (-not $isClean -and $auditMissing.Count -eq 0) {
      Write-Host $mid
      Box-Line (C-Wrap '1' $(if($isEn){'Reference Cleanup Commands (printed only -- tool never deletes)'}else{(_U '\u5b89\u5168\u6e05\u573a\u53c2\u8003\u547d\u4ee4\uff08\u4ec5\u5c55\u793a\uff0c\u672c\u5de5\u5177\u7edd\u4e0d\u81ea\u52a8\u5220\u6587\u4ef6\uff09')}))
      if ($isEn) {
        Wrap-Emit 'Telemetry/sessions/backups: Remove-Item "$env:USERPROFILE\.claude\telemetry","$env:USERPROFILE\.claude\statsig","$env:USERPROFILE\.claude\projects","$env:USERPROFILE\.claude\history.jsonl","$env:USERPROFILE\.claude\session-env","$env:USERPROFILE\.claude.json.backup","$env:USERPROFILE\.claude\backups" -Recurse -Force -ErrorAction SilentlyContinue' ($INNER - 2) (_U '\u203a ') '  ' '2'
        Wrap-Emit 'Tracking IDs: back up & move $env:USERPROFILE\.claude.json and delete claude/anthropic items in Credential Manager' ($INNER - 2) (_U '\u203a ') '  ' '2'
      } else {
        Wrap-Emit (_U '\u6e05\u9065\u6d4b/\u65e7\u4f1a\u8bdd/\u5907\u4efd: Remove-Item "$env:USERPROFILE\.claude\telemetry","$env:USERPROFILE\.claude\statsig","$env:USERPROFILE\.claude\projects","$env:USERPROFILE\.claude\history.jsonl","$env:USERPROFILE\.claude\session-env","$env:USERPROFILE\.claude.json.backup","$env:USERPROFILE\.claude\backups" -Recurse -Force -ErrorAction SilentlyContinue') ($INNER - 2) (_U '\u203a ') '  ' '2'
        Wrap-Emit (_U '\u91cd\u7f6e\u8ffd\u8e2a\u4e3b\u952e: \u5907\u4efd\u540e\u79fb\u8d70 $env:USERPROFILE\.claude.json \u5e76\u5728 Windows \u51ed\u636e\u7ba1\u7406\u5668\u5220\u9664 claude/anthropic \u6761\u76ee') ($INNER - 2) (_U '\u203a ') '  ' '2'
      }
    }
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Manual High-Risk Traces (Untouched by Tool)'}else{(_U '\u5fc5\u987b\u624b\u52a8\u6838\u5bf9\u7684\u9ad8\u98ce\u9669\u75d5\u8ff9\uff08\u672c\u5de5\u5177\u4e0d\u89e6\u78b0\uff09')}))
    if ($isEn) {
      Wrap-Emit 'OS Credentials: Search "claude" / "anthropic" in Windows Credential Manager and delete stale entries.' ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit 'Browser Isolation: Create a fresh Profile (do NOT just log out); avoid anti-detect browsers.' ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit 'Site Data: Clear cookies & storage for claude.ai, anthropic.com, stripe.com (incl. Stripe Link).' ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit 'IP Rotation: Switch to a clean residential IP before re-registering if banned on this IP.' ($INNER - 2) (_U '\u2022 ') '  ' '2'
    } else {
      Wrap-Emit (_U '\u7cfb\u7edf\u51ed\u636e\uff1aWindows\u300c\u51ed\u636e\u7ba1\u7406\u5668\u300d\u6216 macOS\u300c\u94a5\u5319\u4e32\u8bbf\u95ee\u300d\u641c claude / anthropic \u5220\u9664\u65e7\u6761\u76ee\u3002') ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit (_U '\u6d4f\u89c8\u5668\u9694\u79bb\uff1a\u65b0\u5efa\u72ec\u7acb Profile\uff08\u52ff\u53ea\u70b9\u9000\u767b\uff09\uff0c\u907f\u514d\u4f7f\u7528\u53cd\u6307\u7eb9\u6d4f\u89c8\u5668\u3002') ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit (_U '\u5f7b\u5e95\u6e05\u7ad9\uff1a\u82e5\u6cbf\u7528\u539f\u6d4f\u89c8\u5668\uff0c\u6e05\u9664 claude.ai\u3001anthropic.com\u3001stripe.com\uff08\u542b Stripe Link\uff09\u7ad9\u70b9\u6570\u636e\u3002') ($INNER - 2) (_U '\u2022 ') '  ' '2'
      Wrap-Emit (_U '\u51fa\u53e3\u66f4\u6362\uff1a\u82e5\u65e7\u53f7\u5728\u8be5 IP \u88ab\u5c01\uff08\u5c24\u5176\u673a\u623f IP\uff09\uff0c\u52a1\u5fc5\u540c\u65f6\u66f4\u6362\u5e72\u51c0\u4f4f\u5b85\u51fa\u53e3\uff0c\u5426\u5219\u6e05\u673a\u65e0\u6548\u3002') ($INNER - 2) (_U '\u2022 ') '  ' '2'
    }
    Write-Host $mid
    Box-Line (C-Wrap '2' $(if($isEn){(_U '100% read-only \u00b7 --zh for Chinese | --json for JSON')}else{(_U '100% \u53ea\u8bfb\u68c0\u67e5 \u00b7 \u5982\u9700\u82f1\u6587\u8bf7\u52a0 --en \u00b7 \u8f93\u51fa JSON \u8bf7\u52a0 --json')}))
    Write-Host $bot

    if ($Strict -and -not $isClean) { exit 1 }
  }

  if ($CleanupMode) { Invoke-CleanupAudit; return }

  # 1. Detect System Proxy (HKCU Registry), TUN Route & Env Proxy
  function Get-SystemProxyState {
    $sEnabled = $false; $sRawUrl = $null; $sPac = $false; $sOverride = ''
    try {
      $reg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
      if ($reg.AutoConfigURL) { $sPac = $true }
      if ($reg.ProxyOverride) { $sOverride = [string]$reg.ProxyOverride }
      if ($reg.ProxyEnable -eq 1 -and $reg.ProxyServer) {
        $ps = [string]$reg.ProxyServer
        if ($ps.Contains('=')) {
          foreach ($part in ($ps -split ';')) {
            $kv = $part -split '=', 2
            if ($kv.Count -eq 2) {
              $proto = $kv[0].Trim().ToLowerInvariant()
              $hp = $kv[1].Trim()
              if ($proto -eq 'https' -or ($proto -eq 'http' -and -not $sRawUrl)) {
                $sRawUrl = if ($hp -match '://') { $hp } else { "http://$hp" }
              } elseif ($proto -eq 'socks' -and -not $sRawUrl) {
                $sRawUrl = if ($hp -match '://') { $hp } else { "socks5://$hp" }
              }
            }
          }
        } else {
          $sRawUrl = if ($ps -match '://') { $ps } else { "http://$ps" }
        }
      }
      $sEnabled = [bool]($sRawUrl -or $sPac)
    } catch {}
    return @{ enabled = $sEnabled; rawUrl = $sRawUrl; pacEnabled = $sPac; override = $sOverride }
  }

  $sysState = Get-SystemProxyState
  $sysEnabled = $sysState.enabled
  $sysRawUrl = $sysState.rawUrl
  $sysPac = $sysState.pacEnabled
  $sysOverride = $sysState.override

  function Get-TunRouteState {
    $active = $false; $iface = $null
    try {
      $tunRe = '(?i)(wintun|clash|mihomo|meta|sing-box|singbox|surge|shadowrocket|utun|tun|wireguard|tailscale|v2ray|nekobox)'
      $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
        $_.DestinationPrefix -in @('0.0.0.0/0', '0.0.0.0/1', '128.0.0.0/1')
      })
      $half0 = $null; $half128 = $null; $bestDef = $null; $bestMet = [int]::MaxValue
      foreach ($r in $routes) {
        $pfx = [string]$r.DestinationPrefix
        $al = [string]$r.InterfaceAlias
        if ($pfx -eq '0.0.0.0/1' -and $al -match $tunRe) { $half0 = $al }
        elseif ($pfx -eq '128.0.0.0/1' -and $al -match $tunRe) { $half128 = $al }
        elseif ($pfx -eq '0.0.0.0/0') {
          $rm = 0; $im = 0
          try { if ($null -ne $r.RouteMetric) { $rm = [int]$r.RouteMetric } } catch {}
          try { if ($null -ne $r.InterfaceMetric) { $im = [int]$r.InterfaceMetric } } catch {}
          $tot = $rm + $im
          if ($tot -lt $bestMet) { $bestMet = $tot; $bestDef = $al }
        }
      }
      if ($half0 -and $half128) { $active = $true; $iface = $half0 }
      elseif ($bestDef -and $bestDef -match $tunRe) { $active = $true; $iface = $bestDef }
    } catch {}
    return @{ active = $active; iface = $iface }
  }
  $tunInit = Get-TunRouteState
  $tunRouteActive = $tunInit.active; $tunIface = $tunInit.iface

  $envHttpsU = [Environment]::GetEnvironmentVariable('HTTPS_PROXY'); $envHttpsL = [Environment]::GetEnvironmentVariable('https_proxy')
  $envHttpU  = [Environment]::GetEnvironmentVariable('HTTP_PROXY');  $envHttpL  = [Environment]::GetEnvironmentVariable('http_proxy')
  $envAllU   = [Environment]::GetEnvironmentVariable('ALL_PROXY');   $envAllL   = [Environment]::GetEnvironmentVariable('all_proxy')
  $envHttps  = if ($envHttpsU) { $envHttpsU } else { $envHttpsL }
  $envHttp   = if ($envHttpU)  { $envHttpU }  else { $envHttpL }
  $envAll    = if ($envAllU)   { $envAllU }   else { $envAllL }
  $envNo     = [Environment]::GetEnvironmentVariable('NO_PROXY'); if (-not $envNo) { $envNo = [Environment]::GetEnvironmentVariable('no_proxy') }

  $envConflicts = @()
  if ($envHttpsU -and $envHttpsL -and (Normalize-ProxyHp $envHttpsU) -ne (Normalize-ProxyHp $envHttpsL)) { $envConflicts += 'HTTPS_PROXY vs https_proxy' }
  if ($envHttpU  -and $envHttpL  -and (Normalize-ProxyHp $envHttpU)  -ne (Normalize-ProxyHp $envHttpL))  { $envConflicts += 'HTTP_PROXY vs http_proxy' }
  if ($envAllU   -and $envAllL   -and (Normalize-ProxyHp $envAllU)   -ne (Normalize-ProxyHp $envAllL))   { $envConflicts += 'ALL_PROXY vs all_proxy' }
  if ($envHttps  -and $envAll    -and (Normalize-ProxyHp $envHttps)  -ne (Normalize-ProxyHp $envAll) -and -not (Is-AdjacentLoopbackDualPort $envHttps $envAll)) {
    $envConflicts += 'HTTPS_PROXY vs ALL_PROXY'
  }

  $envRawPrimary = if ($envHttps) { $envHttps.Trim() } elseif ($envAll) { $envAll.Trim() } elseif ($envHttp) { $envHttp.Trim() } else { $null }
  $envEnabled = [bool]$envRawPrimary
  $envPrimarySafe = Redact-ProxyUrl $envRawPrimary
  $sysUrlSafe = Redact-ProxyUrl $sysRawUrl
  $noProxyRisk = Check-NoProxyRisk $envNo

  $loopbackMissing = $false; $loopbackSources = @(); $loopbackMissingItems = @()
  if ($sysEnabled -and -not $sysPac) {
    $lbSys = Check-LoopbackBypass $sysOverride
    if ($lbSys.missingLoopback) {
      $loopbackMissing = $true; $loopbackSources += 'system'
      foreach ($it in $lbSys.missingItems) { if ($loopbackMissingItems -notcontains $it) { $loopbackMissingItems += $it } }
    }
  }
  if ($envEnabled) {
    $lbEnv = Check-LoopbackBypass $envNo
    if ($lbEnv.missingLoopback) {
      $loopbackMissing = $true; $loopbackSources += 'env'
      foreach ($it in $lbEnv.missingItems) { if ($loopbackMissingItems -notcontains $it) { $loopbackMissingItems += $it } }
    }
  }

  $metadata = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  function Enrich-IpMeta([string]$Ip, [string]$ProxyUrl) {
    $key = "$ProxyUrl|$Ip"
    if (-not $metadata.ContainsKey($key)) {
      $metadata[$key] = Read-IpMeta $Ip $ProxyUrl
    }
    return $metadata[$key]
  }

  function Read-IpMeta([string]$Ip, [string]$ProxyUrl) {
    $res = Invoke-HttpProbe "https://ipwho.is/$Ip" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 4000)) 4
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.success -ne $false -and $d.ip -eq $Ip) {
          return @{ asn = $(if($d.connection.asn){"AS$($d.connection.asn)"}else{''}); org = [string]$d.connection.org; isp = [string]$d.connection.isp; cc = ([string]$d.country_code).ToUpperInvariant() }
        }
      } catch {}
    }
    $res = Invoke-HttpProbe "https://ipinfo.io/$Ip/json" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 4000)) 4
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.ip -eq $Ip) {
          $asnStr = ''; $orgStr = [string]$d.org
          if ($orgStr -match '^(AS\d+)\s*(.*)$') { $asnStr = $Matches[1].ToUpperInvariant(); $orgStr = $Matches[2] }
          return @{ asn = $asnStr; org = $orgStr; isp = ''; cc = ([string]$d.country).ToUpperInvariant() }
        }
      } catch {}
    }
    return $null
  }

  function Probe-IpRisk([string]$Ip, [string]$ProxyUrl) {
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $null }
    $mAsn = ''; $mOrg = ''; $mIsp = ''
    # 1) Primary HTTPS risk + ASN intelligence: api.ipquery.io
    $res = Invoke-HttpProbe "https://api.ipquery.io/$Ip" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 2000)) 4
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.isp) {
          if ($d.isp.asn) { $mAsn = ([string]$d.isp.asn).ToUpperInvariant() }
          if ($d.isp.org) { $mOrg = [string]$d.isp.org }
          if ($d.isp.isp) { $mIsp = [string]$d.isp.isp }
        }
        if ($d.risk) {
          if ($d.risk.is_vpn -or $d.risk.is_tor) { return @{ type = 'vpn'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
          if ($d.risk.is_datacenter -or $d.risk.is_proxy) { return @{ type = 'datacenter'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
          if ($d.risk.is_mobile) { return @{ type = 'residential'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
        }
        if ((Classify-Asn $mAsn $mOrg $mIsp) -ne 'unknown') {
          return @{ type = $null; asn = $mAsn; org = $mOrg; isp = $mIsp }
        }
      } catch {}
    }
    # 2) Secondary HTTPS fallback: api.ipapi.is (never uses plaintext HTTP)
    $res2 = Invoke-HttpProbe "https://api.ipapi.is/?q=$Ip" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 2000)) 4
    if ($res2.ok -and $res2.statusCode -ge 200 -and $res2.statusCode -lt 300) {
      try {
        $d2 = $res2.body | ConvertFrom-Json
        if (-not $mAsn -and $d2.asn) {
          if ($d2.asn -is [string] -and $d2.asn -match '^(AS\d+)') { $mAsn = $Matches[1].ToUpperInvariant() }
          elseif ($d2.asn.asn) { $mAsn = "AS$($d2.asn.asn)" }
        }
        if (-not $mOrg) {
          if ($d2.asn -and $d2.asn.org) { $mOrg = [string]$d2.asn.org }
          elseif ($d2.company -and $d2.company.name) { $mOrg = [string]$d2.company.name }
        }
        if (-not $mIsp -and $d2.company -and $d2.company.name) { $mIsp = [string]$d2.company.name }
        if ($d2.is_vpn -or $d2.is_tor) { return @{ type = 'vpn'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
        if ($d2.is_datacenter -or $d2.is_proxy) { return @{ type = 'datacenter'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
        if ($d2.is_mobile) { return @{ type = 'residential'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
      } catch {}
    }
    if ($mAsn -or $mOrg -or $mIsp) { return @{ type = $null; asn = $mAsn; org = $mOrg; isp = $mIsp } }
    return $null
  }

  function Resolve-AsnProfile([string]$Ip, [string]$ProxyUrl, [string]$Warp, [string]$Asn, [string]$Org, [string]$Isp, [bool]$AllowRisk = $true) {
    if ($Warp -in @('on','plus')) { return @{ asnType = 'vpn'; asn = $Asn; org = $Org; isp = $Isp } }
    $at = Classify-Asn $Asn $Org $Isp
    if ($AllowRisk -and $at -eq 'unknown' -and $Ip) {
      $rk = Probe-IpRisk $Ip $ProxyUrl
      if ($rk) {
        if (-not $Asn -and $rk.asn) { $Asn = $rk.asn }
        if (-not $Org -and $rk.org) { $Org = $rk.org }
        if (-not $Isp -and $rk.isp) { $Isp = $rk.isp }
        $hc = Classify-AsnHighConf $Asn $Org $Isp
        if ($hc -ne 'unknown') { $at = $hc }
        elseif ($rk.type) { $at = $rk.type }
        else { $at = Classify-Asn $Asn $Org $Isp }
      }
    }
    return @{ asnType = $at; asn = $Asn; org = $Org; isp = $Isp }
  }

  function Get-TraceField([string]$Body, [string]$Key) {
    if ([string]::IsNullOrWhiteSpace($Body)) { return '' }
    $prefix = $Key + '='
    foreach ($ln in ($Body -split "`r?`n")) {
      if ($ln.StartsWith($prefix, [System.StringComparison]::Ordinal)) {
        return $ln.Substring($prefix.Length).Trim()
      }
    }
    return ''
  }

  function Get-ClockSkewSec([string]$TraceBody) {
    if ([string]::IsNullOrWhiteSpace($TraceBody)) { return $null }
    $tsLine = Get-TraceField $TraceBody 'ts'
    $tsVal = 0.0
    if ($tsLine -and [double]::TryParse($tsLine, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$tsVal) -and $tsVal -gt 1577836800) {
      $unixEpoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
      $nowSec = ([DateTime]::UtcNow - $unixEpoch).TotalSeconds
      return [int][math]::Round($nowSec - $tsVal)
    }
    return $null
  }

  $providerClock = $null
  function Probe-EgressV4([string]$ProxyUrl, [bool]$Enrich = $true) {
    $providerClock = [Diagnostics.Stopwatch]::StartNew()
    $reqMs = if ($Enrich) { $TimeoutMs } else { $FastTimeoutMs }
    $tRes = Invoke-HttpProbe 'https://claude.ai/cdn-cgi/trace' $ProxyUrl 'GET' $reqMs 4
    if ($tRes.error -eq 'proxy_down') { return @{ ok = $false; evidence = 'unavailable'; error = 'proxy_down' } }
    if ($tRes.ok -and $tRes.statusCode -ge 200 -and $tRes.statusCode -lt 300) {
      $tIp = Get-TraceField $tRes.body 'ip'
      $tLoc = (Get-TraceField $tRes.body 'loc').ToUpperInvariant()
      $tColo = (Get-TraceField $tRes.body 'colo').ToUpperInvariant()
      $tWarp = (Get-TraceField $tRes.body 'warp').ToLowerInvariant()
      $tSkew = Get-ClockSkewSec $tRes.body
      if ((Test-ProbeIp $tIp) -and (Classify-Region $tLoc) -ne 'unknown') {
        $meta = if ($Enrich) { Enrich-IpMeta $tIp $ProxyUrl } else { $null }
        $cc = if ($tLoc) { $tLoc } elseif ($meta) { $meta.cc } else { '' }
        $asn = if ($meta) { $meta.asn } else { '' }
        $org = if ($meta) { $meta.org } else { '' }
        $isp = if ($meta) { $meta.isp } else { '' }
        $prof = Resolve-AsnProfile $tIp $ProxyUrl $tWarp $asn $org $isp $Enrich
        $isRelay = ($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)
        return @{ ok = $true; evidence = 'verified'; ip = $tIp; cc = $cc; colo = $tColo; warp = $tWarp; clockSkewSec = $tSkew; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = $isRelay; enriched = $Enrich }
      }
    }
    $res = Invoke-HttpProbe 'https://ipwho.is/' $ProxyUrl 'GET' $reqMs 4
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.success -ne $false -and (Test-ProbeIp $d.ip) -and $d.country_code -match '^[a-z]{2}$') {
          $asnStr = if ($d.connection.asn) { "AS$($d.connection.asn)" } else { '' }
          $cc = ([string]$d.country_code).ToUpperInvariant()
          $prof = Resolve-AsnProfile $d.ip $ProxyUrl '' $asnStr ([string]$d.connection.org) ([string]$d.connection.isp) $Enrich
          return @{ ok = $true; evidence = 'reference'; ip = $d.ip; cc = $cc; colo = ''; warp = ''; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)); enriched = $Enrich }
        }
      } catch {}
    }
    if ($Enrich) {
      $res = Invoke-HttpProbe 'https://ipinfo.io/json' $ProxyUrl 'GET' $reqMs 4
      if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
        try {
          $d = $res.body | ConvertFrom-Json
          if ((Test-ProbeIp $d.ip) -and $d.country -match '^[a-z]{2}$') {
            $asnStr = ''; $orgStr = [string]$d.org
            if ($orgStr -match '^(AS\d+)\s*(.*)$') { $asnStr = $Matches[1].ToUpperInvariant(); $orgStr = $Matches[2] }
            $cc = ([string]$d.country).ToUpperInvariant()
            $prof = Resolve-AsnProfile $d.ip $ProxyUrl '' $asnStr $orgStr '' $true
            return @{ ok = $true; evidence = 'reference'; ip = $d.ip; cc = $cc; colo = ''; warp = ''; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)); enriched = $true }
          }
        } catch {}
      }
    }
    $res = Invoke-HttpProbe 'https://cloudflare.com/cdn-cgi/trace' $ProxyUrl 'GET' $reqMs 4
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      $ipLine = Get-TraceField $res.body 'ip'
      $locLine = Get-TraceField $res.body 'loc'
      $cfSkew = Get-ClockSkewSec $res.body
      if ((Test-ProbeIp $ipLine) -and $locLine -match '^[a-z]{2}$') {
        $cc = $locLine.ToUpperInvariant()
        $prof = Resolve-AsnProfile $ipLine $ProxyUrl '' '' '' '' $Enrich
        return @{ ok = $true; evidence = 'reference'; ip = $ipLine; cc = $cc; colo = ''; warp = ''; clockSkewSec = $cfSkew; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)); enriched = $Enrich }
      }
    }
    return @{ ok = $false; evidence = 'unavailable'; ip = ''; cc = ''; colo = ''; warp = ''; asn = ''; org = ''; isp = ''; regionStatus = 'unknown'; asnType = 'unknown'; isRelayVps = $false; enriched = $Enrich }
  }

  function Ensure-ActiveEnriched($eg, [string]$ProxyUrl) {
    if (-not $eg -or -not $eg.ok -or $eg.enriched) { return $eg }
    $asn = $eg.asn; $org = $eg.org; $isp = $eg.isp; $cc = $eg.cc
    if (-not $asn -and -not $org) {
      $meta = Enrich-IpMeta $eg.ip $ProxyUrl
      if ($meta) {
        if (-not $cc -and $meta.cc) { $cc = $meta.cc }
        if ($meta.asn) { $asn = $meta.asn }
        if ($meta.org) { $org = $meta.org }
        if ($meta.isp) { $isp = $meta.isp }
      }
    }
    $prof = Resolve-AsnProfile $eg.ip $ProxyUrl $eg.warp $asn $org $isp $true
    $eg.cc = $cc; $eg.asn = $prof.asn; $eg.org = $prof.org; $eg.isp = $prof.isp
    $eg.regionStatus = Classify-Region $cc
    $eg.asnType = $prof.asnType
    $eg.isRelayVps = ($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)
    $eg.enriched = $true
    return $eg
  }

  function Invoke-WatchMode {
    $isEn = ($Lang -eq 'en')
    $wEnvPinned = [bool]$envRawPrimary
    $watchProxy = if ($envRawPrimary) { $envRawPrimary } elseif ($sysRawUrl) { $sysRawUrl } else { $null }
    $script:allowTunDirect = $TunMode -and (-not $Full) -and (-not $watchProxy) -and $tunRouteActive
    $wMode = if ($envRawPrimary) { 'ENV Proxy' } elseif ($sysRawUrl) { 'System Proxy' } elseif ($TunMode -and $tunRouteActive) { "TUN ($tunIface)" } elseif (-not $Full) { if ($isEn) { 'Proxy unavailable' } else { (_U '\u65e0\u53ef\u7528\u4ee3\u7406') } } else { 'Direct / TUN' }
    $wTimeoutMs = if ($TimeoutExplicit) { $TimeoutMs } else { [math]::Min($TimeoutMs, 4000) }

    if (-not $JsonMode) {
      $wBanner = if ($isEn) { (_U 'Live Connectivity & Egress Monitor \u00b7 Ctrl+C to stop') } else { (_U '\u5b9e\u65f6\u8fde\u63a5\u4e0e\u51fa\u53e3\u76d1\u6d4b \u00b7 \u6309 Ctrl+C \u7ed3\u675f') }
      $wModeLbl = if ($isEn) { "Probe mode: $wMode" } else { (_U "\u5f53\u524d\u76d1\u63a7\u6a21\u5f0f: $wMode") }
      Write-Host (C-Wrap '1' $wBanner)
      Write-Host (C-Wrap '2' $wModeLbl)
    }

    $baseIp = ''; $baseCc = ''
    $ticks = 0; $drifts = 0; $countryDrifts = 0; $ipDrifts = 0; $leaks = 0; $errors = 0; $wakeEvents = 0
    $wakeBurst = 0; $lastSleepUtc = $null; $lastPlannedWait = 0
    while ($WatchCount -eq 0 -or $ticks -lt $WatchCount) {
      $isWakeTick = $false
      if ($null -ne $lastSleepUtc -and $lastPlannedWait -gt 0) {
        $elapsedSec = ([DateTime]::UtcNow - $lastSleepUtc).TotalSeconds
        if ($elapsedSec -gt ($lastPlannedWait * 2.5 + 2.0)) {
          $wakeEvents++
          $wakeBurst = 2
          if (-not $JsonMode) {
            $wGap = [int][math]::Round($elapsedSec)
            $wClk = (Get-Date).ToString('HH:mm:ss')
            $wMsg = if ($isEn) { "System wake detected (gap ${wGap}s) - running 2 rapid re-checks" } else { (_U "\u68c0\u6d4b\u5230\u7cfb\u7edf\u4f11\u7720\u5524\u9192\uff08\u95f4\u9694 ${wGap}s\uff09\uff0c\u5df2\u89e6\u53d1 2 \u6b21\u5feb\u901f\u590d\u68c0") }
            Write-Host ("$(C-Wrap '2' $wClk)  $(C-Wrap '36' (_U '\u26a1 WAKE  '))  $(C-Wrap '36' $wMsg)")
          }
        }
      }
      if ($wakeBurst -gt 0) { $isWakeTick = $true }

      # Refresh OS proxy and TUN route per tick when not pinned by shell env proxy
      if (-not $wEnvPinned -and $ticks -gt 0) {
        $freshSys = Get-SystemProxyState
        $freshTun = Get-TunRouteState
        $watchProxy = $freshSys.rawUrl
        $tunRouteActive = $freshTun.active
        $script:allowTunDirect = $TunMode -and (-not $Full) -and (-not $watchProxy) -and $tunRouteActive
      }

      $tRes = Invoke-HttpProbe 'https://claude.ai/cdn-cgi/trace' $watchProxy 'GET' $wTimeoutMs 4
      $tIp = ''; $tCc = ''; $tColo = ''
      if ($tRes.ok -and $tRes.statusCode -ge 200 -and $tRes.statusCode -lt 300) {
        $tIp = Get-TraceField $tRes.body 'ip'
        $tCc = (Get-TraceField $tRes.body 'loc').ToUpperInvariant()
        $tColo = (Get-TraceField $tRes.body 'colo').ToUpperInvariant()
      }

      $ticks++
      $st = 'ok'; $reg = 'unknown'; $ipOut = $null; $driftKind = $null; $fromCountry = $null
      if ((Test-ProbeIp $tIp) -and (Classify-Region $tCc) -ne 'unknown') {
        if ($tColo -notmatch '^[A-Z]{3}$') { $tColo = '' }
        $reg = Classify-Region $tCc
        $ipOut = Mask-Ip $tIp
        if ($reg -eq 'unsupported') {
          $st = 'leak'; $leaks++
        } elseif ($baseIp -and ($tIp -ne $baseIp -or ($baseCc -and $tCc -and $tCc -ne $baseCc))) {
          $st = 'drift'; $drifts++
          if ($baseCc -and $tCc -and $tCc -ne $baseCc) {
            $driftKind = 'country'; $fromCountry = $baseCc; $countryDrifts++
          } else {
            $driftKind = 'ip'; $ipDrifts++
          }
        } else {
          if (-not $baseIp) { $baseIp = $tIp; $baseCc = $tCc }
        }
      } else {
        $tIp = ''; $tCc = ''; $tColo = ''; $errors++
        $st = if ($tRes.statusCode) { 'http_error' }
          elseif ($tRes.error -match 'timeout|timed out|canceled') { 'timeout' }
          elseif ($tRes.error -match 'proxy_down|refused') { 'proxy_down' }
          else { 'unknown' }
        if ($tRes.ok -and $tRes.statusCode -ge 200 -and $tRes.statusCode -lt 300) { $st = 'unknown' }
      }
      $clk = (Get-Date).ToString('HH:mm:ss')
      if ($JsonMode) {
        $evtObj = @{
          timestamp = (Get-Date).ToUniversalTime().ToString('o')
          state = $st
          reachable = [bool]$tIp
          ip = $ipOut
          countryCode = $(if ($tCc) { $tCc } else { $null })
          colo = $(if ($tColo) { $tColo } else { $null })
          regionStatus = $reg
          timingMs = $tRes.timingMs
          wakeCheck = $isWakeTick
        }
        if ($driftKind) { $evtObj.driftKind = $driftKind }
        if ($fromCountry) { $evtObj.fromCountry = $fromCountry }
        $evtObj | ConvertTo-Json -Compress
      } else {
        $loc = if ($tCc) { $tCc } else { '?' }
        if ($tColo) { $loc = (_U "$loc\u00b7$tColo") }
        switch ($st) {
          'ok' {
            $m = if ($isEn) { "Exit stable ($($tRes.timingMs)ms)" } else { (_U "\u51fa\u53e3\u7a33\u5b9a ($($tRes.timingMs)ms)") }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '32' (_U '\u25cf OK     '))  $ipOut ($loc)  $(C-Wrap '2' $m)")
          }
          'drift' {
            if ($driftKind -eq 'country') {
              $m = if ($isEn) { "Country jump ($fromCountry -> $tCc, HIGH RISK)" } else { (_U "\u8de8\u5730\u533a\u8df3\u53d8\uff08\u9ad8\u5371\uff09 ($fromCountry -> $tCc)") }
              Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '31' (_U '\u2716 JUMP   '))  $ipOut ($loc)  $(C-Wrap '31' $m)")
              try { if ($UseAnsi -and -not [Console]::IsOutputRedirected) { [Console]::Write([char]7) } } catch {}
            } else {
              $m = if ($isEn) { 'Same-country IP shift' } else { (_U '\u540c\u533a\u51fa\u53e3 IP \u53d8\u66f4') }
              Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '33' (_U '\u25b2 DRIFT  '))  $ipOut ($loc)  $(C-Wrap '33' $m)")
            }
          }
          'leak' {
            $m = if ($isEn) { 'Unsupported exit region' } else { (_U '\u51fa\u53e3\u4f4d\u4e8e\u4e0d\u652f\u6301\u5730\u533a') }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '31' (_U '\u2716 LEAK   '))  $ipOut ($loc)  $(C-Wrap '31' $m)")
          }
          'proxy_down' {
            $m = if ($isEn) { 'Proxy unavailable' } else { (_U '\u65e0\u53ef\u7528\u4ee3\u7406') }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '33' 'PROXY_DOWN')  $m")
          }
          'timeout' {
            $m = if ($isEn) { 'Request timed out' } else { (_U '\u8bf7\u6c42\u8d85\u65f6') }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '33' 'TIMEOUT')  $m")
          }
          'http_error' {
            $m = if ($isEn) { 'HTTP error' } else { (_U '\u7ad9\u70b9\u54cd\u5e94\u5f02\u5e38') }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '33' 'HTTP_ERROR')  $m")
          }
          default {
            $m = if ($isEn) { 'Unverified exit' } else { (_U '\u65e0\u6cd5\u786e\u8ba4\u51fa\u53e3') }
            Write-Host ("$(C-Wrap '2' $clk)  $(C-Wrap '33' 'UNKNOWN')  $m")
          }
        }
      }
      if ($WatchCount -gt 0 -and $ticks -ge $WatchCount) { break }
      $sleepSec = if ($wakeBurst -gt 0) { $wakeBurst--; 1 } else { $WatchIntervalSec }
      $lastPlannedWait = $sleepSec
      $lastSleepUtc = [DateTime]::UtcNow
      Start-Sleep -Seconds $sleepSec
    }

    if (-not $JsonMode) {
      $summary = if ($isEn) {
        (_U "Stopped \u00b7 $ticks ticks | country jumps $countryDrifts | IP drifts $ipDrifts | wakes $wakeEvents | leaks $leaks | errors $errors")
      } else {
        (_U "\u76d1\u6d4b\u7ed3\u675f \u00b7 \u5171 $ticks \u6b21 | \u8de8\u533a\u8df3\u53d8 $countryDrifts | \u540c\u533a\u6f02\u79fb $ipDrifts | \u4f11\u7720\u5524\u9192 $wakeEvents | \u4e0d\u652f\u6301\u5730\u533a $leaks | \u5f02\u5e38 $errors")
      }
      Write-Host (C-Wrap '2' $summary)
    }
    if ($Strict -and ($leaks -gt 0 -or $errors -gt 0)) { exit 1 }
  }

  if ($WatchMode) { Invoke-WatchMode; return }

  # 2. Egress IPv4 Probes (claude.ai trace primary + lightweight comparison probes)
  $directEgress = $null; $envEgress = $null; $sysEgress = $null; $activeEgress = $null
  $activeSource = 'offline'; $activeProxyUrl = $null; $egressStatus = 'info'
  $envProxyFailed = $false; $sysProxyFailed = $false
  $apiIp = ''; $apiCc = ''; $apiClockSkewSec = $null
  $allowTunDirect = $TunMode -and (-not $Offline) -and (-not $Full) -and (-not $envRawPrimary) -and (-not $sysRawUrl) -and $tunRouteActive
  $script:allowTunDirect = $allowTunDirect
  $probeEnabled = -not $Offline -and ($Full -or $envRawPrimary -or $sysRawUrl -or $allowTunDirect)
  if (-not $probeEnabled -and -not $Offline) { $activeSource = 'unverified' }
  $webApiSplit = @{ status = 'info'; code = $(if ($Offline) {'offline'} else {'unavailable'}); webCountry = $null; apiCountry = $null }

  $script:progressShown = $false
  function Clear-Progress {
    if ($script:progressShown) {
      try {
        if ($UseAnsi) { [Console]::Error.Write("`r" + $ESC + '[K') }
        else { [Console]::Error.Write("`r" + (' ' * 60) + "`r") }
      } catch {}
      $script:progressShown = $false
    }
  }
  if ($probeEnabled) {
    try {
      if (-not $JsonMode -and -not $Offline -and -not $WatchMode -and -not $CleanupMode -and -not [Console]::IsErrorRedirected -and -not [Console]::IsOutputRedirected) {
        $pMsg = if ($Lang -eq 'en') { 'Checking egress, proxies & Anthropic connectivity...' } else { (_U '\u6b63\u5728\u68c0\u6d4b\u51fa\u53e3\u3001\u4ee3\u7406\u4e0e Anthropic \u8fde\u901a\u6027...') }
        [Console]::Error.Write((C-Wrap '2' $pMsg))
        $script:progressShown = $true
      }
    } catch {}
    $directEnrich = (-not $envRawPrimary) -and (-not $sysRawUrl)
    if ($Full -or $allowTunDirect) { $directEgress = Probe-EgressV4 $null $directEnrich }
    if ($envRawPrimary) {
      $envEgress = Probe-EgressV4 $envRawPrimary $true
      if (-not $envEgress.ok) { $envProxyFailed = $true }
    }
    if ($sysRawUrl) {
      if ($sysRawUrl -eq $envRawPrimary) { $sysEgress = $envEgress }
      else { $sysEgress = Probe-EgressV4 $sysRawUrl (-not [bool]$envRawPrimary) }
      if (-not $sysEgress.ok) { $sysProxyFailed = $true }
    }

    if ($envRawPrimary -and $envEgress.ok) { $activeEgress = $envEgress; $activeSource = 'env_proxy'; $activeProxyUrl = $envRawPrimary }
    elseif ($sysRawUrl -and $sysEgress.ok) { $activeEgress = $sysEgress; $activeSource = 'system_proxy'; $activeProxyUrl = $sysRawUrl }
    elseif ($envRawPrimary) { $activeEgress = $envEgress; $activeSource = 'env_proxy'; $activeProxyUrl = $envRawPrimary }
    elseif ($sysRawUrl) { $activeEgress = $sysEgress; $activeSource = 'system_proxy'; $activeProxyUrl = $sysRawUrl }
    else {
      $activeEgress = $directEgress
      $activeSource = if ($allowTunDirect) { 'tun_proxy' } else { 'direct' }
      $activeProxyUrl = $null
      if ($allowTunDirect) { $directEgress = $null }
    }

    if ($activeEgress -and $activeEgress.ok -and -not $activeEgress.enriched) {
      $activeEgress = Ensure-ActiveEnriched $activeEgress $activeProxyUrl
    }

    if ($activeEgress.error -ne 'proxy_down') {
      $apiProbe = Invoke-HttpProbe 'https://api.anthropic.com/cdn-cgi/trace' $activeProxyUrl 'GET' ([math]::Min($TimeoutMs, 4500)) 4
      if ($apiProbe.ok -and $apiProbe.statusCode -ge 200 -and $apiProbe.statusCode -lt 300) {
        $apiClockSkewSec = Get-ClockSkewSec $apiProbe.body
        $apiIp = Get-TraceField $apiProbe.body 'ip'
        $apiCc = (Get-TraceField $apiProbe.body 'loc').ToUpperInvariant()
        if (-not (Test-ProbeIp $apiIp) -or (Classify-Region $apiCc) -eq 'unknown') { $apiIp = ''; $apiCc = '' }
        $webApiSplit.webCountry = if ($activeEgress.cc) { $activeEgress.cc } else { $null }
        $webApiSplit.apiCountry = if ($apiCc) { $apiCc } else { $null }
        if (-not $apiIp -or $activeEgress.evidence -ne 'verified') { $webApiSplit.code = 'unavailable' }
        elseif ($activeEgress.cc -and $apiCc -and $activeEgress.cc -ne $apiCc) {
          $webApiSplit.status = 'fail'; $webApiSplit.code = 'region_split'
        } elseif ($activeEgress.ip -and $apiIp -and $activeEgress.ip -ne $apiIp) {
          $webApiSplit.status = 'warn'; $webApiSplit.code = 'ip_split'
        } else { $webApiSplit.status = 'pass'; $webApiSplit.code = 'aligned' }
      }
    }

    if ($activeEgress.regionStatus -eq 'unsupported' -or $webApiSplit.status -eq 'fail' -or
        $sysEgress.regionStatus -eq 'unsupported' -or $envEgress.regionStatus -eq 'unsupported' -or
        (Classify-Region $apiCc) -eq 'unsupported') { $egressStatus = 'fail' }
    elseif ($activeEgress.evidence -ne 'verified') { $egressStatus = 'warn' }
    elseif ($activeEgress.regionStatus -eq 'unknown' -or $activeEgress.asnType -in @('datacenter', 'transit', 'vpn') -or $webApiSplit.status -eq 'warn') { $egressStatus = 'warn' }
    elseif ($activeEgress.asnType -eq 'unknown') { $egressStatus = 'info' }
    else { $egressStatus = 'pass' }
  }

  # 3. Proxy Split Evaluation
  $pacIgnoredByCli = [bool]($sysPac -and -not $envEnabled -and -not $tunRouteActive)
  $proxyStatus = 'pass'; $proxyCode = 'direct_or_tun'
  if ($noProxyRisk.bypassed -and $envEnabled) { $proxyStatus = 'fail'; $proxyCode = 'no_proxy_bypass' }
  elseif ($envProxyFailed -or $sysProxyFailed) {
    $proxyStatus = 'fail'
    $proxyCode = if ($envProxyFailed -and $sysProxyFailed) { 'both_proxies_unreachable' } elseif ($sysProxyFailed) { 'system_proxy_unreachable' } else { 'env_proxy_unreachable' }
  }
  elseif ($pacIgnoredByCli) { $proxyStatus = 'warn'; $proxyCode = 'pac_ignored_by_cli' }
  elseif (-not $probeEnabled -or $sysPac) { $proxyStatus = 'info'; $proxyCode = 'unverified' }
  elseif ($sysEnabled -and -not $envEnabled) {
    if ($directEgress -and ($directEgress.regionStatus -eq 'unsupported' -or ($directEgress.cc -and $sysEgress -and $sysEgress.cc -and $directEgress.cc -ne $sysEgress.cc))) {
      $proxyStatus = 'fail'; $proxyCode = 'system_on_env_empty_split'
    } elseif ($directEgress -and $directEgress.ip -and $sysEgress -and $sysEgress.ip -and $directEgress.ip -eq $sysEgress.ip) {
      $proxyStatus = 'warn'; $proxyCode = 'system_on_env_empty_tun_masked'
    } else {
      $proxyStatus = 'warn'; $proxyCode = 'system_on_env_empty_unverified'
    }
  } elseif ($sysEnabled -and $envEnabled) {
    if ($envEgress -and $sysEgress -and $envEgress.cc -and $sysEgress.cc -and $envEgress.cc -ne $sysEgress.cc) { $proxyStatus = 'warn'; $proxyCode = 'system_env_region_mismatch' }
    elseif ($envEgress.evidence -ne 'verified' -or $sysEgress.evidence -ne 'verified') { $proxyStatus = 'info'; $proxyCode = 'unverified' }
    else { $proxyStatus = 'pass'; $proxyCode = 'aligned_both_enabled' }
  } elseif (-not $sysEnabled -and $envEnabled) {
    if ($directEgress -and $directEgress.regionStatus -eq 'unsupported') { $proxyStatus = 'warn'; $proxyCode = 'env_on_system_off_direct_unsupported' }
    else { $proxyStatus = 'pass'; $proxyCode = 'env_only_clean' }
  }

  # 4. Direct IPv6 Leak Check + Boolean-only Local Global IPv6 Guard
  $ipv6Status = 'info'; $ipv6Code = 'offline'; $ipv6Reachable = $false; $ipv6Ip = ''; $ipv6Cc = ''
  $hasLocalGlobalV6 = $false; $hasCnGlobalV6 = $false
  function Inspect-LocalIpv6Flags {
    $g = $false; $cn = $false
    try {
      $localAddrs = Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue
      foreach ($la in $localAddrs) {
        $s = ([string]$la.IPAddress).ToLowerInvariant()
        if ($s -match '^[23][0-9a-f]{0,3}:') {
          $g = $true
          if ($s -match '^(240[89ace]:|2400:da00:|2001:da8:)') { $cn = $true }
        }
      }
    } catch {}
    return @{ hasGlobal = $g; hasCn = $cn }
  }

  if (-not $Full) {
    if (-not $Offline) { $ipv6Code = 'unverified' }
    $v6Local = Inspect-LocalIpv6Flags
    $hasLocalGlobalV6 = $v6Local.hasGlobal
    $hasCnGlobalV6 = $v6Local.hasCn
    if ($hasLocalGlobalV6) { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_local_enabled' }
  } else {
    if ($CurlCmd) {
      $v6Sw = [System.Diagnostics.Stopwatch]::StartNew()
      $v6BudgetMs = [math]::Min($TimeoutMs, 3500)
      $v6Sec = ($v6BudgetMs / 1000.0).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
      $v6Out = try { (& curl.exe -q -6 --noproxy '*' -fs --max-time $v6Sec 'https://claude.ai/cdn-cgi/trace' 2>$null) -join "`n" } catch { '' }
      if ($v6Out) {
        $ip6 = Get-TraceField $v6Out 'ip'
        $loc6 = Get-TraceField $v6Out 'loc'
        if ((Test-ProbeIp $ip6) -and $ip6.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $ip6; $ipv6Cc = $loc6.ToUpperInvariant() }
      }
      if (-not $ipv6Reachable -and $v6Sw.ElapsedMilliseconds -lt $v6BudgetMs) {
        $v6Sec = ([math]::Max(1, ($v6BudgetMs - $v6Sw.ElapsedMilliseconds)) / 1000.0).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture)
        $v6Out = try { (& curl.exe -q -6 --noproxy '*' -fs --max-time $v6Sec 'https://api6.ip.sb/geoip' 2>$null) -join "`n" } catch { '' }
        if ($v6Out) {
          try {
            $d6 = $v6Out | ConvertFrom-Json
            if ((Test-ProbeIp $d6.ip) -and $d6.ip.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $d6.ip; $ipv6Cc = ([string]$d6.country_code).ToUpperInvariant() }
          } catch {}
        }
      }
      if (-not $ipv6Reachable -and $v6Sw.ElapsedMilliseconds -lt $v6BudgetMs) {
        $v6Sec = ([math]::Max(1, ($v6BudgetMs - $v6Sw.ElapsedMilliseconds)) / 1000.0).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture)
        $v6Out = try { (& curl.exe -q -6 --noproxy '*' -fs --max-time $v6Sec 'https://cloudflare.com/cdn-cgi/trace' 2>$null) -join "`n" } catch { '' }
        if ($v6Out) {
          $ip6 = Get-TraceField $v6Out 'ip'
          $loc6 = Get-TraceField $v6Out 'loc'
          if ((Test-ProbeIp $ip6) -and $ip6.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $ip6; $ipv6Cc = $loc6.ToUpperInvariant() }
        }
      }
      if (-not $ipv6Reachable -and $v6Sw.ElapsedMilliseconds -lt $v6BudgetMs) {
        $v6Sec = ([math]::Max(1, ($v6BudgetMs - $v6Sw.ElapsedMilliseconds)) / 1000.0).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture)
        $v6Out = try { (& curl.exe -q -6 --noproxy '*' -fs --max-time $v6Sec 'https://api6.ipify.org?format=json' 2>$null) -join "`n" } catch { '' }
        if ($v6Out) {
          try {
            $d6 = $v6Out | ConvertFrom-Json
            if ((Test-ProbeIp $d6.ip) -and $d6.ip.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $d6.ip; $ipv6Cc = '' }
          } catch {}
        }
      }
      $v6Sw.Stop()
    }
    if (-not $ipv6Reachable) {
      $v6Local = Inspect-LocalIpv6Flags
      $hasLocalGlobalV6 = $v6Local.hasGlobal
      $hasCnGlobalV6 = $v6Local.hasCn
      if ($hasLocalGlobalV6) { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_local_enabled' }
      else { $ipv6Status = 'info'; $ipv6Code = 'ipv6_unverified' }
    } else {
      $v6Reg = Classify-Region $ipv6Cc
      if ($v6Reg -eq 'unsupported') { $ipv6Status = 'fail'; $ipv6Code = 'ipv6_unsupported_leak' }
      elseif ($v6Reg -eq 'unknown') { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_unknown_region' }
      elseif ($activeEgress -and $activeEgress.cc -and $ipv6Cc -and $activeEgress.cc -ne $ipv6Cc) { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_region_split' }
      else { $ipv6Status = 'pass'; $ipv6Code = 'ipv6_aligned' }
    }
  }

  # 5. DNS, DNS Leak Check & TUN Correlation
  $osDnsHasDomestic = $false
  $osDomesticServers = @()
  try {
    $dnsServers = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses } | Select-Object -Unique)
    foreach ($ds in $dnsServers) {
      if ($DomesticDnsIps -contains $ds) {
        $osDnsHasDomestic = $true
        $osDomesticServers += $ds
      }
    }
  } catch {}

  $dnsStatus = 'info'; $dnsFakeIp = $false; $dnsHijack = $false; $dnsTlsErr = $false; $dnsUnreach = @(); $dnsMaxRtt = 0
  $dnsAuxIssues = @(); $stripeRouteSplit = $false
  $dnsResolverIp = ''; $dnsResolverCc = ''; $dnsLeakStatus = 'unverified'
  $epSummaries = @{}
  $fakeByHost = @{ 'claude.ai' = $false; 'api.anthropic.com' = $false }
  $dnsMissing = $false
  $allFakeIp = $Full
  if (-not $probeEnabled) {
    if ($Offline -and $osDnsHasDomestic) {
      $dnsLeakStatus = 'domestic_resolver'
      $dnsStatus = 'warn'
    }
  } else {
    foreach ($h in @('claude.ai', 'api.anthropic.com')) {
      $short = if ($h -eq 'api.anthropic.com') { 'api' } else { 'claude.ai' }
      $localPoison = $false
      try {
        $addrs = @()
        if ($Full) {
          $lookup = [Net.Dns]::GetHostAddressesAsync($h)
          if ($lookup.Wait($TimeoutMs)) { $addrs = $lookup.Result }
          if (-not $addrs) { $dnsMissing = $true; $allFakeIp = $false }
        }
        foreach ($ipObj in $addrs) {
          $sIp = $ipObj.IPAddressToString
          if ($sIp -notmatch '^198\.(18|19)\.') { $allFakeIp = $false }
          if ($sIp -match '^(127\.|0\.0\.0\.0$|::1$|::$|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|fe80:|fc|fd)') { $localPoison = $true }
          elseif ($sIp -match '^198\.(18|19)\.') { $dnsFakeIp = $true; $fakeByHost[$h] = $true }
        }
      } catch { $dnsMissing = $true; $allFakeIp = $false }
      $probe = Invoke-HttpProbe "https://$h/" $activeProxyUrl 'HEAD' $TimeoutMs 4
      if ($probe.ok -and $probe.statusCode -eq 405) { $probe = Invoke-HttpProbe "https://$h/" $activeProxyUrl 'GET' $TimeoutMs 4 }
      $probeReachable = ($probe.ok -and $probe.statusCode -gt 0 -and $probe.statusCode -notin @(429,451) -and $probe.statusCode -lt 500)
      # Suppress local ISP DNS hijack false positive when an explicit proxy resolves DNS remotely and HTTPS succeeds
      $hijack = $localPoison -and ((-not $activeProxyUrl) -or (-not $probeReachable))
      if ($hijack) {
        $dnsHijack = $true
        $epSummaries[$short] = "${short}:hijack"
      } elseif (-not $probeReachable) {
        if ($probe.error -match 'SSL|TLS|certificate|Authentication|RemoteCertificate') { $dnsTlsErr = $true; $epSummaries[$short] = "${short}:tls_err" }
        else { $dnsUnreach += $h; $epSummaries[$short] = "${short}:err" }
      } else {
        $epSummaries[$short] = "${short} $($probe.timingMs)ms"
        if ($probe.timingMs -gt $dnsMaxRtt) { $dnsMaxRtt = $probe.timingMs }
      }
    }

    # Auxiliary Anthropic/Claude domains (only emit issue when primary hosts are healthy)
    $dnsAuxProbedOk = $false
    if (-not $dnsHijack -and -not $dnsTlsErr -and $dnsUnreach.Count -eq 0) {
      foreach ($ah in @('assets-proxy.anthropic.com', 'console.anthropic.com', 'claude.com')) {
        $auxPoison = $false; $auxFake = $false; $auxPublic = $false
        if ($Full) {
          try {
            $aLookup = [Net.Dns]::GetHostAddressesAsync($ah)
            if ($aLookup.Wait([math]::Min($TimeoutMs, 2500))) {
              foreach ($aIpObj in $aLookup.Result) {
                $asIp = $aIpObj.IPAddressToString
                if ($asIp -match '^(127\.|0\.0\.0\.0$|::1$|::$|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|fe80:|fc|fd)') { $auxPoison = $true }
                elseif ($asIp -match '^198\.(18|19)\.') { $auxFake = $true }
                else { $auxPublic = $true }
              }
            }
          } catch {}
        }
        $aProbe = Invoke-HttpProbe "https://$ah/" $activeProxyUrl 'HEAD' ([math]::Min($TimeoutMs, 3500)) 4
        if ($aProbe.ok -and $aProbe.statusCode -eq 405) { $aProbe = Invoke-HttpProbe "https://$ah/" $activeProxyUrl 'GET' ([math]::Min($TimeoutMs, 3500)) 4 }
        $aReachable = ($aProbe.ok -and $aProbe.statusCode -gt 0 -and $aProbe.statusCode -notin @(429,451) -and $aProbe.statusCode -lt 500)
        $aHijack = $auxPoison -and ((-not $activeProxyUrl) -or (-not $aReachable))
        if ($aHijack) { $dnsAuxIssues += "$ah (hijack)" }
        elseif (-not $aReachable) {
          if ($aProbe.error -match 'SSL|TLS|certificate|Authentication|RemoteCertificate') { $dnsAuxIssues += "$ah (tls_err)" }
          else { $dnsAuxIssues += "$ah (unreachable)" }
        } elseif ($Full -and $allFakeIp -and $auxPublic -and -not $auxFake) {
          $dnsAuxIssues += "$ah (bypassed Fake-IP)"
        }
      }
      if ($dnsAuxIssues.Count -eq 0) { $dnsAuxProbedOk = $true }
    }

    # Stripe checkout Fake-IP route consistency check (advisory, --full + primary all Fake-IP only)
    if ($Full -and $allFakeIp) {
      try {
        $stLookup = [Net.Dns]::GetHostAddressesAsync('checkout.stripe.com')
        if ($stLookup.Wait([math]::Min($TimeoutMs, 2000))) {
          $stFake = $false; $stPublic = $false
          foreach ($stIpObj in $stLookup.Result) {
            $stStr = $stIpObj.IPAddressToString
            if ($stStr -match '^198\.(18|19)\.') { $stFake = $true }
            elseif ($stStr -notmatch '^(127\.|0\.0\.0\.0$|::1$|::$|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|fe80:|fc|fd)') { $stPublic = $true }
          }
          if ($stPublic -and -not $stFake) { $stripeRouteSplit = $true }
        }
      } catch {}
    }

    # Egress DNS leak probe via whoami.ds.akahelp.net TXT
    if ($Full) {
      try {
        $txtRecs = Resolve-DnsName -Name 'whoami.ds.akahelp.net' -Type TXT -ErrorAction Stop
        foreach ($tr in $txtRecs) {
          $joined = ($tr.Strings -join ' ')
          if ($joined -match 'ns\s+([0-9a-fA-F:.]+)') { $dnsResolverIp = $Matches[1]; break }
        }
      } catch {}
      if (-not $dnsResolverIp) {
        try {
          $nsOut = (& nslookup.exe -timeout=2 -type=txt whoami.ds.akahelp.net 2>$null) -join "`n"
          if ($nsOut -match '"ns"\s+"([0-9a-fA-F:.]+)"') { $dnsResolverIp = $Matches[1] }
        } catch {}
      }
      if ((Test-ProbeIp $dnsResolverIp) -and $dnsResolverIp -notmatch '^(127\.|0\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|::1$|::$|fe80:|fc|fd|198\.(18|19)\.)') {
        $resMeta = Enrich-IpMeta $dnsResolverIp $activeProxyUrl
        if ($resMeta -and $resMeta.cc) { $dnsResolverCc = $resMeta.cc }
      }
      $resIsDomestic = $DomesticDnsIps -contains $dnsResolverIp
      $resRegion = Classify-Region $dnsResolverCc
      if ($resRegion -eq 'unknown') { $dnsResolverCc = '' }
      if ($resRegion -eq 'unsupported') { $dnsLeakStatus = 'leak_unsupported' }
      elseif ($dnsResolverCc -and $activeEgress -and $activeEgress.cc -and $dnsResolverCc -ne $activeEgress.cc -and $osDnsHasDomestic) { $dnsLeakStatus = 'leak_mismatch' }
      elseif ($allFakeIp -and $osDnsHasDomestic -and -not $dnsResolverCc) { $dnsLeakStatus = 'fakeip_domestic_underlying' }
      elseif (-not $dnsResolverCc -and ($osDnsHasDomestic -or $resIsDomestic)) { $dnsLeakStatus = 'domestic_resolver' }
      elseif ($dnsResolverCc) { $dnsLeakStatus = 'clean' }
    }

    if ($dnsHijack -or $dnsTlsErr -or $dnsUnreach.Count -gt 0 -or $dnsLeakStatus -eq 'leak_unsupported') { $dnsStatus = 'fail' }
    elseif ($dnsMaxRtt -gt 2000 -or $dnsAuxIssues.Count -gt 0 -or $dnsLeakStatus -in @('domestic_resolver', 'leak_mismatch')) { $dnsStatus = 'warn' }
    else { $dnsStatus = 'pass' }
  }
  Clear-Progress

  $tunActive = [bool]($tunRouteActive)
  if ($activeSource -eq 'direct' -and $tunActive) { $activeSource = 'tun_proxy' }
  $missingTunWarn = [bool](($sysEnabled -or $envEnabled) -and -not $tunActive)

  # 6. Environment Consistency (Anti-myth + allowlist-only user & project .claude/settings*.json)
  $localTz = [System.TimeZoneInfo]::Local.Id
  $localLocale = [System.Globalization.CultureInfo]::CurrentCulture.Name
  $tzCountry = switch -Regex ($localTz) {
    'China Standard Time|Asia/Shanghai|Asia/Chongqing|Asia/Urumqi' { 'CN'; break }
    'Hong Kong|Asia/Hong_Kong' { 'HK'; break }
    'Asia/Macau' { 'MO'; break }
    'Tokyo Standard Time|Asia/Tokyo'    { 'JP'; break }
    'Singapore Standard Time|Asia/Singapore' { 'SG'; break }
    'Korea Standard Time|Asia/Seoul'    { 'KR'; break }
    'Taipei Standard Time|Asia/Taipei'  { 'TW'; break }
    'GMT Standard Time|Europe/London'   { 'GB'; break }
    'W\. Europe Standard Time|Europe/Berlin' { 'DE'; break }
    'Romance Standard Time|Europe/Paris' { 'FR'; break }
    'Europe/Amsterdam' { 'NL'; break }
    'AUS Eastern Standard Time|Australia/Sydney|Australia/Melbourne' { 'AU'; break }
    'Canada Central Standard Time|America/Toronto|America/Vancouver' { 'CA'; break }
    'E\. South America Standard Time|America/Sao_Paulo' { 'BR'; break }
    'Central Standard Time \(Mexico\)|America/Mexico_City' { 'MX'; break }
    'Argentina Standard Time|America/Buenos_Aires' { 'AR'; break }
    'SA Pacific Standard Time|America/Bogota' { 'CO'; break }
    'America/Lima' { 'PE'; break }
    'Pacific SA Standard Time|America/Santiago' { 'CL'; break }
    '^(Eastern|Central|Mountain|Pacific|Alaskan|Hawaiian|US Eastern|US Mountain) Standard Time$|^America/(New_York|Chicago|Denver|Los_Angeles|Phoenix|Anchorage|Detroit|Indiana/Indianapolis)$|^Pacific/Honolulu$' { 'US'; break }
    default { $null }
  }
  $tzMismatch = [bool]($tzCountry -and $activeEgress -and $activeEgress.cc -and $tzCountry -ne $activeEgress.cc)

  function Is-TruthyCloudFlag([string]$v) {
    if ([string]::IsNullOrWhiteSpace($v)) { return $false }
    $lc = $v.Trim().ToLowerInvariant()
    return ($lc -ne '0' -and $lc -ne 'false')
  }

  $envBaseUrl = Redact-BaseUrl $env:ANTHROPIC_BASE_URL
  $settingsBaseUrl = $null; $settingsProxy = $null; $settingsProxySource = $null
  $settingsNoProxy = $null; $settingsNoProxySource = $null; $baseUrlSource = $null
  $localSettingsFound = $false; $settingsParseError = $false; $settingsParseErrorFiles = @()
  $tlsVerifDisabled = ($env:NODE_TLS_REJECT_UNAUTHORIZED -eq '0')
  $hasApiKey = [bool]($env:ANTHROPIC_API_KEY -and $env:ANTHROPIC_API_KEY.Trim())
  $hasAuthToken = [bool]($env:ANTHROPIC_AUTH_TOKEN -and $env:ANTHROPIC_AUTH_TOKEN.Trim())
  $cloudOverrides = @()
  foreach ($ck in @('CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY')) {
    $cv = [Environment]::GetEnvironmentVariable($ck)
    if (Is-TruthyCloudFlag $cv) { $cloudOverrides += $ck }
  }

  function Get-JsonEnvProp($envObj, [string]$KeyName) {
    if (-not $envObj) { return $null }
    if ($envObj -is [System.Collections.IDictionary]) {
      if ($envObj.Contains($KeyName)) { return $envObj[$KeyName] }
      return $null
    }
    $p = $envObj.PSObject.Properties[$KeyName]
    if ($p) { return $p.Value }
    return $null
  }

  function Parse-SafeSettingsJson([string]$Raw) {
    try {
      $obj = $Raw | ConvertFrom-Json -ErrorAction Stop
      return @{ ok = $true; env = $obj.env }
    } catch {
      # ConvertFrom-Json rejects duplicate case-insensitive keys (e.g. HTTP_PROXY + http_proxy)
      if ($PSVersionTable.PSVersion.Major -ge 6) {
        try {
          $doc = [System.Text.Json.JsonDocument]::Parse($Raw)
          try {
            $envEl = $null
            if ($doc.RootElement.ValueKind -eq 'Object' -and $doc.RootElement.TryGetProperty('env', [ref]$envEl) -and $envEl.ValueKind -eq 'Object') {
              $allow = @('ANTHROPIC_BASE_URL','HTTPS_PROXY','https_proxy','HTTP_PROXY','http_proxy','ALL_PROXY','all_proxy','NO_PROXY','no_proxy','NODE_TLS_REJECT_UNAUTHORIZED','CLAUDE_CODE_USE_BEDROCK','CLAUDE_CODE_USE_VERTEX','CLAUDE_CODE_USE_FOUNDRY')
              $dict = New-Object 'System.Collections.Generic.Dictionary[string,string]'
              foreach ($prop in $envEl.EnumerateObject()) {
                if ($prop.Name -ceq 'ANTHROPIC_API_KEY' -or $prop.Name -ceq 'ANTHROPIC_AUTH_TOKEN') {
                  if ($prop.Value.ValueKind -eq 'String' -and -not [string]::IsNullOrWhiteSpace($prop.Value.GetString())) { $dict[$prop.Name] = '1' }
                } elseif ($allow -ccontains $prop.Name) {
                  if ($prop.Value.ValueKind -eq 'String') { $dict[$prop.Name] = $prop.Value.GetString() }
                  elseif ($prop.Value.ValueKind -in @('Number','True','False')) { $dict[$prop.Name] = $prop.Value.GetRawText() }
                }
              }
              return @{ ok = $true; env = $dict }
            }
            return @{ ok = $true; env = $null }
          } finally {
            $doc.Dispose()
          }
        } catch {
          return @{ ok = $false; env = $null }
        }
      }
      try {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $dict = $ser.DeserializeObject($Raw)
        if ($dict -is [System.Collections.IDictionary] -and $dict.Contains('env')) {
          return @{ ok = $true; env = $dict['env'] }
        }
        return @{ ok = $true; env = $null }
      } catch {
        return @{ ok = $false; env = $null }
      }
    }
  }

  $settingsTargets = @(
    @{ path = (Join-Path $HOME '.claude\settings.json'); label = '~/.claude/settings.json'; isLocal = $false },
    @{ path = (Join-Path $HOME '.claude\settings.local.json'); label = '~/.claude/settings.local.json'; isLocal = $true }
  )
  $cwdPath = try { (Get-Location).Path } catch { '' }
  if ($cwdPath -and ($cwdPath.TrimEnd('\') -ine $HOME.TrimEnd('\'))) {
    $settingsTargets += @{ path = (Join-Path $cwdPath '.claude\settings.json'); label = '.claude/settings.json'; isLocal = $false }
    $settingsTargets += @{ path = (Join-Path $cwdPath '.claude\settings.local.json'); label = '.claude/settings.local.json'; isLocal = $true }
  }

  foreach ($item in $settingsTargets) {
    try {
      if (-not (Test-Path -LiteralPath $item.path -ErrorAction Stop)) { continue }
      $rawTxt = Get-Content -LiteralPath $item.path -Raw -ErrorAction Stop
    } catch { $rawTxt = $null }
    $parsedRes = if ([string]::IsNullOrWhiteSpace($rawTxt)) { $null } else { Parse-SafeSettingsJson $rawTxt }
    if (-not $parsedRes.ok) {
      $settingsParseError = $true
      $settingsParseErrorFiles += $item.label
      continue
    }
    if ($item.isLocal) { $localSettingsFound = $true }
    $sEnv = $parsedRes.env
    if ($sEnv) {
      $rBase = [string](Get-JsonEnvProp $sEnv 'ANTHROPIC_BASE_URL')
      if (-not [string]::IsNullOrWhiteSpace($rBase)) { $settingsBaseUrl = Redact-BaseUrl $rBase; $baseUrlSource = $item.label }
      $rawSP = $null
      foreach ($pk in @('HTTPS_PROXY', 'https_proxy', 'ALL_PROXY', 'all_proxy', 'HTTP_PROXY', 'http_proxy')) {
        $v = [string](Get-JsonEnvProp $sEnv $pk)
        if (-not [string]::IsNullOrWhiteSpace($v)) { $rawSP = $v; break }
      }
      if ($rawSP) { $settingsProxy = Redact-ProxyUrl $rawSP; $settingsProxySource = $item.label }
      $rawNP = [string](Get-JsonEnvProp $sEnv 'NO_PROXY')
      if ([string]::IsNullOrWhiteSpace($rawNP)) { $rawNP = [string](Get-JsonEnvProp $sEnv 'no_proxy') }
      if (-not [string]::IsNullOrWhiteSpace($rawNP)) { $settingsNoProxy = $rawNP.Trim(); $settingsNoProxySource = $item.label }
      $tlsSetting = Get-JsonEnvProp $sEnv 'NODE_TLS_REJECT_UNAUTHORIZED'
      if ($null -ne $tlsSetting) { $tlsVerifDisabled = ([string]$tlsSetting -eq '0') }
      # Retain only whether each credential is set.
      if (-not [string]::IsNullOrWhiteSpace([string](Get-JsonEnvProp $sEnv 'ANTHROPIC_API_KEY'))) { $hasApiKey = $true }
      if (-not [string]::IsNullOrWhiteSpace([string](Get-JsonEnvProp $sEnv 'ANTHROPIC_AUTH_TOKEN'))) { $hasAuthToken = $true }
      foreach ($ck in @('CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY')) {
        $sv = [string](Get-JsonEnvProp $sEnv $ck)
        if ($sv -in @('0','false')) { $cloudOverrides = @($cloudOverrides | Where-Object { $_ -ne $ck }) }
        elseif ((Is-TruthyCloudFlag $sv) -and $cloudOverrides -notcontains $ck) { $cloudOverrides += $ck }
      }
    }
  }

  $authEnvConflict = ($hasApiKey -and $hasAuthToken)
  $sNoProxyBypass = (Check-NoProxyRisk $settingsNoProxy).bypassed
  $sProxyConflict = [bool]($settingsProxy -and $envPrimarySafe -and ((Normalize-ProxyHp $settingsProxy) -ne (Normalize-ProxyHp $envPrimarySafe)))
  $activeBase = if ($settingsBaseUrl) { $settingsBaseUrl } else { $envBaseUrl }
  if (-not $baseUrlSource -and $envBaseUrl) { $baseUrlSource = 'env' }
  $baseUrlKind = $null
  if ($activeBase) {
    try {
      $bHost = ([Uri]$activeBase).Host.Trim('[', ']').ToLowerInvariant()
      if ($bHost -eq 'api.anthropic.com') { $baseUrlKind = 'official' }
      elseif ($bHost -in @('127.0.0.1','localhost','::1','0.0.0.0')) { $baseUrlKind = 'local_gateway' }
      else { $baseUrlKind = 'remote_gateway' }
    } catch { $baseUrlKind = 'remote_gateway' }
  }
  function Test-LocalTcpPort([string]$rawUrl, [int]$timeoutMs = 400) {
    if (-not $rawUrl) { return $null }
    try {
      $u = [Uri]$rawUrl
      $h = $u.Host.Trim('[', ']')
      if ($h -in @('0.0.0.0', 'localhost')) { $h = '127.0.0.1' }
      if ($h -notin @('127.0.0.1', '::1')) { return $null }
      $address = [Net.IPAddress]::Parse($h)
      $p = if ($u.Port -gt 0) { $u.Port } elseif ($u.Scheme -eq 'https') { 443 } else { 80 }
      $client = [Net.Sockets.TcpClient]::new($address.AddressFamily)
      try {
        $ar = $client.BeginConnect($address, $p, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne($timeoutMs, $false)
        if (-not $ok) { return $false }
        $client.EndConnect($ar)
        return $true
      } finally {
        $client.Close()
      }
    } catch { return $false }
  }
  $localGwReachable = $null
  if (-not $Offline -and $baseUrlKind -eq 'local_gateway') { $localGwReachable = Test-LocalTcpPort $activeBase 400 }
  $clockSkewSec = if ($activeEgress -and $null -ne $activeEgress.clockSkewSec) { $activeEgress.clockSkewSec } elseif ($null -ne $apiClockSkewSec) { $apiClockSkewSec } else { $null }
  $clockSkewWarn = [bool]($null -ne $clockSkewSec -and [math]::Abs([int]$clockSkewSec) -gt 120)
  $envStatus = if ($sNoProxyBypass -or $sProxyConflict -or $tlsVerifDisabled -or $authEnvConflict -or $settingsParseError -or $clockSkewWarn -or ($localGwReachable -eq $false)) { 'warn' } elseif ($tzMismatch -or ($baseUrlKind -and $baseUrlKind -ne 'official') -or $cloudOverrides.Count -gt 0) { 'info' } else { 'pass' }
  $residue = Get-ResidueQuickCheck

  # 7. Scoring
  $script:score = 100; $script:hasFail = $false; $script:findings = @(); $script:deductions = @()
  $script:critical = $false; $script:deductedCount = 0; $script:egressDeduction = 0
  # BEGIN GENERATED findings
  $findingRules = @{
    egress_unsupported_region = @('fail', 45, $true, 'Egress country is unsupported by Anthropic', '\u51fa\u53e3\u5730\u533a\u4e0d\u5728 Anthropic \u652f\u6301\u5217\u8868\u5185')
    proxy_system_unreachable = @('fail', 15, $false, 'System proxy probe failed', '\u7cfb\u7edf\u4ee3\u7406\u63a2\u6d4b\u5931\u8d25')
    proxy_env_unreachable = @('fail', 15, $false, 'Terminal proxy probe failed', '\u7ec8\u7aef\u4ee3\u7406\u63a2\u6d4b\u5931\u8d25')
    egress_probe_failed = @('warn', 25, $false, 'Could not determine public egress IP', '\u65e0\u6cd5\u63a2\u6d4b\u5f53\u524d\u51fa\u53e3 IP')
    egress_unknown_region = @('warn', 10, $false, 'Egress country could not be verified', '\u51fa\u53e3\u5730\u533a\u672a\u80fd\u660e\u786e\u8bc6\u522b')
    egress_relay_vps_asn = @('warn', 35, $false, 'Exit IP belongs to a high-risk Relay / Cloud VPS ASN', '\u5f53\u524d\u51fa\u53e3\u4e3a\u9ad8\u5371\u4e2d\u8f6c / \u5171\u4eab\u673a\u623f ASN')
    egress_datacenter_asn = @('warn', 25, $false, 'Exit IP belongs to a Datacenter / VPS ASN', '\u5f53\u524d\u51fa\u53e3\u4e3a\u5e38\u89c1\u673a\u623f / VPS ASN')
    egress_transit_asn = @('warn', 10, $false, 'Exit IP belongs to a Transit / Backbone ASN', '\u5f53\u524d\u51fa\u53e3\u5c5e\u4e8e\u9aa8\u5e72/\u8f6c\u63a5\u7f51\u7edc\uff08\u7591\u4f3c\u5546\u4e1a\u6258\u7ba1\u6216\u4f2a\u5bb6\u5bbd\uff09')
    egress_vpn_asn = @('warn', 35, $false, 'Exit IP belongs to a commercial VPN ASN', '\u5f53\u524d\u51fa\u53e3\u4e3a\u5546\u4e1a VPN \u516c\u5171\u51fa\u53e3')
    egress_unknown_asn = @('info', 5, $false, 'Egress ASN not yet verified as residential', '\u51fa\u53e3 ASN \u6682\u672a\u6536\u5f55\u4e8e\u5185\u7f6e\u89c4\u5219\u5e93')
    anthropic_web_api_region_split = @('fail', 25, $false, 'claude.ai and api.anthropic.com exit in different countries', 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3\u5730\u533a\u5206\u88c2')
    anthropic_web_api_ip_split = @('warn', 10, $false, 'claude.ai and api.anthropic.com use different exit IPs', 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3 IP \u4e0d\u4e00\u81f4')
    ipv6_unsupported_leak = @('fail', 30, $true, 'Direct IPv6 leak into unsupported region', '\u68c0\u6d4b\u5230 IPv6 \u88f8\u8fde\u6cc4\u9732\uff08\u9ad8\u5371\uff09')
    ipv6_region_split = @('warn', 15, $false, 'IPv4 and IPv6 egress countries differ', 'IPv4 \u4e0e IPv6 \u51fa\u53e3\u5730\u533a\u4e0d\u4e00\u81f4')
    ipv6_unknown_region = @('warn', 10, $false, 'Direct IPv6 reachable with unverified region', '\u68c0\u6d4b\u5230\u76f4\u8fde IPv6 \u53ef\u8fbe\u4f46\u5f52\u5c5e\u5730\u533a\u672a\u77e5')
    ipv6_local_enabled = @('warn', 5, $false, 'Global IPv6 address still assigned on local NIC', '\u672c\u673a\u7f51\u5361\u4ecd\u5b58\u5728\u516c\u7f51 IPv6 \u5730\u5740\uff08\u4f11\u7720/\u91cd\u8fde\u9690\u60a3\uff09')
    no_proxy_bypass = @('fail', 25, $false, 'NO_PROXY bypasses Anthropic domains', 'NO_PROXY \u89c4\u5219\u7ed5\u8fc7\u4e86 Anthropic \u57df\u540d')
    proxy_split_system_vs_terminal = @('fail', 25, $false, 'Proxy split: Browser proxied, terminal direct', '\u6d4f\u89c8\u5668\u8d70\u4e86\u4ee3\u7406\uff0c\u4f46\u7ec8\u7aef\u76f4\u8fde\uff08\u5206\u6d41\u5206\u88c2\uff09')
    proxy_env_missing_tun_masked = @('warn', 10, $false, 'System proxy ON, terminal env vars unset', '\u7cfb\u7edf\u4ee3\u7406\u5df2\u5f00\u4f46\u7ec8\u7aef\u73af\u5883\u53d8\u91cf\u4e3a\u7a7a')
    proxy_system_env_mismatch = @('warn', 10, $false, 'System proxy and terminal proxy exit in different countries', '\u7cfb\u7edf\u4ee3\u7406\u4e0e\u7ec8\u7aef\u4ee3\u7406\u51fa\u53e3\u5730\u533a\u4e0d\u4e00\u81f4')
    proxy_env_only_browser_risk = @('warn', 10, $false, 'Terminal proxy ON, OS system proxy OFF', '\u4ec5\u7ec8\u7aef\u8bbe\u7f6e\u4e86\u4ee3\u7406\uff0c\u7cfb\u7edf\u4ee3\u7406\u672a\u5f00\u542f')
    tun_not_active = @('warn', 5, $false, 'No active TUN virtual interface detected', '\u672a\u68c0\u6d4b\u5230\u7cfb\u7edf\u7ea7 TUN \u865a\u62df\u7f51\u5361\u63a5\u7ba1')
    proxy_missing_localhost_bypass = @('warn', 5, $false, 'Proxy bypass list omits localhost / 127.0.0.1', '\u4ee3\u7406\u76f4\u8fde\u767d\u540d\u5355\u7f3a\u5c11 localhost / 127.0.0.1')
    proxy_env_var_conflict = @('warn', 5, $false, 'Conflicting proxy environment variables', '\u7ec8\u7aef\u4ee3\u7406\u73af\u5883\u53d8\u91cf\u5b58\u5728\u591a\u503c\u6216\u5927\u5c0f\u5199\u51b2\u7a81')
    proxy_pac_ignored_by_cli = @('warn', 10, $false, 'OS PAC proxy (ignored by CLI)', '\u7cfb\u7edf\u4e3a PAC \u4ee3\u7406\uff08\u7ec8\u7aef CLI \u5ffd\u7565\uff09')
    dns_hijack = @('fail', 25, $false, 'Anthropic DNS resolves to loopback or private IP', 'Claude \u57df\u540d\u89e3\u6790\u5f02\u5e38\uff08\u7591\u4f3c DNS \u6c61\u67d3\u6216 hosts \u52ab\u6301\uff09')
    tls_verification_failed = @('fail', 25, $false, 'TLS certificate verification failed', 'HTTPS \u8bc1\u4e66\u6821\u9a8c\u5931\u8d25')
    endpoint_unreachable = @('fail', 20, $false, 'Anthropic endpoint unreachable', 'Anthropic \u6838\u5fc3\u57df\u540d\u4e0d\u53ef\u8fbe')
    endpoint_high_latency = @('warn', 5, $false, 'High round-trip latency to Anthropic', 'Anthropic \u63a5\u53e3\u5f80\u8fd4\u5ef6\u8fdf\u504f\u9ad8')
    anthropic_aux_domain_issue = @('warn', 10, $false, 'Anthropic auxiliary domains split or unreachable', 'Anthropic \u8f85\u52a9\u57df\u540d\u5206\u6d41\u5f02\u5e38\u6216\u4e0d\u53ef\u8fbe')
    stripe_checkout_route_split = @('info', 0, $false, 'checkout.stripe.com bypassed Fake-IP proxy', '\u652f\u4ed8\u57df\u540d checkout.stripe.com \u672a\u547d\u4e2d Fake-IP')
    dns_leak_unsupported = @('fail', 20, $true, 'DNS resolver egress leaks into unsupported region', '\u68c0\u6d4b\u5230 DNS \u89e3\u6790\u51fa\u53e3\u6cc4\u9732\u81f3\u975e\u652f\u6301\u5730\u533a')
    dns_domestic_resolver = @('warn', 10, $false, 'System uses domestic DNS without Fake-IP takeover', '\u7cfb\u7edf\u4ecd\u5728\u4f7f\u7528\u56fd\u5185 DNS \u4e14\u672a\u68c0\u6d4b\u5230 Fake-IP \u63a5\u7ba1')
    dns_leak_under_fakeip = @('info', 0, $false, 'Fake-IP and domestic system DNS detected', '\u68c0\u6d4b\u5230Fake-IP\u548c\u56fd\u5185\u7cfb\u7edfDNS')
    tls_reject_unauthorized_disabled = @('warn', 10, $false, 'NODE_TLS_REJECT_UNAUTHORIZED=0 disables TLS checks', '\u68c0\u6d4b\u5230 NODE_TLS_REJECT_UNAUTHORIZED=0\uff08\u8bc1\u4e66\u6821\u9a8c\u88ab\u5173\u95ed\uff09')
    system_clock_skew = @('warn', 10, $false, 'System UTC clock skew exceeds 2 minutes', '\u7cfb\u7edf UTC \u65f6\u949f\u4e0e\u670d\u52a1\u7aef\u504f\u5dee\u8fc7\u5927')
    claude_auth_env_conflict = @('warn', 5, $false, 'Both ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are set', '\u540c\u65f6\u914d\u7f6e\u4e86 ANTHROPIC_API_KEY \u4e0e ANTHROPIC_AUTH_TOKEN')
    claude_settings_parse_error = @('warn', 5, $false, 'Invalid JSON syntax in Claude Code settings', 'Claude Code \u914d\u7f6e\u6587\u4ef6\u5b58\u5728 JSON \u8bed\u6cd5\u9519\u8bef')
    claude_settings_no_proxy_bypass = @('warn', 10, $false, 'NO_PROXY in Claude Code settings bypasses Anthropic', 'Claude Code \u914d\u7f6e\u4e2d\u7684 NO_PROXY \u7ed5\u8fc7\u4e86 Anthropic')
    claude_settings_proxy_conflict = @('warn', 5, $false, 'Claude Code settings proxy differs from shell proxy', 'Claude Code \u4ee3\u7406\u914d\u7f6e\u4e0e\u7ec8\u7aef\u4e0d\u4e00\u81f4')
    claude_local_gateway_unreachable = @('warn', 5, $false, 'Local gateway port is not listening (ANTHROPIC_BASE_URL)', '\u672c\u5730\u7f51\u5173\u7aef\u53e3\u672a\u76d1\u542c (ANTHROPIC_BASE_URL)')
    claude_local_gateway = @('info', 0, $false, 'Local loopback gateway configured (ANTHROPIC_BASE_URL)', '\u68c0\u6d4b\u5230\u672c\u5730\u4ee3\u7406/\u5207\u6362\u7f51\u5173 (ANTHROPIC_BASE_URL)')
    claude_custom_base_url = @('info', 0, $false, 'Remote custom gateway configured (ANTHROPIC_BASE_URL)', '\u68c0\u6d4b\u5230\u8fdc\u7a0b\u81ea\u5b9a\u4e49 API \u7f51\u5173 (ANTHROPIC_BASE_URL)')
    claude_cloud_provider_override = @('info', 0, $false, 'Cloud provider routing override active', '\u68c0\u6d4b\u5230\u7b2c\u4e09\u65b9\u4e91\u6258\u7ba1\u6a21\u5f0f\u53d8\u91cf')
    timezone_mismatch_harmless = @('info', 0, $false, 'Local timezone differs from egress region (Harmless)', '\u672c\u5730\u65f6\u533a\u4e0e\u51fa\u53e3\u5730\u533a\u4e0d\u540c\uff08\u65e0\u9700\u5904\u7406\uff09')
    local_account_residue_heavy = @('warn', 10, $false, 'Unisolated host has multi-surface account & device traces', '\u672a\u9694\u79bb\u5bbf\u4e3b\u673a\u5b58\u5728\u591a\u7ef4\u8d26\u53f7\u4e0e\u8bbe\u5907\u6b8b\u7559')
    local_account_residue = @('warn', 0, $false, 'Legacy Claude account & device fingerprint traces found', '\u68c0\u6d4b\u5230\u672c\u673a\u5386\u53f2\u8d26\u53f7\u4e0e\u8bbe\u5907\u6307\u7eb9\u75d5\u8ff9')
  }
  # END GENERATED findings
  function Add-Finding($id, $detail, $fix) {
    $rule = $findingRules[$id]
    $sev = $rule[0]; $pts = $rule[1]
    if ($rule[2]) { $script:critical = $true }
    $title = if ($isEn) { $rule[3] } else { _U $rule[4] }
    if ($pts -gt 0) {
      $script:score -= $pts
      $script:deductedCount++
      if ($id -like 'egress_*') { $script:egressDeduction += $pts }
      $script:deductions += @{ id = $id; points = $pts }
    }
    if ($sev -eq 'fail') { $script:hasFail = $true }
    $script:findings += @{ id = $id; severity = $sev; deduction = $pts; title = $title; detail = $detail; fix = $fix }
  }
  $CapRelayVps = 60
  $CapVpn = 60
  $CapUnverified = 85
  $ResidueHeavyHits = 5
  $ResidueHeavyTags = 3
  $capCandidates = @()
  $isEn = ($Lang -eq 'en')

  if ($probeEnabled) {
    if (-not $activeEgress.ok) {
      Add-Finding 'egress_probe_failed' $(if($isEn){'All lookup providers timed out.'}else{(_U '\u6240\u6709\u516c\u7f51 IP \u67e5\u8be2\u6e90\u5747\u8d85\u65f6\u6216\u5931\u8d25\u3002')}) '--timeout 8000'
    } else {
      if ($activeEgress.regionStatus -eq 'unsupported') {
        Add-Finding 'egress_unsupported_region' $(if($isEn){"Active egress is $($activeEgress.cc)."}else{(_U "\u68c0\u6d4b\u5230\u51fa\u53e3\u5730\u533a\u4e3a $($activeEgress.cc)\uff0c\u76f4\u63a5\u8bbf\u95ee\u4f1a\u89e6\u53d1\u98ce\u63a7\u3002")}) $(if($isEn){'Switch proxy to US/JP/SG/GB.'}else{(_U '\u8bf7\u5c06\u4ee3\u7406\u5207\u6362\u81f3 US / JP / SG / GB \u7b49\u53d7\u652f\u6301\u5730\u533a\u8282\u70b9\u3002')})
      } elseif ($activeEgress.regionStatus -eq 'unknown') {
        $ccDisp = if ($activeEgress.cc) { $activeEgress.cc } else { if ($isEn) { 'unknown' } else { (_U '\u672a\u77e5') } }
        Add-Finding 'egress_unknown_region' $(if($isEn){"Reported country code '$ccDisp'. Confirm node exit location manually."}else{(_U "\u63a2\u6d4b\u5230\u7684\u5730\u533a\u4ee3\u7801\u4e3a $ccDisp\uff0c\u8bf7\u6838\u5b9e\u8282\u70b9\u5b9e\u9645\u843d\u5730\u4f4d\u7f6e\u3002")}) $null
      }
      $asnOwner = (@($activeEgress.asn, $activeEgress.org) | Where-Object { $_ }) -join ' '
      if ($activeEgress.asnType -eq 'datacenter') {
        if ($activeEgress.isRelayVps) {
          $dcDetail = if ($isEn) { "$asnOwner (common relay/shared VPS, capped at $CapRelayVps). Use as an upstream hop rather than your direct Claude exit." }
            else { $asnOwner + (_U "\uff08\u5e38\u89c1\u4e2d\u8f6c/\u5171\u4eab\u673a\u623f\uff0c\u5c01\u9876 $CapRelayVps\uff09\u3002\u5efa\u8bae\u4ec5\u4f5c\u524d\u7f6e\u4e2d\u8f6c\uff0c\u5207\u52ff\u76f4\u51fa\u767b\u5f55\u6216\u6ce8\u518c Claude\u3002") }
          Add-Finding 'egress_relay_vps_asn' $dcDetail $null
          $capCandidates += @{ value = $CapRelayVps; reason = 'relay_vps'; prio = 0 }
        } else {
          $dcDetail = if ($isEn) { "$asnOwner. Shared cloud/VPS IPs trigger extra verification more often than residential ISPs." }
            else { $asnOwner + (_U '\u3002\u5171\u4eab\u673a\u623f IP \u6613\u89e6\u53d1\u9891\u7e41\u9a8c\u8bc1\uff0c\u5efa\u8bae\u4f18\u5148\u5207\u6362\u4f4f\u5b85\u5bbd\u5e26\u6216\u72ec\u4eab\u7ebf\u8def\u3002') }
          Add-Finding 'egress_datacenter_asn' $dcDetail $null
        }
      } elseif ($activeEgress.asnType -eq 'transit') {
        $trDetail = if ($isEn) { "Owner: $asnOwner. Backbone/transit carriers often back commercial proxies rather than native home broadband and face higher KYC rates." }
          else { (_U "\u5f52\u5c5e $asnOwner\u3002\u867d\u7136\u540d\u79f0\u7c7b\u4f3c\u8fd0\u8425\u5546\uff0c\u4f46\u5b9e\u9645\u5e38\u4e3a\u673a\u623f\u4e0a\u6e38\u6216\u5ec9\u4ef7\u5e7f\u64ad\u4f4f\u5b85\u6bb5\uff0c\u5f39 KYC \u6982\u7387\u9ad8\u4e8e\u539f\u751f\u6d88\u8d39\u8005\u5bb6\u5bbd\u3002") }
        Add-Finding 'egress_transit_asn' $trDetail $null
      } elseif ($activeEgress.asnType -eq 'vpn') {
        $vpnDetail = if ($isEn) { "Owner: $asnOwner (commercial VPN exit, capped at $CapVpn). High multi-tenant abuse scoring; avoid for main accounts." }
          else { (_U "\u5f52\u5c5e $asnOwner\uff08\u5546\u4e1a VPN \u516c\u5171\u51fa\u53e3\uff0c\u5c01\u9876 $CapVpn\uff09\u3002\u5e76\u53d1\u6df7\u6742\u5ea6\u9ad8\uff0c\u5207\u52ff\u76f4\u51fa\u767b\u5f55\u4e3b\u529b\u6216\u65b0\u8d26\u53f7\u3002") }
        Add-Finding 'egress_vpn_asn' $vpnDetail $null
        $capCandidates += @{ value = $CapVpn; reason = 'vpn'; prio = 1 }
      } elseif ($activeEgress.asnType -eq 'unknown') {
        $uDetail = if ($asnOwner) {
          if ($isEn) { "Reported owner: $asnOwner. Unverified ASN ownership (conservative -5); verify whether this is a residential ISP or VPS." }
          else { (_U "\u63a2\u6d4b\u5f52\u5c5e\u4e3a $asnOwner\uff0c\u6682\u65e0\u6cd5\u81ea\u52a8\u786e\u8ba4\u662f\u5426\u5c5e\u4e8e\u4f4f\u5b85\u5bbd\u5e26\uff0c\u4fdd\u5b88\u6263 5 \u5206\uff0c\u8bf7\u7ed3\u5408\u7ebf\u8def\u6765\u6e90\u81ea\u67e5\u3002") }
        } else {
          if ($isEn) { 'IP provider did not return ASN or org metadata (conservative -5); verify your line type manually.' }
          else { (_U '\u5f53\u524d\u67e5\u8be2\u6e90\u672a\u8fd4\u56de ASN \u4e0e\u7ec4\u7ec7\u4fe1\u606f\uff0c\u65e0\u6cd5\u786e\u8ba4\u662f\u5426\u5c5e\u4e8e\u4f4f\u5b85\u5bbd\u5e26\uff08\u4fdd\u5b88\u6263 5 \u5206\uff09\uff0c\u8bf7\u7ed3\u5408\u5b9e\u9645\u7ebf\u8def\u81ea\u67e5\u3002') }
        }
        Add-Finding 'egress_unknown_asn' $uDetail $null
      }
    }
    if ($webApiSplit.code -eq 'region_split') {
      Add-Finding 'anthropic_web_api_region_split' $(if($isEn){"Web=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)"}else{(_U "\u7f51\u9875\u7aef=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)")}) $(if($isEn){'Route both domains to one region.'}else{(_U '\u8bf7\u5c06 anthropic.com \u4e0e claude.ai \u6307\u5411\u540c\u4e00\u7b56\u7565\u7ec4\u3002')})
    } elseif ($webApiSplit.code -eq 'ip_split') {
      Add-Finding 'anthropic_web_api_ip_split' '' $null
    }
    if ($ipv6Code -eq 'ipv6_unsupported_leak') {
      Add-Finding 'ipv6_unsupported_leak' $(if($isEn){"Direct IPv6 exits in $ipv6Cc."}else{(_U "\u76f4\u8fde IPv6 \u51fa\u53e3\u843d\u5728 $ipv6Cc\uff0c\u800c\u4ee3\u7406\u4ec5\u63a5\u7ba1 IPv4\u3002")}) $(if($isEn){'Disable IPv6 in Windows network adapter properties or proxy IPv6.'}else{(_U '\u5efa\u8bae\u5728 Windows \u7f51\u5361\u5c5e\u6027\u4e2d\u53d6\u6d88\u52fe\u9009 IPv6\uff0c\u6216\u5728\u4ee3\u7406\u4e2d\u5f00\u542f IPv6 \u63a5\u7ba1\u3002')})
    } elseif ($ipv6Code -eq 'ipv6_unknown_region') {
      Add-Finding 'ipv6_unknown_region' $(if($isEn){'Direct IPv6 bypasses your proxy, but the lookup provider could not verify its country code.'}else{(_U '\u76f4\u8fde IPv6 \u672a\u88ab\u4ee3\u7406\u963b\u65ad\uff0c\u4f46\u67e5\u8be2\u6e90\u672a\u80fd\u786e\u8ba4\u5176\u6240\u5c5e\u56fd\u5bb6/\u5730\u533a\uff0c\u5b58\u5728\u7ed5\u8fc7\u4ee3\u7406\u6cc4\u9732\u98ce\u9669\u3002')}) $(if($isEn){'Disable IPv6 on the active Windows adapter or route IPv6 via TUN.'}else{(_U '\u5efa\u8bae\u5728 Windows \u7f51\u5361\u5c5e\u6027\u4e2d\u7981\u7528 IPv6\uff0c\u6216\u786e\u8ba4\u4ee3\u7406\u5df2\u63a5\u7ba1 IPv6 \u6d41\u91cf\u3002')})
    } elseif ($ipv6Code -eq 'ipv6_region_split') {
      Add-Finding 'ipv6_region_split' "IPv4=$($activeEgress.cc) IPv6=$ipv6Cc" $null
    }
  }
  if ($ipv6Code -eq 'ipv6_local_enabled') {
    Add-Finding 'ipv6_local_enabled' $(if($hasCnGlobalV6){if($isEn){'Global IPv6 (domestic ISP prefix) bound locally.'}else{(_U '\u672c\u673a\u7f51\u5361\u4ecd\u7ed1\u5b9a\u5168\u5c40 IPv6\uff08\u542b\u56fd\u5185\u8fd0\u8425\u5546\u524d\u7f00\uff09\u3002')}}else{if($isEn){'Global IPv6 bound locally; dropping TUN may leak.'}else{(_U '\u672c\u673a\u7f51\u5361\u4ecd\u7ed1\u5b9a\u5168\u5c40 IPv6\uff0c\u65ad\u5f00 TUN \u5b58\u5728\u56de\u9000\u6cc4\u9732\u9690\u60a3\u3002')}}) $(if($isEn){'Disable IPv6 on active adapter or route IPv6 via TUN.'}else{(_U '\u5efa\u8bae\u5728\u7f51\u5361\u8bbe\u7f6e\u4e2d\u7981\u7528 IPv6 \u6216\u786e\u8ba4\u4ee3\u7406\u5df2\u63a5\u7ba1 IPv6\u3002')})
  }
  switch ($proxyCode) {
    'no_proxy_bypass' { Add-Finding 'no_proxy_bypass' ($noProxyRisk.matched -join ', ') $(if($isEn){'Remove * and anthropic.com from NO_PROXY.'}else{(_U '\u8bf7\u4ece NO_PROXY \u4e2d\u79fb\u9664 * \u6216 anthropic.com / claude.ai\u3002')}) }
    'pac_ignored_by_cli' { Add-Finding 'proxy_pac_ignored_by_cli' $(if($isEn){'OS PAC auto-proxy is active, but terminal HTTP(S)_PROXY is unset and no TUN interface is active. Browsers follow PAC while Claude Code ignores PAC and connects directly.'}else{(_U '\u68c0\u6d4b\u5230\u7cfb\u7edf\u542f\u7528\u4e86 PAC \u81ea\u52a8\u4ee3\u7406\uff0c\u4f46\u7ec8\u7aef\u672a\u914d\u7f6e HTTP(S)_PROXY \u4e14\u65e0 TUN \u865a\u62df\u7f51\u5361\u63a5\u7ba1\u3002\u6d4f\u89c8\u5668\u4f1a\u6309 PAC \u89c4\u5219\u8d70\u4ee3\u7406\uff0c\u800c Claude Code \u7b49\u7ec8\u7aef CLI \u4f1a\u76f4\u63a5\u5ffd\u7565 PAC \u5bfc\u81f4\u88f8\u8fde\u3002')}) $(if($isEn){'Enable TUN mode in Clash / Mihomo, or export $env:HTTPS_PROXY in your terminal.'}else{(_U '\u5f00\u542f Clash / Mihomo \u7684 TUN \u6a21\u5f0f\uff0c\u6216\u5728\u7ec8\u7aef\u663e\u5f0f\u8bbe\u7f6e $env:HTTPS_PROXY')}) }
    'system_on_env_empty_split' {
      $fixUrl = if ($sysUrlSafe) { $sysUrlSafe } else { 'http://127.0.0.1:<PORT>' }
      Add-Finding 'proxy_split_system_vs_terminal' $(if($isEn){"OS proxy $($sysEgress.cc) vs direct $($directEgress.cc)."}else{(_U "\u7cfb\u7edf\u4ee3\u7406\u5df2\u5f00\u542f\uff0c\u4f46\u7ec8\u7aef\u672a\u8bbe\u7f6e HTTP(S)_PROXY\u3002")}) "`$env:HTTPS_PROXY=`"$fixUrl`"; `$env:HTTP_PROXY=`"$fixUrl`""
    }
    { $_ -in @('system_on_env_empty_tun_masked','system_on_env_empty_unverified') } { Add-Finding 'proxy_env_missing_tun_masked' $(if($isEn){'Likely masked by TUN mode or unverified offline.'}else{(_U '\u82e5\u5173\u95ed TUN\uff0cClaude Code \u5c06\u76f4\u63a5\u88f8\u8fde\u3002')}) $null }
    'system_env_region_mismatch' { Add-Finding 'proxy_system_env_mismatch' "OS=$($sysEgress.cc) ENV=$($envEgress.cc)" $null }
    'env_on_system_off_direct_unsupported' { Add-Finding 'proxy_env_only_browser_risk' $(if($isEn){'Browser/Desktop may leak unless TUN is active.'}else{(_U '\u82e5\u672a\u5f00\u542f TUN\uff0c\u7f51\u9875\u4e0e\u684c\u9762\u7aef\u53ef\u80fd\u88f8\u8fde\u3002')}) $null }
  }
  if ($missingTunWarn) {
    Add-Finding 'tun_not_active' $(if($isEn){'Electron desktop apps or child tools may bypass OS proxy without TUN.'}else{(_U '\u672a\u68c0\u6d4b\u5230 TUN \u865a\u62df\u7f51\u5361\u6216 Fake-IP\uff0c\u684c\u9762\u7aef/\u5b50\u8fdb\u7a0b\u4ecd\u53ef\u80fd\u7ed5\u8fc7\u7cfb\u7edf\u4ee3\u7406\u3002')}) $(if($isEn){'Enable TUN mode in Clash / Mihomo.'}else{(_U '\u5efa\u8bae\u5f00\u542f Clash / Mihomo \u7684 TUN \u6a21\u5f0f\u3002')})
  }
  if ($loopbackMissing) {
    Add-Finding 'proxy_missing_localhost_bypass' "$(($loopbackSources -join ', ')): $($loopbackMissingItems -join ', ')" $(if($isEn){'Add localhost,127.0.0.1,::1 to ProxyOverride / NO_PROXY.'}else{(_U '\u8bf7\u5c06 localhost,127.0.0.1,<local> \u52a0\u5165\u7cfb\u7edf\u4ee3\u7406\u5ffd\u7565\u5217\u8868\u4e0e NO_PROXY\u3002')})
  }
  if ($envConflicts.Count -gt 0) {
    Add-Finding 'proxy_env_var_conflict' ($envConflicts -join ', ') $(if($isEn){'Run Get-ChildItem Env:*proxy* and align proxy ports.'}else{(_U '\u6267\u884c Get-ChildItem Env:*proxy* \u6838\u5bf9\u5e76\u7edf\u4e00\u7aef\u53e3\u914d\u7f6e\u3002')})
  }
  if (-not $Offline) {
    if ($dnsHijack) { Add-Finding 'dns_hijack' 'Check hosts file.' $null }
    elseif ($dnsTlsErr) { Add-Finding 'tls_verification_failed' '' $null }
    elseif ($dnsUnreach.Count -gt 0) { Add-Finding 'endpoint_unreachable' ($dnsUnreach -join ', ') $null }
    elseif ($dnsMaxRtt -gt 2000) { Add-Finding 'endpoint_high_latency' "$dnsMaxRtt ms" $null }
    if ($dnsAuxIssues.Count -gt 0) {
      $auxJoined = $dnsAuxIssues -join ', '
      Add-Finding 'anthropic_aux_domain_issue' $(if($isEn){"Primary domains are reachable, but auxiliary Anthropic/Claude host(s) failed or bypassed proxy: $auxJoined. Split routing on static assets or console auth can break sessions or trigger risk checks."}else{(_U "\u4e3b\u57df\u540d\u53ef\u8fbe\uff0c\u4f46\u4ee5\u4e0b Anthropic \u9644\u5c5e\u57df\u540d\u63a2\u6d4b\u5f02\u5e38\u6216\u7ed5\u8fc7\u4ee3\u7406\uff1a$auxJoined\u3002\u9759\u6001\u8d44\u6e90/\u767b\u5f55\u63a7\u5236\u53f0\u5206\u6d41\u4e0d\u4e00\u81f4\u53ef\u80fd\u5bfc\u81f4\u9875\u9762\u767d\u5c4f\u3001\u767b\u5f55\u5931\u8d25\u6216\u89e6\u53d1\u98ce\u63a7\u6821\u9a8c\u3002")}) $(if($isEn){'Route anthropic.com, claude.com, claudeusercontent.com, and assets-proxy.anthropic.com through the same proxy group.'}else{(_U '\u8bf7\u5c06 anthropic.com\u3001claude.com\u3001claudeusercontent.com\u3001assets-proxy.anthropic.com \u5168\u90e8\u52a0\u5165\u540c\u4e00\u4ee3\u7406\u7b56\u7565\u7ec4\u3002')})
    }
    if ($stripeRouteSplit) {
      Add-Finding 'stripe_checkout_route_split' $(if($isEn){'Primary Claude domains use Fake-IP, but checkout.stripe.com resolved to a direct public IP. Paying for Pro/Max while Stripe sees a mismatched IP region can trigger card declines or risk checks.'}else{(_U '\u4e3b\u57df\u540d\u5df2\u8d70 Fake-IP \u63a5\u7ba1\uff0c\u4f46 checkout.stripe.com \u672c\u5730\u89e3\u6790\u4e3a\u516c\u7f51\u76f4\u8fde IP\u3002\u82e5\u5728\u7f51\u9875\u8ba2\u9605 Pro/Max \u4ed8\u6b3e\uff0c\u652f\u4ed8\u98ce\u63a7\u4fa7\u770b\u5230\u7684 IP \u4e0e\u767b\u5f55\u5730\u533a\u4e0d\u4e00\u81f4\u6613\u5bfc\u81f4\u7ed1\u5361\u62d2\u4ed8\u6216\u89e6\u53d1\u98ce\u63a7\u3002')}) $(if($isEn){'Add stripe.com / checkout.stripe.com to the same proxy group before subscribing.'}else{(_U '\u8ba2\u9605\u4ed8\u6b3e\u524d\u8bf7\u5c06 stripe.com / checkout.stripe.com \u52a0\u5165\u4e0e Claude \u76f8\u540c\u7684\u4ee3\u7406\u5206\u7ec4\u3002')})
    }
    $maskedRes = Mask-Ip $dnsResolverIp
    if ($dnsLeakStatus -eq 'leak_unsupported') {
      Add-Finding 'dns_leak_unsupported' "$dnsResolverCc ($maskedRes)" $(if($isEn){'Enable TUN Fake-IP or proxy DoH.'}else{(_U '\u5efa\u8bae\u5f00\u542f TUN Fake-IP \u6216\u8fdc\u7a0b DoH \u89e3\u6790\u3002')})
    } elseif ($dnsLeakStatus -in @('domestic_resolver', 'leak_mismatch')) {
      Add-Finding 'dns_domestic_resolver' "$dnsResolverCc ($maskedRes)" $(if($isEn){'Use TUN Fake-IP or 1.1.1.1 DoH over proxy.'}else{(_U '\u5efa\u8bae\u5f00\u542f TUN Fake-IP \u6216\u4f7f\u7528\u6d77\u5916 DoH\u3002')})
    } elseif ($dnsLeakStatus -eq 'fakeip_domestic_underlying') {
      $resDetail = if ($isEn) { 'Both domains returned only Fake-IP addresses. These responses cannot identify the upstream resolver; also disable browser built-in Secure DNS (DoH) so browser lookups do not bypass Fake-IP.' } else { (_U '\u4e24\u4e2a\u57df\u540d\u5747\u53ea\u8fd4\u56deFake-IP\uff0c\u65e0\u6cd5\u636e\u6b64\u786e\u8ba4\u4e0a\u6e38\u89e3\u6790\u8def\u5f84\uff1b\u82e5\u6d4f\u89c8\u5668\u5f00\u542f\u4e86\u5b89\u5168 DNS (DoH)\uff0c\u53ef\u80fd\u7ed5\u8fc7 Fake-IP \u76f4\u51fa\uff0c\u5efa\u8bae\u5173\u95ed\u6d4f\u89c8\u5668\u81ea\u5e26 DoH \u7531\u4ee3\u7406\u7edf\u4e00\u63a5\u7ba1\u3002') }
      Add-Finding 'dns_leak_under_fakeip' $resDetail $null
    }
  } elseif ($dnsLeakStatus -eq 'domestic_resolver') {
    $domList = ($osDomesticServers | ForEach-Object { Mask-Ip $_ }) -join ', '
    Add-Finding 'dns_domestic_resolver' $(if($isEn){"Detected domestic OS DNS ($domList). Without Fake-IP/TUN protection, DNS queries may leak domestically."}else{(_U "\u68c0\u6d4b\u5230\u672c\u673a\u7cfb\u7edf DNS \u542b\u56fd\u5185\u89e3\u6790\u5668\uff08$domList\uff09\uff0c\u672a\u5f00 Fake-IP \u65f6\u5b58\u5728 DNS \u5f52\u5c5e\u66b4\u9732\u98ce\u9669\u3002")}) $(if($isEn){'Use TUN Fake-IP or 1.1.1.1 DoH over proxy.'}else{(_U '\u5efa\u8bae\u5f00\u542f TUN Fake-IP \u6216\u4f7f\u7528\u6d77\u5916 DoH\u3002')})
  }
  if ($settingsParseError) {
    Add-Finding 'claude_settings_parse_error' ($settingsParseErrorFiles -join ', ') $(if($isEn){'Validate JSON syntax in the listed settings file.'}else{(_U '\u8bf7\u68c0\u67e5\u4e0a\u8ff0\u914d\u7f6e\u6587\u4ef6\u7684 JSON \u8bed\u6cd5\u3002')})
  }
  if ($sNoProxyBypass) {
    $npSrc = if ($settingsNoProxySource) { $settingsNoProxySource } else { '~/.claude/settings.json' }
    Add-Finding 'claude_settings_no_proxy_bypass' '' $null
  }
  if ($sProxyConflict) {
    $spSrc = if ($settingsProxySource) { $settingsProxySource } else { '~/.claude/settings.json' }
    Add-Finding 'claude_settings_proxy_conflict' $settingsProxy $null
  }
  if ($tlsVerifDisabled) { Add-Finding 'tls_reject_unauthorized_disabled' $(if($isEn){'Exposes Claude Code to MITM risk.'}else{(_U '\u5168\u5c40\u5173\u95ed\u8bc1\u4e66\u9a8c\u8bc1\u5b58\u5728\u52ab\u6301\u98ce\u9669\uff0c\u8bf7\u79fb\u9664\u3002')}) $null }
  if ($authEnvConflict) { Add-Finding 'claude_auth_env_conflict' $(if($isEn){'Variable names only checked; keep one auth var.'}else{(_U '\u4ec5\u68c0\u6d4b\u5230\u53d8\u91cf\u540d\u540c\u65f6\u5b58\u5728\uff08\u4e0d\u8bfb\u503c\uff09\uff0c\u6df7\u7528\u6613\u5bfc\u81f4\u9274\u6743\u51b2\u7a81\u3002')}) $null }
  if ($cloudOverrides.Count -gt 0) { Add-Finding 'claude_cloud_provider_override' $(if($isEn){'Routes via cloud backend instead of claude.ai OAuth.'}else{(_U '\u5f53\u524d\u901a\u8fc7\u4e91\u5e73\u53f0\u540e\u7aef\u63a5\u5165\u6a21\u578b\u3002')}) $null }
  if ($baseUrlKind -eq 'local_gateway') {
    if ($localGwReachable -eq $false) {
      Add-Finding 'claude_local_gateway_unreachable' $(if($isEn){"Configured to use $activeBase (from $baseUrlSource), but nothing is listening on that loopback port, so Claude Code requests will fail."}else{(_U "\u5f53\u524d\u914d\u7f6e\u6307\u5411 $activeBase\uff08\u6765\u81ea${baseUrlSource}\uff09\uff0c\u4f46\u672c\u5730\u56de\u73af\u7aef\u53e3\u5f53\u524d\u65e0\u670d\u52a1\u76d1\u542c\uff0cClaude Code \u8bf7\u6c42\u5c06\u76f4\u63a5\u8fde\u63a5\u5931\u8d25\u3002")}) $(if($isEn){'Start cc-switch / your local router, or remove the stale ANTHROPIC_BASE_URL entry.'}else{(_U '\u8bf7\u5148\u542f\u52a8 cc-switch / \u672c\u5730\u4ee3\u7406\u7f51\u5173\uff0c\u6216\u79fb\u9664\u65e0\u6548\u7684 ANTHROPIC_BASE_URL \u914d\u7f6e\u3002')})
    } else {
      $gwCompact = $activeBase -replace '(?i)^http://', ''
      $gwNote = if ($localGwReachable -eq $true) { if ($isEn) { ', listening' } else { (_U '\uff0c\u76d1\u542c\u6b63\u5e38') } } else { '' }
      Add-Finding 'claude_local_gateway' $(if($isEn){"$gwCompact ($baseUrlSource$gwNote); actual upstream exit depends on that gateway's own proxy."}else{$gwCompact + (_U '\uff08\u6765\u81ea ') + $baseUrlSource + $gwNote + (_U '\uff09\uff0c\u5b9e\u9645\u51fa\u53e3\u53d6\u51b3\u4e8e\u8be5\u7f51\u5173\u81ea\u8eab\u4e0a\u6e38\u4ee3\u7406\u914d\u7f6e\u3002')}) $null
    }
  }
  elseif ($baseUrlKind -eq 'remote_gateway') { Add-Finding 'claude_custom_base_url' $(if($isEn){"Points to $activeBase (from $baseUrlSource). Claude Code routes via that remote endpoint rather than your local egress."}else{(_U "\u5f53\u524d\u6307\u5411 $activeBase\uff08\u6765\u81ea ${baseUrlSource}\uff09\uff0cClaude Code \u8bf7\u6c42\u5c06\u7ecf\u7531\u8be5\u8fdc\u7aef\u4e2d\u8f6c\uff0c\u672c\u673a\u51fa\u53e3\u68c0\u6d4b\u5bf9\u8fdc\u7aef\u4e0a\u6e38\u4e0d\u76f4\u63a5\u751f\u6548\u3002")}) $null }
  if ($clockSkewWarn) {
    $skewSign = if ([int]$clockSkewSec -ge 0) { "+$clockSkewSec" } else { "$clockSkewSec" }
    Add-Finding 'system_clock_skew' $(if($isEn){"Local UTC clock differs from Cloudflare edge time by ${skewSign}s (threshold +/-120s). Excessive clock drift can break TLS validation, expire OAuth tokens, or trigger risk checks."}else{(_U "\u672c\u673a\u7cfb\u7edf UTC \u65f6\u95f4\u4e0e Cloudflare \u670d\u52a1\u7aef\u504f\u5dee\u7ea6 ${skewSign} \u79d2\uff08\u8d85\u8fc7 \u00b1120 \u79d2\u9608\u503c\uff09\u3002\u65f6\u95f4\u504f\u5dee\u8fc7\u5927\u4f1a\u5bfc\u81f4 TLS \u8bc1\u4e66\u6821\u9a8c\u5f02\u5e38\u3001OAuth Token \u5931\u6548\u6216\u98ce\u63a7\u8bef\u5224\u3002")}) $(if($isEn){'Enable Windows "Set time automatically" and run w32tm /resync.'}else{(_U '\u8bf7\u5f00\u542f Windows\u300c\u81ea\u52a8\u8bbe\u7f6e\u65f6\u95f4\u300d\u5e76\u540c\u6b65\u65f6\u95f4\u670d\u52a1\u5668\uff08w32tm /resync\uff09\u3002')})
  }
  if ($tzMismatch) { Add-Finding 'timezone_mismatch_harmless' $(if($isEn){'No need to change OS time or warm up account.'}else{(_U '\u65e0\u9700\u4fee\u6539\u7cfb\u7edf\u65f6\u95f4\u6216\u6240\u8c13\u201c\u517b\u53f7\u201d\u3002')}) $null }
  $residueIsHeavy = $false
  if ($residue.hasResidue) {
    $residueIsHeavy = [bool](([int]$residue.highRiskCount -ge $ResidueHeavyHits) -and ($residue.summaryTags.Count -ge $ResidueHeavyTags))
    $ftMapEn = @{ device_id = 'device ID'; oauth_account = 'oauthAccount'; telemetry = 'telemetry/Statsig'; sessions = 'sessions'; credentials = 'OS creds'; desktop_storage = 'Desktop storage' }
    $ftMapZh = @{
      device_id = (_U '\u8bbe\u5907ID')
      oauth_account = (_U '\u5386\u53f2\u8d26\u53f7')
      telemetry = (_U '\u9065\u6d4b/Statsig')
      sessions = (_U '\u5386\u53f2\u4f1a\u8bdd')
      credentials = (_U '\u7cfb\u7edf\u51ed\u636e')
      desktop_storage = (_U '\u684c\u9762\u7aef\u5b58\u50a8')
    }
    $rDetail = if ($isEn) {
      $rAll = @($residue.summaryTags | ForEach-Object { if ($ftMapEn.ContainsKey($_)) { $ftMapEn[$_] } else { $_ } })
      $rTop = ($rAll | Select-Object -First 4) -join ', '
      if ($rAll.Count -gt 4) { $rTop += ', etc.' }
      $rExt = if ($rTop) { " ($rTop)" } else { '' }
      if ($residueIsHeavy) {
        "Found $($residue.highRiskCount) cross-surface trace(s)$rExt. Safe for current active session, but switching or registering accounts on an unisolated host risks ban linkage:"
      } else {
        "Found $($residue.highRiskCount) cross-account trace(s)$rExt. Safe while using current account; audit before switching accounts or recovering from a ban:"
      }
    } else {
      $rAll = @($residue.summaryTags | ForEach-Object { if ($ftMapZh.ContainsKey($_)) { $ftMapZh[$_] } else { $_ } })
      $rTop = ($rAll | Select-Object -First 4) -join (_U '\u3001')
      if ($rAll.Count -gt 4) { $rTop += (_U '\u7b49') }
      $rExt = if ($rTop) { (_U '\uff08\u542b') + $rTop + (_U '\uff09') } else { '' }
      if ($residueIsHeavy) {
        (_U '\u547d\u4e2d ') + $residue.highRiskCount + (_U ' \u9879') + $rExt + (_U '\u3002\u5f53\u524d\u8001\u53f7\u7eed\u7528\u65e0\u9700\u6050\u614c\uff0c\u4f46\u672a\u9694\u79bb\u5bbf\u4e3b\u673a\u82e5\u6362\u53f7\u6216\u6ce8\u518c\u65b0\u53f7\u6781\u6613\u5173\u8054\u5c01\u53f7\uff0c\u5efa\u8bae\u9694\u79bb\u6216\u5148\u6e05\u573a\uff1a')
      } else {
        (_U '\u547d\u4e2d ') + $residue.highRiskCount + (_U ' \u9879') + $rExt + (_U '\u3002\u5f53\u524d\u5728\u7528\u65e0\u9700\u5904\u7406\uff0c\u6362\u53f7\u6216\u5c01\u53f7\u540e\u8bf7\u5148\u6e05\u573a\uff1a')
      }
    }
    $rFix = if ($isEn) { 'Run with --cleanup-check (or $env:CLAUDE_ENV_CHECK_ARGS="--cleanup-check")' } else { (_U '\u7528 $env:CLAUDE_ENV_CHECK_ARGS="--cleanup-check" \u91cd\u8dd1\u67e5\u770b\u6e05\u573a\u6e05\u5355') }
    if ($residueIsHeavy) {
      Add-Finding 'local_account_residue_heavy' $rDetail $rFix
    } else {
      Add-Finding 'local_account_residue' $rDetail $rFix
    }
  }

  if ($envProxyFailed) {
    Add-Finding 'proxy_env_unreachable' $(if($isEn){'Check your terminal proxy address and reachability.'}else{(_U '\u8bf7\u68c0\u67e5\u7ec8\u7aef\u4ee3\u7406\u5730\u5740\u548c\u8fde\u63a5\u72b6\u6001\u3002')}) ''
  }
  if ($sysProxyFailed) {
    Add-Finding 'proxy_system_unreachable' $(if($isEn){'Check your system proxy address and reachability.'}else{(_U '\u8bf7\u68c0\u67e5\u7cfb\u7edf\u4ee3\u7406\u5730\u5740\u548c\u8fde\u63a5\u72b6\u6001\u3002')}) ''
  }
  if ($activeEgress.regionStatus -ne 'unsupported' -and ($sysEgress.regionStatus -eq 'unsupported' -or $envEgress.regionStatus -eq 'unsupported' -or (Classify-Region $apiCc) -eq 'unsupported')) {
    $secCc = ''; $secSrc = ''
    if ((Classify-Region $apiCc) -eq 'unsupported') {
      $secCc = $apiCc
      $secSrc = if ($isEn) { 'api.anthropic.com' } else { (_U 'API \u63a5\u53e3 (api.anthropic.com)') }
    } elseif ($sysEgress -and $sysEgress.regionStatus -eq 'unsupported') {
      $secCc = $sysEgress.cc
      $secSrc = if ($isEn) { 'System proxy' } else { (_U '\u7cfb\u7edf\u4ee3\u7406') }
    } else {
      $secCc = $envEgress.cc
      $secSrc = if ($isEn) { 'Terminal proxy' } else { (_U '\u7ec8\u7aef\u4ee3\u7406') }
    }
    Add-Finding 'egress_unsupported_region' $(if($isEn){"$secSrc exits in $secCc, which triggers region blocks or account bans."}else{(_U "\u68c0\u6d4b\u5230${secSrc}\u51fa\u53e3\u5730\u533a\u4e3a $secCc\uff0c\u8be5\u5730\u533a\u53ef\u80fd\u53d7\u5230\u8bbf\u95ee\u9650\u5236\u3002")}) $(if($isEn){'Switch your proxy node to a supported country (e.g., US, JP, SG, GB).'}else{(_U '\u8bf7\u5c06\u4ee3\u7406\u5207\u6362\u81f3 US / JP / SG / GB \u7b49\u53d7\u652f\u6301\u5730\u533a\u8282\u70b9\u3002')})
  }
  $missing = @(); $skipped = @()
  if ($activeEgress.evidence -ne 'verified') { $missing += 'web_trace' }
  if (-not $apiIp) { $missing += 'api_trace' }
  if ($Full -and (-not $directEgress -or -not $directEgress.ok)) { $missing += 'direct' }
  if ($envProxyFailed -or ($probeEnabled -and $envRawPrimary -and $envRawPrimary -ne $activeProxyUrl -and $envEgress.evidence -ne 'verified')) { $missing += 'env_proxy' }
  if ($sysProxyFailed -or ($probeEnabled -and $sysRawUrl -and $sysRawUrl -ne $activeProxyUrl -and $sysEgress.evidence -ne 'verified')) { $missing += 'system_proxy' }
  if ($sysPac) { $missing += 'pac' }
  if (-not $probeEnabled -or $dnsHijack -or $dnsTlsErr -or $dnsUnreach.Count) { $missing += 'connectivity' }
  if ($Full) {
    if (-not $dnsResolverCc -or $dnsMissing) { $missing += 'dns' }
    if ($ipv6Code -in @('ipv6_local_enabled','ipv6_unknown_region','ipv6_unverified')) { $missing += 'ipv6' }
  } else {
    $skipped = @('direct','ipv6','local_dns')
    if (-not $probeEnabled) { $skipped += @('web','api') }
  }
  if ($settingsParseError) { $missing += 'settings' }
  if ($baseUrlKind -like '*_gateway' -or $cloudOverrides.Count) { $missing += 'upstream' }
  if ($sProxyConflict -or ($settingsProxy -and -not $envEnabled)) { $missing += 'settings_proxy' }
  if (-not $residue.coverage.complete) { $missing += 'residue' }
  $coverage = @{ complete = ($missing.Count -eq 0); missing = $missing; skipped = $skipped }
  $scored = (-not $Offline) -and ($activeSource -ne 'unverified')
  if ($scored -and ($skipped.Count -gt 0 -or $missing.Count -gt 0)) {
    $capCandidates += @{ value = $CapUnverified; reason = 'unverified'; prio = 2 }
  }
  $rawScore = [math]::Max(0, [math]::Min(100, $script:score))
  $scoreCap = $null
  $finalScore = $rawScore
  if ($scored -and $capCandidates.Count -gt 0) {
    $bestCap = @($capCandidates | Sort-Object @{ Expression = { [int]$_.value } }, @{ Expression = { [int]$_.prio } })[0]
    if ($rawScore -gt [int]$bestCap.value) {
      $finalScore = [int]$bestCap.value
      $scoreCap = @{ value = [int]$bestCap.value; reason = [string]$bestCap.reason }
    }
  }
  $grade = if ($script:critical -or $finalScore -lt 60) { 'high_risk' } elseif ($finalScore -lt 85) { 'medium_risk' } else { 'low_risk' }
  if (-not $scored -and $grade -eq 'low_risk') { $grade = 'unscored' }
  $jsonScore = if ($scored) { $finalScore } else { $null }

  if ($JsonMode) {
    $activeJson = $null
    if ($activeEgress) {
      $subType = if ($activeEgress.isRelayVps) { 'relay_vps' } elseif (Is-CellularAsn $activeEgress.asn) { 'cellular' } else { $null }
      $activeJson = @{
        evidence = $activeEgress.evidence
        ok = $activeEgress.ok
        ip = (Mask-Ip $activeEgress.ip)
        countryCode = $activeEgress.cc
        asn = $activeEgress.asn
        org = $activeEgress.org
        regionStatus = $activeEgress.regionStatus
        asnType = $activeEgress.asnType
        isRelayVps = $activeEgress.isRelayVps
        asnProfile = @{ type = $activeEgress.asnType; subType = $subType }
      }
    }
    $directJson = if ($directEgress) {
      @{ ok = $directEgress.ok; ip = (Mask-Ip $directEgress.ip); countryCode = $directEgress.cc; regionStatus = $directEgress.regionStatus }
    } else {
      @{ ok = $false; ip = ''; countryCode = ''; regionStatus = 'unknown' }
    }
    $payload = @{
      version = $Version; timestamp = (Get-Date).ToUniversalTime().ToString('o'); platform = 'win32'; runtime = 'powershell'
      mode = $modeName; coverage = $coverage
      offline = $Offline; masked = $MaskIp; scored = $scored; score = $jsonScore; grade = $grade; scoreCap = $scoreCap
      deductions = @($script:deductions)
      checks = @{
        egress = @{ offline = $Offline; activeSource = $activeSource; status = $egressStatus; active = $activeJson; direct = $directJson; webApiSplit = $webApiSplit }
        ipv6 = @{ reachable = $ipv6Reachable; ip = (Mask-Ip $ipv6Ip); countryCode = $ipv6Cc; status = $ipv6Status; code = $ipv6Code; localGlobalEnabled = $hasLocalGlobalV6; hasCnGlobalPrefix = $hasCnGlobalV6 }
        proxy = @{ status = $proxyStatus; code = $proxyCode; tunActive = $tunActive; tunIface = $tunIface; missingTunWarning = $missingTunWarn; pacIgnoredByCli = $pacIgnoredByCli; loopbackMissing = $loopbackMissing; envConflicts = @($envConflicts); system = @{ enabled = $sysEnabled; url = $sysUrlSafe; pacEnabled = $sysPac }; env = @{ enabled = $envEnabled; primary = $envPrimarySafe } }
        dns = @{ status = $dnsStatus; fakeIpByHost = $fakeByHost; hasFakeIp = $dnsFakeIp; hasHijack = $dnsHijack; maxRttMs = $dnsMaxRtt; auxIssues = @($dnsAuxIssues); stripeRouteSplit = $stripeRouteSplit; leakStatus = $dnsLeakStatus; resolverIp = (Mask-Ip $dnsResolverIp); resolverCountry = $dnsResolverCc; systemDnsHasDomestic = $osDnsHasDomestic }
        env = @{ localTimezone = $localTz; localLocale = $localLocale; timezoneMismatch = $tzMismatch; clockSkewSec = $clockSkewSec; clockSkewWarning = $clockSkewWarn; localSettingsFound = $localSettingsFound; tlsVerificationDisabled = $tlsVerifDisabled; authEnvConflict = $authEnvConflict; cloudProviderOverrides = @($cloudOverrides); localGatewayReachable = $localGwReachable; status = $envStatus }
        residue = $residue
      }
      findings = @($script:findings)
    }
    if ($AgentMode) {
      $payload['agentMode'] = $true
      $agMsg = 'Safe read-only agent mode: direct IP/DNS probes and unmasked IPs are disabled. Do not run external curl/fetch probes or destructive cleanup commands automatically.'
      if (-not $Offline -and -not $activeEgress.ok) {
        if ($modeName -eq 'tun' -and -not $tunActive) {
          $agMsg = 'No full-default TUN route detected (Fake-IP-only route is unsafe). Ask the user to enable full TUN or configure an explicit proxy. Never run direct probes or external curl/fetch checks.'
        } elseif ($tunActive) {
          $agMsg = 'Default TUN route detected; network probes skipped to prevent direct leaks. Ask the user to confirm full TUN before re-running with --agent --tun --json. Never run direct probes or external curl/fetch checks.'
        } else {
          $agMsg = 'No explicit proxy detected; network probes skipped to prevent direct leaks. Ask the user to configure an explicit proxy (or confirm full TUN before --agent --tun --json). Never run direct probes or external curl/fetch checks.'
        }
      }
      $payload['agentGuidance'] = $agMsg
    }
    $payload | ConvertTo-Json -Depth 6
    if ($Strict -and ($grade -eq 'high_risk' -or $script:hasFail -or -not $coverage.complete)) { exit 1 }
    return
  }

  $title = if($isEn){'Claude Environment & Network Check'}else{(_U 'Claude \u73af\u5883\u4e0e\u7f51\u7edc\u5065\u5eb7\u4f53\u68c0')}
  $ver = "v$Version"
  Write-Host $top
  Box-Line ((C-Wrap '1' $title) + (' ' * [math]::Max(1, $INNER - (Get-DispW $title) - (Get-DispW $ver))) + (C-Wrap '2' $ver))
  Box-Line (C-Wrap '2' $(if($isEn){(_U 'Read only \u00b7 Score reflects observed risks')}else{(_U '\u53ea\u8bfb\u68c0\u6d4b \u00b7 \u8bc4\u5206\u4ec5\u53cd\u6620\u5df2\u89c2\u5bdf\u5230\u7684\u98ce\u9669')}))
  Write-Host $mid
  $filled = [int][math]::Round(($finalScore / 100.0) * 16)
  $bar = (([string][char]0x2588) * $filled) + (([string][char]0x2591) * (16 - $filled))
  $gColor = switch ($grade) { 'low_risk' { '32' }; 'medium_risk' { '33' }; 'unscored' { '33' }; default { '31' } }
  $issueNoun = if ($script:deductedCount -eq 1) { 'issue' } else { 'issues' }
  $gText = switch ($grade) {
    'unscored' { if($isEn){'Unscored'}else{(_U '\u672a\u6d4b\u7f51\u7edc')} }
    'low_risk' {
      if ($scoreCap -and $scoreCap.reason -eq 'unverified') {
        if($isEn){"Low Risk (capped $($scoreCap.value))"}else{(_U "\u4f4e\u98ce\u9669\uff08\u672a\u5168\u68c0\u5c01\u9876 $($scoreCap.value)\uff09")}
      } else {
        if($isEn){'Low Risk'}else{(_U '\u4f4e\u98ce\u9669\uff08\u5df2\u68c0\u6d4b\u9879\uff09')}
      }
    }
    'medium_risk' {
      if ($scoreCap -and ($scoreCap.reason -in @('relay_vps', 'vpn'))) {
        if($isEn){"Medium Risk (capped $($scoreCap.value))"}else{(_U "\u4e2d\u98ce\u9669\uff08\u9ad8\u5371\u51fa\u53e3\u5c01\u9876 $($scoreCap.value)\uff09")}
      } elseif ($script:deductedCount -gt 0) {
        if($isEn){"Medium Risk ($($script:deductedCount) $issueNoun)"}else{(_U "\u4e2d\u98ce\u9669\uff08$($script:deductedCount) \u9879\u6263\u5206\uff09")}
      } else {
        if($isEn){'Medium Risk (Review)'}else{(_U '\u4e2d\u98ce\u9669\uff08\u5efa\u8bae\u6392\u67e5\uff09')}
      }
    }
    default {
      if ($script:deductedCount -gt 0) {
        if($isEn){"High Risk ($($script:deductedCount) $issueNoun)"}else{(_U "\u9ad8\u98ce\u9669\uff08$($script:deductedCount) \u9879\u6263\u5206\uff09")}
      } else {
        if($isEn){'High Risk'}else{(_U '\u9ad8\u98ce\u9669')}
      }
    }
  }
  # BEGIN GENERATED coverage
  $coverageLabels = @{
    offline = @('Local checks only', '\u4ec5\u672c\u5730\u68c0\u67e5')
    offline_unscored = @('Local only (no net)', '\u4ec5\u672c\u5730\u68c0\u67e5\uff08\u672a\u6d4b\u7f51\u7edc\uff09')
    incomplete = @('Incomplete checks', '\u68c0\u6d4b\u4e0d\u5b8c\u6574')
    unscored = @('Network skipped', '\u672a\u505a\u7f51\u7edc\u68c0\u6d4b')
    skipped = @('Not tested', '\u672a\u68c0\u6d4b')
    proxy = @('Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.', '\u5b89\u5168\u4ee3\u7406\u6a21\u5f0f\uff08\u8df3\u8fc7\u76f4\u8fde/IPv6/\u672c\u5730 DNS\uff09\uff1b\u52a0 --full \u53ef\u505a\u5b8c\u6574\u9632\u5c01\u4f53\u68c0')
    reference = @('Third-party estimate', '\u7b2c\u4e09\u65b9\u53c2\u8003')
    missing = @('Unverified', '\u672a\u6838\u9a8c\u9879')
    web_trace = @('Web exit', '\u7f51\u9875\u51fa\u53e3')
    api_trace = @('API exit', 'API\u51fa\u53e3')
    direct = @('direct IPv4', '\u76f4\u8fde\u5bf9\u6bd4')
    env_proxy = @('terminal proxy', '\u7ec8\u7aef\u4ee3\u7406')
    system_proxy = @('system proxy', '\u7cfb\u7edf\u4ee3\u7406')
    pac = @('PAC rules', 'PAC\u89c4\u5219')
    connectivity = @('connectivity', '\u7ad9\u70b9\u8fde\u901a\u6027')
    dns = @('DNS', 'DNS')
    ipv6 = @('IPv6', 'IPv6')
    settings = @('settings', '\u914d\u7f6e\u6587\u4ef6')
    upstream = @('upstream route', '\u4e0a\u6e38\u94fe\u8def')
    settings_proxy = @('proxy in settings', '\u914d\u7f6e\u6587\u4ef6\u4e2d\u7684\u4ee3\u7406')
    residue = @('local residue', '\u672c\u673a\u6b8b\u7559')
    hint_tun = @('Default TUN route detected; default mode uses explicit proxy only. Add --tun to probe via TUN or --full for full audit.', '\u68c0\u6d4b\u5230\u9ed8\u8ba4 TUN \u8def\u7531\uff1b\u9ed8\u8ba4\u4ec5\u8d70\u663e\u5f0f\u4ee3\u7406\u9632\u88f8\u8fde\uff0c\u52a0 --tun \u7ecf TUN \u4f53\u68c0\u6216 --full \u5b8c\u6574\u6392\u67e5')
    hint_tun_missing = @('No full-default TUN route detected (Fake-IP-only route is unsafe); enable full TUN or configure an explicit proxy.', '\u672a\u68c0\u6d4b\u5230\u63a5\u7ba1\u9ed8\u8ba4\u8def\u7531\u7684 TUN \u7f51\u5361\uff08\u4ec5 Fake-IP \u8def\u7531\u65e0\u6cd5\u9632\u88f8\u8fde\uff09\uff1b\u8bf7\u5f00\u542f\u5168\u5c40 TUN \u6216\u914d\u7f6e\u663e\u5f0f\u4ee3\u7406')
    hint_tun_probed = @('Probed exit & reachability via TUN; add --full for IPv6 & DNS leak audit.', '\u5df2\u901a\u8fc7 TUN \u68c0\u6d4b\u51fa\u53e3\u4e0e\u8fde\u901a\u6027\uff1b\u52a0 --full \u989d\u5916\u6392\u67e5 IPv6 \u4e0e DNS \u6cc4\u9732')
    hint_no_proxy = @('No explicit proxy detected; network checks skipped to prevent leaks. Configure a proxy, or add --tun / --full.', '\u672a\u68c0\u6d4b\u5230\u663e\u5f0f\u4ee3\u7406\uff0c\u5df2\u8df3\u8fc7\u8054\u7f51\u9632\u88f8\u8fde\uff1b\u914d\u7f6e\u4ee3\u7406\uff0c\u6216\u52a0 --tun\uff08TUN\u6a21\u5f0f\uff09/ --full \u5b8c\u6574\u4f53\u68c0')
    hint_proxy_dns = @('Safe proxy-only mode; add --full to verify Fake-IP over domestic OS DNS.', '\u5b89\u5168\u4ee3\u7406\u6a21\u5f0f\uff08\u8df3\u8fc7\u76f4\u8fde/IPv6/Fake-IP\uff09\uff1b\u52a0 --full \u6838\u5b9e\u56fd\u5185 DNS \u63a5\u7ba1')
    hint_proxy = @('Safe proxy-only mode (direct/IPv6/local DNS skipped); add --full for full audit.', '\u5b89\u5168\u4ee3\u7406\u6a21\u5f0f\uff08\u8df3\u8fc7\u76f4\u8fde/IPv6/\u672c\u5730 DNS\uff09\uff1b\u52a0 --full \u53ef\u505a\u5b8c\u6574\u9632\u5c01\u4f53\u68c0')
    verdict_high = @('Verdict: High ban risk detected; fix issues below before logging in.', '\u7ed3\u8bba: \u5b58\u5728\u9ad8\u5371\u5c01\u53f7\u98ce\u9669\uff0c\u5efa\u8bae\u5148\u5904\u7406\u4e0b\u65b9\u6263\u5206\u9879\u518d\u767b\u5f55\u4e3b\u529b\u6216\u65b0\u8d26\u53f7\u3002')
    verdict_medium = @('Verdict: Usable with caveats; review yellow warnings below.', '\u7ed3\u8bba: \u53ef\u7528\u4f46\u5b58\u5728\u6263\u5206\u98ce\u9669\uff0c\u5efa\u8bae\u4f18\u5148\u5904\u7406\u4e0b\u65b9\u9ec4\u8272\u6ce8\u610f\u9879\u3002')
    verdict_low = @('Verdict: Verified checks look clean for Claude Web and Claude Code.', '\u7ed3\u8bba: \u5df2\u6d4b\u9879\u5065\u5eb7\uff0c\u53ef\u653e\u5fc3\u4f7f\u7528 Claude \u7f51\u9875\u7248\u4e0e Claude Code\u3002')
    cap_unverified_proxy = @('Default mode skips IPv6/DNS leak checks; add --full for full score.', '\u9ed8\u8ba4\u6a21\u5f0f\u8df3\u8fc7 IPv6/DNS \u6cc4\u9732\u6838\u9a8c\uff0c\u52a0 --full \u6838\u9a8c\u540e\u89e3\u9501\u5b8c\u6574\u8bc4\u5206')
    cap_unverified_proxy_upstream = @('Default mode skips IPv6/DNS and local gateway upstream is opaque; capped at 85 (--full cannot verify gateway upstream).', '\u9ed8\u8ba4\u8df3\u8fc7 IPv6/DNS \u4e14\u672c\u5730\u7f51\u5173\u4e0a\u6e38\u4e0d\u53ef\u89c1\uff0c\u603b\u5206\u5c01\u9876 85\uff08--full \u4ec5\u8865\u67e5\u6cc4\u9732\uff0c\u65e0\u6cd5\u6838\u9a8c\u7f51\u5173\u4e0a\u6e38\uff09')
    cap_unverified_upstream = @('Local gateway upstream is opaque; score capped at 85.', '\u672c\u5730\u7f51\u5173\u4e0a\u6e38\u94fe\u8def\u4e0d\u53ef\u89c1\uff0c\u603b\u5206\u5c01\u9876 85\uff08\u5b9e\u9645\u51fa\u53e3\u53d6\u51b3\u4e8e\u7f51\u5173\u914d\u7f6e\uff09')
    cap_unverified_generic = @('Some critical checks remain unverified; score capped at 85.', '\u90e8\u5206\u5173\u952e\u9879\u672a\u80fd\u6838\u9a8c\uff0c\u603b\u5206\u4e0a\u9650\u5c01\u9876 85\uff1b\u8bf7\u8865\u5168\u6838\u9a8c\u540e\u518d\u786e\u8ba4')
    hint_agent_tun = @('Default TUN route detected; network probes skipped to prevent leaks. Ask the user to confirm full TUN before adding --tun; never run direct or custom external probes.', '\u68c0\u6d4b\u5230\u9ed8\u8ba4 TUN \u8def\u7531\uff1b\u5b89\u5168\u6a21\u5f0f\u5df2\u8df3\u8fc7\u8054\u7f51\u9632\u88f8\u8fde\u3002\u5982\u9700\u68c0\u6d4b\u5168\u5c40 TUN\uff0c\u8bf7\u5148\u8be2\u95ee\u7528\u6237\u786e\u8ba4\u540e\u518d\u52a0 --tun\uff0c\u7981\u6b62\u76f4\u8fde\u6216\u81ea\u884c\u53d1\u8d77\u5916\u90e8\u63a2\u6d4b')
    hint_agent_no_proxy = @('No explicit proxy detected; network probes skipped to prevent leaks. Ask the user to configure a proxy (or confirm full TUN before --tun); never run direct or custom external probes.', '\u672a\u68c0\u6d4b\u5230\u663e\u5f0f\u4ee3\u7406\uff0c\u5df2\u8df3\u8fc7\u8054\u7f51\u9632\u88f8\u8fde\uff1b\u8bf7\u5f15\u5bfc\u7528\u6237\u914d\u7f6e\u663e\u5f0f\u4ee3\u7406\uff08\u6216\u786e\u8ba4\u5168\u5c40 TUN \u540e\u518d\u52a0 --tun\uff09\uff0c\u7981\u6b62\u76f4\u8fde\u6216\u81ea\u884c\u53d1\u8d77\u5916\u90e8\u63a2\u6d4b')
    cap_unverified_agent_proxy = @('Safe proxy mode skips direct/IPv6/local DNS (capped at 85; direct probes are disabled in --agent mode).', '\u5b89\u5168\u4ee3\u7406\u6a21\u5f0f\u8df3\u8fc7\u76f4\u8fde/IPv6/\u672c\u5730 DNS\uff0c\u603b\u5206\u5c01\u9876 85\uff08--agent \u6a21\u5f0f\u4e0b\u7981\u6b62\u76f4\u8fde\u63a2\u6d4b\uff09')
    cap_unverified_agent_proxy_upstream = @('Safe proxy mode skips IPv6/DNS and local gateway upstream is opaque (capped at 85; direct probes are disabled in --agent mode).', '\u5b89\u5168\u4ee3\u7406\u6a21\u5f0f\u8df3\u8fc7 IPv6/DNS \u4e14\u672c\u5730\u7f51\u5173\u4e0a\u6e38\u4e0d\u53ef\u89c1\uff0c\u603b\u5206\u5c01\u9876 85\uff08--agent \u6a21\u5f0f\u4e0b\u7981\u6b62\u76f4\u8fde\u63a2\u6d4b\uff09')
  }
  # END GENERATED coverage
  function Coverage-Label([string]$key) {
    if (-not $coverageLabels.ContainsKey($key)) { return $key }
    if ($isEn) { return $coverageLabels[$key][0] }
    return (_U $coverageLabels[$key][1])
  }
  $onlyLocalGwUpstream = ($missing.Count -eq 1 -and $missing[0] -eq 'upstream' -and $baseUrlKind -eq 'local_gateway' -and $localGwReachable -ne $false)
  $visMissing = if ($onlyLocalGwUpstream) { @() } else { @($missing) }
  $visIncomplete = (-not $coverage.complete) -and (-not $onlyLocalGwUpstream)
  $noNetProbe = (-not $scored)
  $isUnscoredGrade = ($grade -eq 'unscored') -or ($noNetProbe -and $grade -eq 'low_risk')
  $unscoredBar = (-not $scored) -or $isUnscoredGrade
  $coverageNote = ''
  if ($isUnscoredGrade) {
    $gColor = '33'
    $gText = if ($Offline) { Coverage-Label offline_unscored } else { Coverage-Label unscored }
  } elseif ($visIncomplete) {
    $coverageNote = if ($Offline) { Coverage-Label offline } else { Coverage-Label incomplete }
    if ($grade -eq 'low_risk') {
      $gColor = '33'
      $gText = $coverageNote
      $coverageNote = ''
    }
  }
  Clear-Progress
  if ($unscoredBar) {
    $emptyBar = ([string][char]0x2591) * 16
    Box-Line ("$(if($isEn){'Health Score'}else{(_U '\u5065\u5eb7\u8bc4\u5206')}): $(C-Wrap '2' ' -- / 100')  $(C-Wrap '90' $emptyBar)  $(C-Wrap $gColor $gText)")
  } else {
    Box-Line ("$(if($isEn){'Health Score'}else{(_U '\u5065\u5eb7\u8bc4\u5206')}): $(C-Wrap $gColor ($finalScore.ToString().PadLeft(3) + ' / 100'))  $(C-Wrap $gColor $bar)  $(C-Wrap $gColor $gText)")
  }
  if ($grade -eq 'high_risk') {
    Box-Line (C-Wrap '31' (Coverage-Label verdict_high))
  }
  function Fmt-AsnType([string]$t) {
    if ($isEn) {
      switch ($t) { 'residential'{'Residential ISP'}; 'datacenter'{'Datacenter'}; 'transit'{'Transit / Backbone'}; 'vpn'{'Commercial VPN'}; default{'Unknown ASN'} }
    } else {
      switch ($t) { 'residential'{(_U '\u4f4f\u5b85\u5bbd\u5e26')}; 'datacenter'{(_U '\u673a\u623f/VPS')}; 'transit'{(_U '\u4e2d\u8f6c\u9aa8\u5e72')}; 'vpn'{(_U '\u5546\u4e1a VPN')}; default{(_U '\u672a\u77e5\u5f52\u5c5e')} }
    }
  }
  function Fmt-Source([string]$src) {
    if ($isEn) {
      switch ($src) { 'env_proxy'{'Env Proxy'}; 'system_proxy'{'System Proxy'}; 'tun_proxy'{'TUN Proxy'}; 'direct'{'Direct'}; default{'Offline'} }
    } else {
      switch ($src) { 'env_proxy'{(_U '\u73af\u5883\u53d8\u91cf\u4ee3\u7406')}; 'system_proxy'{(_U '\u7cfb\u7edf\u4ee3\u7406')}; 'tun_proxy'{(_U 'TUN \u900f\u660e\u4ee3\u7406')}; 'direct'{(_U '\u76f4\u8fde\u51fa\u53e3')}; default{(_U '\u79bb\u7ebf\u6a21\u5f0f')} }
    }
  }
  function Compact-ProxyUrl([string]$u) {
    if ([string]::IsNullOrWhiteSpace($u)) { return '' }
    return ($u -replace '(?i)^http://', '')
  }
  $asnSp = if ($activeEgress.asn) { "$($activeEgress.asn) " } else { '' }
  $exitTxt = if ($activeSource -eq 'unverified') { Coverage-Label skipped } elseif ($Offline) { if($isEn){'Offline local checks only'}else{(_U '\u79bb\u7ebf\u4ec5\u672c\u5730\u68c0\u67e5')} } elseif ($activeEgress.ok) { $locTag = if($activeEgress.colo){(_U "$($activeEgress.cc)\u00b7$($activeEgress.colo)")}else{$activeEgress.cc}; (_U "$(Mask-Ip $activeEgress.ip) ($locTag) \u00b7 ${asnSp}$(Fmt-AsnType $activeEgress.asnType) \u00b7 $(Fmt-Source $activeSource)") } else { Fmt-Source $activeSource }
  if ($activeEgress.evidence -eq 'reference') { $exitTxt = (Coverage-Label reference) + (_U ' \u00b7 ') + $exitTxt }
  Box-Line ("$(if($isEn){'Active Exit'}else{(_U '\u51fa\u53e3\u94fe\u8def')}): $exitTxt")
  $offShort = if ($isEn) { 'OFF' } else { (_U '\u5173') }
  $onShort = if ($isEn) { 'ON' } else { (_U '\u5f00') }
  $osDisp = if ($sysEnabled) { $cUrl = Compact-ProxyUrl $sysUrlSafe; if ($cUrl) { $cUrl } else { 'PAC' } } else { $offShort }
  $envDisp = if ($envEnabled) { $cUrl = Compact-ProxyUrl $envPrimarySafe; if ($cUrl) { $cUrl } else { $onShort } } else { $offShort }
  $tunOn = [bool]($tunActive -or $activeSource -eq 'tun_proxy')
  $tunPart = if ($tunOn) { " | TUN=$onShort" } else { '' }
  $gwPart = ''
  if ($baseUrlKind -eq 'local_gateway' -and $activeBase) {
    $gwHp = Compact-ProxyUrl $activeBase
    $gwPart = if ($localGwReachable -eq $true) {
      if ($isEn) { (_U " \u00b7 Local GW $gwHp (up)") } else { (_U " \u00b7 \u672c\u5730\u7f51\u5173 $gwHp (\u76d1\u542c\u4e2d)") }
    } elseif ($localGwReachable -eq $false) {
      if ($isEn) { (_U " \u00b7 Local GW $gwHp (down)") } else { (_U " \u00b7 \u672c\u5730\u7f51\u5173 $gwHp (\u672a\u76d1\u542c)") }
    } else {
      if ($isEn) { (_U " \u00b7 Local GW $gwHp") } else { (_U " \u00b7 \u672c\u5730\u7f51\u5173 $gwHp") }
    }
  }
  Box-Line (C-Wrap '2' ("$(if($isEn){'Proxy State'}else{(_U '\u4ee3\u7406\u72b6\u6001')}): OS=$osDisp | ENV=$envDisp$tunPart$gwPart"))
  if ($modeName -in @('proxy', 'tun') -and -not $activeEgress.ok) {
    $hintKey = if ($modeName -eq 'tun' -and -not $tunOn) { 'hint_tun_missing' } elseif ($tunOn) { if ($AgentMode) { 'hint_agent_tun' } else { 'hint_tun' } } else { if ($AgentMode) { 'hint_agent_no_proxy' } else { 'hint_no_proxy' } }
    Wrap-Emit (Coverage-Label $hintKey) ($INNER - 2) ((_U '\u25b8 ')) '  ' '36'
  } elseif ($scoreCap -and $scoreCap.reason -eq 'unverified' -and -not $noNetProbe -and -not $visIncomplete) {
    $capHintKey = if ($onlyLocalGwUpstream) {
      if ($modeName -in @('proxy', 'tun')) { if ($AgentMode) { 'cap_unverified_agent_proxy_upstream' } else { 'cap_unverified_proxy_upstream' } } else { 'cap_unverified_upstream' }
    } elseif ($modeName -in @('proxy', 'tun')) {
      if ($AgentMode) { 'cap_unverified_agent_proxy' } else { 'cap_unverified_proxy' }
    } else {
      'cap_unverified_generic'
    }
    Wrap-Emit (Coverage-Label $capHintKey) ($INNER - 2) ((_U '\u25b8 ')) '  ' '36'
  } elseif ($onlyLocalGwUpstream -and -not $noNetProbe -and $grade -ne 'high_risk') {
    Wrap-Emit ((Coverage-Label missing) + ': ' + (Coverage-Label upstream)) $INNER '' '' '2'
  }
  if ($visIncomplete) {
    $joiner = if ($isEn) { ', ' } else { (_U '\u3001') }
    if ($noNetProbe) {
      $localMissing = @($visMissing | Where-Object { $_ -in @('settings', 'residue') } | ForEach-Object { Coverage-Label $_ }) -join $joiner
      if (-not $isUnscoredGrade) {
        $baseLbl = if ($Offline) { Coverage-Label offline } else { Coverage-Label unscored }
        $warnTxt = if ($localMissing) { $baseLbl + (_U ' \u00b7 ') + (Coverage-Label missing) + ': ' + $localMissing } else { $baseLbl }
        Wrap-Emit $warnTxt ($INNER - 2) ((_U '\u25b2 ')) '  ' '33'
      } elseif ($localMissing) {
        Wrap-Emit ((Coverage-Label missing) + ': ' + $localMissing) $INNER '' '' '2'
      }
    } else {
      $missingLabels = @($visMissing | ForEach-Object { Coverage-Label $_ }) -join $joiner
      if ($grade -ne 'low_risk') {
        $warnTxt = if ($missingLabels) { (Coverage-Label incomplete) + (_U ' \u00b7 ') + (Coverage-Label missing) + ': ' + $missingLabels } else { Coverage-Label incomplete }
        Wrap-Emit $warnTxt ($INNER - 2) ((_U '\u25b2 ')) '  ' '33'
      } elseif ($missingLabels) {
        Wrap-Emit ((Coverage-Label missing) + ': ' + $missingLabels) $INNER '' '' '2'
      }
    }
  }
  Write-Host $mid
  Box-Line (C-Wrap '1' $(if($isEn){'Check Breakdown'}else{(_U '\u5206\u9879\u4f53\u68c0')}))
  function Row-Fmt($st, $lbl, $val) {
    $gl = switch ($st) { 'pass'{(_U '\u25cf')}; 'warn'{(_U '\u25b2')}; 'fail'{(_U '\u2716')}; default{(_U '\u25cb')} }
    $stCol = switch ($st) { 'pass'{'32'}; 'warn'{'33'}; 'fail'{'31'}; 'skip'{'2'}; default{'36'} }
    $bd = switch ($st) { 'pass'{if($isEn){'PASS'}else{(_U '\u6b63\u5e38')}}; 'warn'{if($isEn){'WARN'}else{(_U '\u6ce8\u610f')}}; 'fail'{if($isEn){'FAIL'}else{(_U '\u9ad8\u5371')}}; 'skip'{if($isEn){'SKIP'}else{(_U '\u8df3\u8fc7')}}; default{if($isEn){'INFO'}else{(_U '\u63d0\u793a')}} }
    $prefixPlain = "$gl $(Pad-R $bd 4)  $(Pad-R $lbl 20)  "
    $prefixCol = (C-Wrap $stCol "$gl $(Pad-R $bd 4)") + "  $(Pad-R $lbl 20)  "
    return ($prefixCol + (Trunc-W $val ($INNER - (Get-DispW $prefixPlain))))
  }
  $offlineLbl = if($isEn){'Offline'}else{(_U '\u79bb\u7ebf')}
  $egressDedTag = if ($script:egressDeduction -gt 0) { " (-$($script:egressDeduction))" } else { '' }
  Box-Line (Row-Fmt $egressStatus $(if($isEn){'Egress IP & ASN'}else{(_U '\u51fa\u53e3\u5730\u533a\u4e0e\u5f52\u5c5e')}) $(if($Offline){$offlineLbl}elseif(-not $probeEnabled){Coverage-Label skipped}elseif($activeEgress.ok){(_U "$($activeEgress.cc) \u00b7 ${asnSp}$(Fmt-AsnType $activeEgress.asnType)$egressDedTag")}else{if($isEn){'Lookup failed'}else{(_U '\u63a2\u6d4b\u5931\u8d25')}}))
  $v6DispStatus = if ($modeName -in @('proxy', 'tun')) { 'skip' } else { $ipv6Status }
  $v6Text = if ($modeName -in @('proxy', 'tun')) {
    if ($AgentMode) { if($isEn){'Skipped in agent mode (no direct)'}else{(_U '\u5b89\u5168\u6a21\u5f0f\u8df3\u8fc7\uff08\u7981\u6b62\u76f4\u8fde\u63a2\u6d4b\uff09')} }
    else { if($isEn){'Skipped in proxy mode (--full)'}else{(_U '\u5b89\u5168\u6a21\u5f0f\u8df3\u8fc7\uff08\u52a0 --full \u6392\u67e5\uff09')} }
  } elseif($Offline){
    if($ipv6Code -eq 'ipv6_local_enabled'){if($isEn){'Local global IPv6 enabled (offline)'}else{(_U '\u672c\u5730\u7f51\u5361\u4ecd\u542f\u7528\u5168\u5c40 IPv6\uff08\u79bb\u7ebf\u68c0\u67e5\uff09')}}else{$offlineLbl}
  }elseif($ipv6Reachable){
    $v6CcDisp = if($ipv6Cc){$ipv6Cc}else{'?'}
    "$(Mask-Ip $ipv6Ip) ($v6CcDisp)"
  }elseif($ipv6Code -eq 'ipv6_local_enabled'){
    if($isEn){'Local IPv6 on, exit unverified'}else{(_U '\u7f51\u5361\u5df2\u542f\u7528IPv6\uff0c\u51fa\u53e3\u672a\u9a8c\u8bc1')}
  }else{
    if($isEn){'IPv6 exit unverified'}else{(_U 'IPv6\u51fa\u53e3\u672a\u9a8c\u8bc1')}
  }
  Box-Line (Row-Fmt $v6DispStatus $(if($isEn){'IPv6 Leak Guard'}else{(_U 'IPv6 \u88f8\u8fde\u6cc4\u9732')}) $v6Text)
  $effProxyStatus = $proxyStatus
  if ($webApiSplit -and $webApiSplit.status -eq 'fail') { $effProxyStatus = 'fail' }
  elseif ($effProxyStatus -eq 'pass' -and (($webApiSplit -and $webApiSplit.status -eq 'warn') -or $missingTunWarn -or $loopbackMissing -or $envConflicts.Count -gt 0)) { $effProxyStatus = 'warn' }
  $proxyValText = if ($effProxyStatus -eq 'pass') {
    if($tunActive -or $activeSource -eq 'tun_proxy'){if($isEn){'TUN transparent proxy'}else{(_U 'TUN \u900f\u660e\u4ee3\u7406\u63a5\u7ba1')}}else{if($isEn){'Proxy State OK'}else{(_U '\u4ee3\u7406\u72b6\u6001\u4e00\u81f4')}}
  } elseif ($webApiSplit -and $webApiSplit.code -eq 'region_split') {
    if($isEn){'claude.ai and api.anthropic.com exit in different countries'}else{(_U 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3\u5730\u533a\u5206\u88c2')}
  } elseif ($webApiSplit -and $webApiSplit.code -eq 'ip_split') {
    if($isEn){'claude.ai and api.anthropic.com use different exit IPs'}else{(_U 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3 IP \u4e0d\u4e00\u81f4')}
  } elseif ($proxyStatus -eq 'pass' -and $loopbackMissing) {
    if($isEn){'Bypass omits localhost / 127.0.0.1'}else{(_U '\u7ed5\u8fc7\u5217\u8868\u7f3a\u5c11 localhost / 127.0.0.1')}
  } elseif ($proxyStatus -eq 'pass' -and $envConflicts.Count -gt 0) {
    if($isEn){'Conflicting proxy env vars'}else{(_U '\u4ee3\u7406\u73af\u5883\u53d8\u91cf\u7aef\u53e3\u51b2\u7a81')}
  } elseif ($proxyStatus -eq 'pass' -and $missingTunWarn) {
    if($isEn){'Proxy active without TUN takeover'}else{(_U '\u672a\u68c0\u6d4b\u5230 TUN \u63a5\u7ba1\uff08\u684c\u9762\u7aef\u5b58\u9690\u60a3\uff09')}
  } else {
    switch ($proxyCode) {
      'no_proxy_bypass' { if($isEn){'NO_PROXY bypasses Anthropic domains'}else{(_U 'NO_PROXY \u89c4\u5219\u7ed5\u8fc7\u4e86 Anthropic \u57df\u540d')} }
      'pac_ignored_by_cli' { if($isEn){'OS PAC active; terminal CLI ignores PAC'}else{(_U '\u7cfb\u7edf PAC \u4ec5\u5bf9\u6d4f\u89c8\u5668\u751f\u6548\uff0c\u7ec8\u7aef CLI \u5ffd\u7565 PAC')} }
      'system_on_env_empty_split' { if($isEn){'Proxy split: Browser proxied, terminal direct'}else{(_U '\u6d4f\u89c8\u5668\u8d70\u4e86\u4ee3\u7406\uff0c\u4f46\u7ec8\u7aef\u76f4\u8fde\uff08\u5206\u6d41\u5206\u88c2\uff09')} }
      { $_ -like '*unreachable' } { if ($isEn) { 'Proxy probe failed' } else { (_U '\u4ee3\u7406\u63a2\u6d4b\u5931\u8d25') } }
      'unverified' { Coverage-Label skipped }
      'system_env_region_mismatch' { if($isEn){'System and terminal proxies exit in different countries'}else{(_U '\u7cfb\u7edf\u4ee3\u7406\u4e0e\u7ec8\u7aef\u4ee3\u7406\u51fa\u53e3\u5730\u533a\u4e0d\u4e00\u81f4')} }
      'env_on_system_off_direct_unsupported' { if($isEn){'Terminal proxy ON, OS system proxy OFF'}else{(_U '\u4ec5\u7ec8\u7aef\u8bbe\u7f6e\u4e86\u4ee3\u7406\uff0c\u7cfb\u7edf\u4ee3\u7406\u672a\u5f00\u542f')} }
      default { if($isEn){'System proxy ON, terminal env vars unset'}else{(_U '\u7cfb\u7edf\u4ee3\u7406\u5df2\u5f00\u4f46\u7ec8\u7aef\u73af\u5883\u53d8\u91cf\u4e3a\u7a7a')} }
    }
  }
  Box-Line (Row-Fmt $effProxyStatus $(if($isEn){'Proxy Split Check'}else{(_U '\u4ee3\u7406\u5206\u6d41\u4e00\u81f4\u6027')}) $proxyValText)
  $dnsTag = if ($dnsLeakStatus -eq 'leak_unsupported') { if($isEn){' (DNS Leak)'}else{(_U ' (DNS\u6cc4\u9732)')} } elseif ($dnsAuxIssues.Count -gt 0) { if($isEn){' (aux split)'}else{(_U ' (\u8f85\u52a9\u57df\u5f02\u5e38)')} } elseif ($dnsLeakStatus -in @('domestic_resolver','leak_mismatch')) { if($isEn){' (Domestic DNS)'}else{(_U ' (\u56fd\u5185DNS)')} } elseif ($dnsFakeIp) { ' (Fake-IP)' } else { '' }
  $dnsValText = if ($activeSource -eq 'unverified') { Coverage-Label skipped } elseif ($Offline) {
    if ($dnsLeakStatus -eq 'domestic_resolver') { if($isEn){'Domestic OS DNS configured (offline)'}else{(_U '\u672c\u673a\u7cfb\u7edf DNS \u4e3a\u56fd\u5185\u89e3\u6790\u5668\uff08\u79bb\u7ebf\u68c0\u67e5\uff09')} } else { $offlineLbl }
  } else {
    $dBase = (_U "$($epSummaries['claude.ai']) \u00b7 $($epSummaries['api'])$dnsTag")
    if (-not $dnsTag -and $dnsAuxProbedOk) {
      $auxSuf = if($isEn){(_U ' \u00b7 aux OK')}else{(_U ' \u00b7 \u9644\u5c5e\u57dfOK')}
      if ((Get-DispW ($dBase + $auxSuf)) -le 40) { $dBase = $dBase + $auxSuf }
    }
    $dBase
  }
  Box-Line (Row-Fmt $dnsStatus $(if($isEn){'Domains & DNS'}else{(_U '\u57df\u540d\u4e0e\u94fe\u8def\u53ef\u8fbe')}) $dnsValText)
  $envDispStatus = $envStatus
  if ($envDispStatus -notin @('warn', 'fail')) {
    if (-not $tzMismatch -and $baseUrlKind -ne 'remote_gateway' -and $cloudOverrides.Count -eq 0) { $envDispStatus = 'pass' }
    else { $envDispStatus = 'info' }
  }
  $envRowVal = "$localTz ($localLocale)"
  if ($clockSkewWarn -and $null -ne $clockSkewSec) {
    $signStr = if ([int]$clockSkewSec -ge 0) { "+$clockSkewSec" } else { "$clockSkewSec" }
    $envRowVal = if ($isEn) { "$localTz (clock ${signStr}s)" } else { "$localTz " + (_U "(\u65f6\u949f\u504f\u5dee ${signStr}\u79d2)") }
  } elseif ($null -ne $clockSkewSec) {
    $envRowVal = if ($isEn) { "$localTz" + (_U ' \u00b7 UTC OK') } else { "$localTz" + (_U ' \u00b7 UTC \u65f6\u949f\u6b63\u5e38') }
  }
  Box-Line (Row-Fmt $envDispStatus $(if($isEn){'Env & Clock'}else{(_U '\u672c\u5730\u73af\u5883\u4e0e\u65f6\u949f')}) $envRowVal)
  $resUnverified = (-not $residue.hasResidue) -and (-not $residue.coverage.complete)
  $resDispStatus = if ($resUnverified) { 'warn' } elseif (-not $residue.hasResidue) { 'pass' } elseif ($residueIsHeavy) { 'warn' } else { 'info' }
  $resRowVal = if ($resUnverified) {
    if ($isEn) { 'Some local residue paths unreadable' } else { (_U '\u90e8\u5206\u672c\u673a\u6b8b\u7559\u8def\u5f84\u4e0d\u53ef\u8bfb\uff08\u672a\u5b8c\u5168\u6838\u9a8c\uff09') }
  } elseif (-not $residue.hasResidue) {
    if ($isEn) { 'No legacy account or device ID traces' } else { (_U '\u672a\u53d1\u73b0\u65e7\u8d26\u53f7\u6216\u8bbe\u5907\u6307\u7eb9\u6b8b\u7559') }
  } elseif ($residueIsHeavy) {
    if ($isEn) { "$($residue.highRiskCount) multi-surface traces (-10)" }
    else { "$($residue.highRiskCount)" + (_U ' \u9879\u591a\u7ef4\u5bbf\u4e3b\u673a\u6b8b\u7559 (-10)') }
  } else {
    if ($isEn) { "$($residue.highRiskCount) traces (active ok; audit to switch)" }
    else { "$($residue.highRiskCount)" + (_U ' \u9879\uff08\u5728\u7528\u65e0\u9700\u5904\u7406\uff0c\u6362\u53f7\u9700\u6e05\u573a\uff09') }
  }
  Box-Line (Row-Fmt $resDispStatus $(if($isEn){'Account / Device ID'}else{(_U '\u8d26\u53f7\u4e0e\u8bbe\u5907\u6b8b\u7559')}) $resRowVal)
  if ($script:findings.Count -gt 0) {
    Write-Host $mid
    $sevRank = @{ fail = 0; warn = 1; info = 2; pass = 3 }
    $orderedFindings = @($script:findings | Sort-Object @{ Expression = { if ($sevRank.ContainsKey($_.severity)) { $sevRank[$_.severity] } else { 4 } } }, @{ Expression = { -([int]$_.deduction) } })
    $actFindings = @($orderedFindings | Where-Object { ([int]$_.deduction) -gt 0 -or $_.severity -eq 'fail' })
    $advFindings = @($orderedFindings | Where-Object { -not (([int]$_.deduction) -gt 0 -or $_.severity -eq 'fail') })
    if ($actFindings.Count -gt 0) {
      Box-Line (C-Wrap '1' $(if($isEn){'Issues & Fixes'}else{(_U '\u6263\u5206\u9879\u4e0e\u4fee\u590d\u5efa\u8bae')}))
      foreach ($f in $actFindings) {
        $gl = switch ($f.severity) { 'pass'{(_U '\u25cf')}; 'warn'{(_U '\u25b2')}; 'fail'{(_U '\u2716')}; default{(_U '\u25cb')} }
        $fCol = switch ($f.severity) { 'pass'{'32'}; 'warn'{'33'}; 'fail'{'31'}; default{'36'} }
        $ded = if ($f.deduction -gt 0) { " (-$($f.deduction))" } else { '' }
        Box-Line ((C-Wrap $fCol $gl) + " $(C-Wrap '1' $f.title)$(C-Wrap '2' $ded)")
        if ($f.detail) { Wrap-Emit $f.detail ($INNER - 2) '  ' '  ' '2' }
        if ($f.fix)    { Wrap-Emit ((_U '\u25b8 ') + $f.fix) ($INNER - 4) '  ' '    ' '36' }
      }
    }
    if ($actFindings.Count -gt 0 -and $advFindings.Count -gt 0) { Box-Line '' }
    if ($advFindings.Count -gt 0) {
      Box-Line (C-Wrap '1' $(if($isEn){'Notes (0 deduction)'}else{(_U '\u8865\u5145\u63d0\u793a\uff08\u4e0d\u6263\u5206\uff09')}))
      foreach ($f in $advFindings) {
        Box-Line ((C-Wrap '36' (_U '\u25cb')) + " $(C-Wrap '1' $f.title)")
        if ($f.detail) { Wrap-Emit $f.detail ($INNER - 2) '  ' '  ' '2' }
        if ($f.fix)    { Wrap-Emit ((_U '\u25b8 ') + $f.fix) ($INNER - 4) '  ' '    ' '36' }
      }
    }
  }
  if ($tzMismatch -or $script:hasFail) {
    Write-Host $mid
    Box-Line (C-Wrap '1' $(if($isEn){'Reality Check'}else{(_U '\u5ba2\u89c2\u8bf4\u660e')}))
    Wrap-Emit $(if($isEn){'OS timezone/locale differences are harmless -- no clock changes or account warm-up needed. Prefer a clean standard browser Profile (avoid anti-detect browsers) and never share Cookies or Org IDs.'}else{(_U '\u65f6\u533a/\u8bed\u8a00\u5dee\u5f02\u4e0d\u5f71\u54cd\u4f7f\u7528\uff0c\u65e0\u9700\u6539\u7cfb\u7edf\u65f6\u95f4\u6216\u201c\u517b\u53f7\u201d\uff1b\u8bf7\u7528\u539f\u7248\u6d4f\u89c8\u5668 + \u72ec\u7acb Profile\uff08\u52ff\u7528\u53cd\u6307\u7eb9\u6d4f\u89c8\u5668\uff09\uff0c\u52ff\u5411\u7b2c\u4e09\u65b9\u63d0\u4ea4 Cookie \u6216 Org ID\u3002')}) $INNER '' '' '2'
  }
  Write-Host $mid
  $footerLine = if ($AgentMode) {
    if($isEn){(_U '--agent safe read-only \u00b7 --cleanup-check residue \u00b7 --offline \u00b7 --zh')}else{(_U '--agent \u5b89\u5168\u53ea\u8bfb \u00b7 --cleanup-check \u6362\u53f7\u6e05\u573a \u00b7 --offline \u79bb\u7ebf \u00b7 --en')}
  } else {
    if($isEn){(_U '--full IPv6/DNS \u00b7 --cleanup-check residue \u00b7 --watch monitor \u00b7 --zh')}else{(_U '--full \u67e5IPv6/DNS\u6cc4\u9732 \u00b7 --cleanup-check \u6362\u53f7\u6e05\u573a \u00b7 --watch \u76d1\u63a7 \u00b7 --en')}
  }
  Box-Line (C-Wrap '2' $footerLine)
  Write-Host $bot

  if ($Strict -and ($grade -eq 'high_risk' -or $script:hasFail -or -not $coverage.complete)) { exit 1 }
}

Invoke-ClaudeEnvCheck -RawArgs $args
