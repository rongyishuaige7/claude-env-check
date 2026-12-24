<#
.SYNOPSIS
  claude-env-check v0.3.2 - Zero-dependency, read-only Claude network & environment check (Windows PowerShell 5.1+ / 7+).
  100% read-only: never modifies system settings and never reads credentials, cookies, tokens, or API keys.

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

  $Version = '0.3.2'
  $Lang = 'zh'
  $JsonMode = $false
  $NoColor = [bool]$env:NO_COLOR
  $MaskIp = $true
  $Offline = $false
  $Strict = $false
  $TimeoutMs = 5000
  $WatchMode = $false
  $WatchIntervalSec = 10
  $WatchCount = 0
  $CleanupMode = $false

  $argList = @()
  if ($RawArgs) { $argList += $RawArgs }
  if ($env:CLAUDE_ENV_CHECK_ARGS) {
    $argList += ($env:CLAUDE_ENV_CHECK_ARGS -split '\s+' | Where-Object { $_ -ne '' })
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
      '^(--show-ip|--full-ip|-ShowIp)$' { $MaskIp = $false; continue }
      '^(--offline|-Offline)$' { $Offline = $true; continue }
      '^(--strict|-Strict)$'   { $Strict = $true; continue }
      '^(--watch|-Watch)$'     { $WatchMode = $true; continue }
      '^(--cleanup-check|--residue|-CleanupCheck)$' { $CleanupMode = $true; continue }
      '^(--interval|-Interval)$' {
        $i++
        $sec = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$sec) -or $sec -lt 3 -or $sec -gt 300) {
          throw "Invalid --interval value (3-300 s)"
        }
        $WatchIntervalSec = $sec; continue
      }
      '^(--count|-Count)$' {
        $i++
        $cnt = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$cnt) -or $cnt -lt 0 -or $cnt -gt 1000) {
          throw "Invalid --count value (0-1000)"
        }
        $WatchCount = $cnt; continue
      }
      '^(--timeout|-TimeoutMs)$' {
        $i++
        $ms = 0
        if ($i -ge $argList.Count -or -not [int]::TryParse($argList[$i], [ref]$ms) -or $ms -lt 500 -or $ms -gt 60000) {
          throw "Invalid --timeout value (500-60000 ms)"
        }
        $TimeoutMs = $ms; continue
      }
      '^(-h|--help|-Help)$' {
        if ($Lang -eq 'en') {
          Write-Host "claude-env-check v$Version`nUsage: irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex`nFlags: --en, --zh, --json, --no-color, --mask-ip, --show-ip, --offline, --strict, --timeout <ms>, --watch, --interval <s>, --count <n>, --cleanup-check"
        } else {
          Write-Host (_U "claude-env-check v$Version`n\u7528\u6cd5: irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex`n\u53c2\u6570: --en, --zh, --json, --no-color, --mask-ip, --show-ip, --offline, --strict, --timeout <ms>, --watch, --interval <\u79d2>, --count <\u6b21>, --cleanup-check")
        }
        return
      }
      '^(-v|--version|-Version)$' { Write-Host $Version; return }
      default { throw "Unknown option: $a" }
    }
  }

  # Load System.Net.Http for Windows PowerShell 5.1 compatibility
  try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch {}

  function Redact-ProxyUrl([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    return ($Raw.Trim() -replace '([a-zA-Z][a-zA-Z0-9+.-]*://)?[^/@\s]+@', '$1***@')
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
      return "$($u.Host.ToLowerInvariant()):$p"
    } catch {
      return $Raw.Trim().ToLowerInvariant()
    }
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
    $acc = ''; $w = 0
    foreach ($ch in $s.ToCharArray()) {
      $cw = Get-DispW ([string]$ch)
      if ($w + $cw -gt ($maxW - 1)) { return ($acc + [char]0x2026) }
      $acc += $ch; $w += $cw
    }
    return $acc
  }
  function Is-AsciiWord([char]$c) {
    $n = [int]$c
    return (($n -ge 48 -and $n -le 57) -or ($n -ge 65 -and $n -le 90) -or ($n -ge 97 -and $n -le 122))
  }
  function Wrap-Emit([string]$text, [int]$maxW, [string]$prefix, [string]$contPrefix = '') {
    $t = $text.Trim()
    if (-not $t) { return }
    if ($contPrefix -eq '') { $contPrefix = $prefix }
    $noStart = (_U '\u3002\uff0c\u3001\uff1b\uff1a\uff01\uff1f\uff09\u300b\u3011\u300d\u300f\u201d\u2019') + '.,;:!?)'
    $cur = ''; $cw = 0; $emitted = $false
    foreach ($ch in $t.ToCharArray()) {
      if ($ch -eq "`n") {
        Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' '))
        $emitted = $true; $cur = ''; $cw = 0
        continue
      }
      $w = Get-DispW ([string]$ch)
      if ($cw + $w -gt $maxW) {
        $handled = $false
        if ($ch -eq ' ') {
          Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' '))
          $emitted = $true; $cur = ''; $cw = 0
          $handled = $true
        } elseif ((Is-AsciiWord $ch) -and $cur.Length -gt 0 -and (Is-AsciiWord $cur[$cur.Length - 1])) {
          $idx = $cur.Length - 1
          while ($idx -gt 0 -and (Is-AsciiWord $cur[$idx - 1])) { $idx-- }
          $wordLen = $cur.Length - $idx
          if ($idx -gt 0 -and $wordLen -le [int]($maxW * 0.45)) {
            $head = $cur.Substring(0, $idx).TrimEnd(' ')
            if ($head) {
              Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $head)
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
          if ($idx -gt 1 -and $moved -lt 4 -and $cur[$idx - 1] -ne ' ') { $idx--; $moved++ }
          $head = $cur.Substring(0, $idx).TrimEnd(' ')
          if ($head) {
            Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $head)
            $emitted = $true
            $cur = $cur.Substring($idx) + $ch
            $cw = Get-DispW $cur
            $handled = $true
          }
        }
        if (-not $handled) {
          Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur.TrimEnd(' '))
          $emitted = $true
          $cur = [string]$ch; $cw = $w
        }
      } else {
        $cur += $ch; $cw += $w
      }
    }
    if ($cur) { Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur) }
  }
  $INNER = 70
  $chH = [string][char]0x2500; $chV = [string][char]0x2502
  $top = ([string][char]0x256D) + ($chH * 72) + ([string][char]0x256E)
  $mid = ([string][char]0x251C) + ($chH * 72) + ([string][char]0x2524)
  $bot = ([string][char]0x2570) + ($chH * 72) + ([string][char]0x256F)
  function Box-Line([string]$c) { Write-Host ($chV + " " + (Pad-R (Trunc-W $c $INNER) $INNER) + " " + $chV) }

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
  $ResAsns = @(7922,7018,701,20115,22773,4713,2516,17676,7473,4657,2856,5089,3320,3215,1221,812,577,852,3462,4766,9318,4134,4837,9808,133357,33659,21928,20057,22394,6167,21949)
  $DcAsns  = @(16509,14618,15169,396982,8075,14061,20473,63949,24940,16276,31898,45102,132203,136907,9009,212238,60068,25820,906,54574,60781,28753,51167,12876,36352,13335,209242,46562,53667,398101,3223,49505,49981,62240,54600,21859,40676,46844,35916,63473,917,3214,138997,397373,398493,141039,199524,202425,49544,396356,47583,210644,50673,202053,8560,19318,36007,46606,139341,140061,209588,204957,62563,213230,398324)
  $TransitAsns = @(3257,174,6939,1299,2914,6453,3356)
  $RelayVpsAsns = @(25820,906,54574,54600,20473,14061,16509)

  function Is-RelayVpsAsn([string]$Asn) {
    $num = 0
    if ($Asn -match '(\d+)') { [void][int]::TryParse($Matches[1], [ref]$num) }
    return ($RelayVpsAsns -contains $num)
  }

  function Classify-Asn([string]$Asn, [string]$Org, [string]$Isp) {
    $num = 0
    if ($Asn -match '(\d+)') { [void][int]::TryParse($Matches[1], [ref]$num) }
    $label = "$Org $Isp".ToLowerInvariant()
    if ($label -match '\b(nordvpn|mullvad|expressvpn|surfshark|protonvpn|cyberghost|private internet access|pia vpn|windscribe|cloudflare warp|tailscale|hide\.me|ipvanish|warp)\b') { return 'vpn' }
    if ($VpnAsns -contains $num) { return 'vpn' }
    if ($ResAsns -contains $num) { return 'residential' }
    if ($TransitAsns -contains $num) { return 'transit' }
    if ($DcAsns -contains $num)  { return 'datacenter' }
    if ($label -match '\b(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|g-core|gcore|aeza|hostinger|kamatera|upcloud|ionos|interserver|serverius|i3d|clawcloud|greencloud|spartanhost|gthost|datapacket|v\.ps|hosting|cloud|datacenter|data center|vps|colocation|dedicated server)\b') { return 'datacenter' }
    if ($label -match '\b(gtt communications|cogent|hurricane electric|arelion|telia carrier|ntt communications|tata communications|lumen|level 3|tier 1|transit)\b') { return 'transit' }
    if ($label -match '\b(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|cellular|t-mobile|verizon wireless|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile)\b') { return 'residential' }
    return 'unknown'
  }

  function Invoke-HttpProbe([string]$Url, [string]$ProxyUrl, [string]$Method = 'GET', [int]$ReqTimeoutMs = 5000) {
    if ($ProxyUrl -and $ProxyUrl -match '^socks' -and $PSVersionTable.PSVersion.Major -lt 6) {
      $curlCmd = Get-Command curl.exe -ErrorAction SilentlyContinue
      if ($curlCmd) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
          $sec = [math]::Max(1, [int][math]::Ceiling($ReqTimeoutMs / 1000.0))
          $cArgs = @('-s', '-L', '--max-time', "$sec", '-x', $ProxyUrl, '-A', "claude-env-check/$Version")
          if ($Method -eq 'HEAD') { $cArgs += @('-I', '-o', 'NUL', '-w', '%{http_code}', $Url) }
          else { $cArgs += @('-w', "`n__CEC_CODE__:%{http_code}", $Url) }
          $rawOut = (& curl.exe @cArgs 2>$null) -join "`n"
          $sw.Stop()
          if ($Method -eq 'HEAD') {
            $sc = 0
            [void][int]::TryParse($rawOut.Trim(), [ref]$sc)
            return @{ ok = ($sc -gt 0); statusCode = $sc; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $(if($sc -eq 0){'curl failed'}else{$null}) }
          }
          $idx = $rawOut.LastIndexOf('__CEC_CODE__:')
          if ($idx -ge 0) {
            $sc = 0
            [void][int]::TryParse($rawOut.Substring($idx + 13).Trim(), [ref]$sc)
            $bText = $rawOut.Substring(0, $idx).TrimEnd("`r", "`n")
            return @{ ok = ($sc -gt 0); statusCode = $sc; body = $bText; timingMs = [int]$sw.ElapsedMilliseconds; error = $(if($sc -eq 0){'curl failed'}else{$null}) }
          }
        } catch {
          $sw.Stop()
          return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $_.Exception.Message }
        }
      }
    }
    $handler = New-Object System.Net.Http.HttpClientHandler
    if ([string]::IsNullOrWhiteSpace($ProxyUrl)) {
      $handler.UseProxy = $false
    } else {
      $handler.UseProxy = $true
      $handler.Proxy = New-Object System.Net.WebProxy($ProxyUrl)
    }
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
      return @{ ok = $false; statusCode = 0; body = ''; timingMs = [int]$sw.ElapsedMilliseconds; error = $_.Exception.Message }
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
      $clean = ($t -replace '^\.', '') -replace ':\d+$', ''
      if ($clean -in @('claude.ai', 'api.anthropic.com', 'anthropic.com') -or $clean.EndsWith('.anthropic.com') -or $clean.EndsWith('.claude.ai')) {
        $matched += $t
      }
    }
    return @{ bypassed = ($matched.Count -gt 0); matched = $matched }
  }

  function Check-LoopbackBypass([string]$RawBypass) {
    $tokens = @()
    foreach ($tok in ($RawBypass -split '[;,\s]+')) {
      $t = $tok.Trim().ToLowerInvariant()
      if ($t) { $tokens += $t }
    }
    $hasLocalhost = $false; $has127 = $false
    foreach ($t in $tokens) {
      if ($t -eq 'localhost' -or $t -eq '<local>' -or $t -eq '*.localhost') { $hasLocalhost = $true }
      if ($t -eq '127.0.0.1' -or $t.StartsWith('127.0.0.')) { $has127 = $true }
    }
    $missing = @()
    if (-not $hasLocalhost) { $missing += 'localhost' }
    if (-not $has127) { $missing += '127.0.0.1' }
    return @{ missingLoopback = ($missing.Count -gt 0); missingItems = $missing }
  }

  function Invoke-CleanupAudit {
    $isEn = ($Lang -eq 'en')
    $procs = @()
    try {
      $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(claude|AnthropicClaude)$' } | Select-Object -ExpandProperty ProcessName -Unique)
    } catch {}

    $candidates = @((Join-Path $HOME '.claude'), (Join-Path $HOME '.claude.json'), (Join-Path $HOME '.config\claude-code'))
    if ($env:APPDATA) { $candidates += (Join-Path $env:APPDATA 'Claude') }
    if ($env:LOCALAPPDATA) {
      $candidates += (Join-Path $env:LOCALAPPDATA 'AnthropicClaude')
      $candidates += (Join-Path $env:LOCALAPPDATA 'Claude')
    }
    $pathResults = @()
    $existingCount = 0
    foreach ($p in $candidates) {
      $exists = Test-Path $p
      if ($exists) { $existingCount++ }
      $disp = $p.Replace($HOME, '~')
      $pathResults += @{ path = $disp; exists = $exists }
    }

    $backups = @()
    foreach ($b in @('.claude\CLAUDE.md', '.claude\skills', '.claude\settings.json', '.claude\mcp.json')) {
      $fullB = Join-Path $HOME $b
      if (Test-Path $fullB) { $backups += ('~/' + ($b -replace '\\', '/')) }
    }

    # Key-name-only scan: never read .Value
    $envKeys = @()
    try {
      $envKeys = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(ANTHROPIC_|CLAUDE_)' -and $_.Name -ne 'CLAUDE_ENV_CHECK_ARGS' } | Select-Object -ExpandProperty Name | Sort-Object -Unique)
    } catch {}

    $foundCount = $procs.Count + $existingCount + $envKeys.Count
    if ($JsonMode) {
      @{ version = $Version; runtime = 'powershell'; cleanup = $true; processes = $procs; paths = $pathResults; backupReminders = $backups; envVarNames = $envKeys; foundCount = $foundCount } | ConvertTo-Json -Depth 5
      return
    }

    Write-Host $top
    $ttl = if($isEn){'Claude Account Switch Local Residue Audit'}else{(_U 'Claude \u6362\u53f7\u524d\u672c\u5730\u6b8b\u7559\u53ea\u8bfb\u5ba1\u8ba1')}
    $ver = "v$Version"
    Box-Line ($ttl + (' ' * [math]::Max(1, $INNER - (Get-DispW $ttl) - (Get-DispW $ver))) + $ver)
    Box-Line $(if($isEn){(_U '100% Read-only \u00b7 Checks presence only, never reads secrets or deletes')}else{(_U '100% \u53ea\u8bfb\u00b7\u4ec5\u68c0\u6d4b\u8def\u5f84\u4e0e\u53d8\u91cf\u540d\u662f\u5426\u5b58\u5728\uff0c\u7edd\u4e0d\u8bfb\u53d6\u51ed\u8bc1\u6216\u5220\u6587\u4ef6')})
    Write-Host $mid
    if ($foundCount -eq 0) { Box-Line $(if($isEn){(_U '\u25cf Clean: No Claude processes or residue found')}else{(_U '\u25cf \u672c\u5730\u975e\u5e38\u5e72\u51c0\uff1a\u672a\u53d1\u73b0 Claude \u8fdb\u7a0b\u6216\u6b8b\u7559\u76ee\u5f55')}) }
    else { Box-Line $(if($isEn){(_U "\u25b2 Found $foundCount local residue item(s) / running processes")}else{(_U "\u25b2 \u53d1\u73b0 $foundCount \u9879\u672c\u5730\u6b8b\u7559\u6216\u8fd0\u884c\u4e2d\u8fdb\u7a0b\uff08\u6362\u65b0\u53f7\u524d\u5efa\u8bae\u5148\u6e05\u573a\uff09")}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Running Claude Processes'}else{(_U '\u8fd0\u884c\u4e2d Claude \u8fdb\u7a0b')})
    if ($procs.Count -gt 0) { Box-Line $(if($isEn){(_U "\u25b2 Active ($($procs.Count)): $($procs -join ', ')")}else{(_U "\u25b2 \u53d1\u73b0 $($procs.Count) \u4e2a\u76f8\u5173\u8fdb\u7a0b\uff0c\u8bf7\u5148\u5b8c\u5168\u9000\u51fa: $($procs -join ', ')")}) }
    else { Box-Line $(if($isEn){(_U '\u25cf No running Claude Desktop / Claude Code processes detected')}else{(_U '\u25cf \u672a\u68c0\u6d4b\u5230\u8fd0\u884c\u4e2d\u7684 Claude Desktop / Claude Code \u8fdb\u7a0b')}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Local Config & Cache Paths'}else{(_U '\u672c\u5730\u914d\u7f6e\u6587\u4ef6\u4e0e\u7f13\u5b58\u8def\u5f84')})
    foreach ($pr in $pathResults) {
      $tag = if ($pr.exists) { if($isEn){'[EXISTS]'}else{(_U '[\u5b58\u5728]')} } else { if($isEn){'[CLEAN] '}else{(_U '[\u5df2\u6e05]')} }
      Box-Line "$tag $($pr.path)"
    }
    if ($backups.Count -gt 0) {
      Write-Host $mid
      Box-Line $(if($isEn){'Back Up Personal Configs First'}else{(_U '\u6e05\u7406\u524d\u5efa\u8bae\u5148\u5907\u4efd\u4ee5\u4e0b\u4e2a\u4eba\u914d\u7f6e')})
      foreach ($bk in $backups) { Box-Line ((_U '\u25cb ') + $bk) }
    }
    Write-Host $mid
    Box-Line $(if($isEn){'Residual Env Var Names (Values Never Read)'}else{(_U 'Shell \u6b8b\u7559\u73af\u5883\u53d8\u91cf\u540d\uff08\u4e0d\u8bfb\u53d6\u503c\uff09')})
    if ($envKeys.Count -gt 0) { Box-Line (_U "\u25b2 $($envKeys -join ', ')") }
    else { Box-Line $(if($isEn){(_U '\u25cf No ANTHROPIC_* / CLAUDE_* shell variables detected')}else{(_U '\u25cf \u672a\u68c0\u6d4b\u5230\u6b8b\u7559 ANTHROPIC_* / CLAUDE_* \u53d8\u91cf')}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Manual High-Risk Traces (Untouched by Tool)'}else{(_U '\u5fc5\u987b\u624b\u52a8\u6838\u5bf9\u7684\u9ad8\u98ce\u9669\u75d5\u8ff9\uff08\u672c\u5de5\u5177\u4e0d\u89e6\u78b0\uff09')})
    if ($isEn) {
      Wrap-Emit 'OS Credentials: Search "claude" / "anthropic" in Windows Credential Manager and delete stale entries.' ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit 'Browser Isolation: Create a fresh Profile (do NOT just log out); avoid anti-detect browsers.' ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit 'Site Data: Clear cookies & storage for claude.ai, anthropic.com, stripe.com (incl. Stripe Link).' ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit 'IP Rotation: Switch to a clean residential IP before re-registering if banned on this IP.' ($INNER - 2) (_U '\u2022 ') '  '
    } else {
      Wrap-Emit (_U '\u7cfb\u7edf\u51ed\u636e\uff1aWindows\u300c\u51ed\u636e\u7ba1\u7406\u5668\u300d\u6216 macOS\u300c\u94a5\u5319\u4e32\u8bbf\u95ee\u300d\u641c claude / anthropic \u5220\u9664\u65e7\u6761\u76ee\u3002') ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit (_U '\u6d4f\u89c8\u5668\u9694\u79bb\uff1a\u65b0\u5efa\u72ec\u7acb Profile\uff08\u4e0d\u8981\u53ea\u70b9\u9000\u51fa\u767b\u5f55\uff09\uff0c\u5e76\u907f\u514d\u4f7f\u7528\u6307\u7eb9\u6d4f\u89c8\u5668\u3002') ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit (_U '\u5f7b\u5e95\u6e05\u7ad9\uff1a\u82e5\u6cbf\u7528\u539f\u6d4f\u89c8\u5668\uff0c\u6e05\u9664 claude.ai\u3001anthropic.com\u3001stripe.com\uff08\u542b Stripe Link\uff09\u7ad9\u70b9\u6570\u636e\u3002') ($INNER - 2) (_U '\u2022 ') '  '
      Wrap-Emit (_U '\u51fa\u53e3\u66f4\u6362\uff1a\u82e5\u65e7\u53f7\u5728\u8be5 IP \u88ab\u5c01\uff08\u5c24\u5176\u673a\u623f IP\uff09\uff0c\u52a1\u5fc5\u540c\u65f6\u66f4\u6362\u5e72\u51c0\u4f4f\u5b85\u51fa\u53e3\uff0c\u5426\u5219\u6e05\u673a\u65e0\u6548\u3002') ($INNER - 2) (_U '\u2022 ') '  '
    }
    Write-Host $mid
    Box-Line $(if($isEn){(_U '100% read-only \u00b7 --zh for Chinese | --json for JSON')}else{(_U '100% \u53ea\u8bfb\u68c0\u67e5 \u00b7 \u5982\u9700\u82f1\u6587\u8bf7\u52a0 --en \u00b7 \u8f93\u51fa JSON \u8bf7\u52a0 --json')})
    Write-Host $bot
  }

  if ($CleanupMode) { Invoke-CleanupAudit; return }

  # 1. Detect System Proxy (HKCU Registry), TUN Route & Env Proxy
  $sysEnabled = $false; $sysRawUrl = $null; $sysPac = $false; $sysOverride = ''
  try {
    $reg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
    if ($reg.AutoConfigURL) { $sysPac = $true }
    if ($reg.ProxyOverride) { $sysOverride = [string]$reg.ProxyOverride }
    if ($reg.ProxyEnable -eq 1 -and $reg.ProxyServer) {
      $ps = [string]$reg.ProxyServer
      if ($ps.Contains('=')) {
        foreach ($part in ($ps -split ';')) {
          $kv = $part -split '=', 2
          if ($kv.Count -eq 2) {
            $proto = $kv[0].Trim().ToLowerInvariant()
            $hp = $kv[1].Trim()
            if ($proto -eq 'https' -or ($proto -eq 'http' -and -not $sysRawUrl)) {
              $sysRawUrl = if ($hp -match '://') { $hp } else { "http://$hp" }
            } elseif ($proto -eq 'socks' -and -not $sysRawUrl) {
              $sysRawUrl = if ($hp -match '://') { $hp } else { "socks5://$hp" }
            }
          }
        }
      } else {
        $sysRawUrl = if ($ps -match '://') { $ps } else { "http://$ps" }
      }
    }
    $sysEnabled = [bool]($sysRawUrl -or $sysPac)
  } catch {}

  $tunRouteActive = $false; $tunIface = $null
  try {
    $tunRoute = Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
      $_.InterfaceAlias -match 'Clash|Mihomo|Surge|Wintun|TUN|Shadowrocket|sing-box|utun' -or ($_.DestinationPrefix -eq '198.18.0.0/15')
    } | Select-Object -First 1
    if ($tunRoute) {
      $tunRouteActive = $true
      $tunIface = [string]$tunRoute.InterfaceAlias
    }
  } catch {}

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
  if ($envHttps  -and $envAll    -and (Normalize-ProxyHp $envHttps)  -ne (Normalize-ProxyHp $envAll))    { $envConflicts += 'HTTPS_PROXY vs ALL_PROXY' }

  $envRawPrimary = if ($envHttps) { $envHttps.Trim() } elseif ($envAll) { $envAll.Trim() } elseif ($envHttp) { $envHttp.Trim() } else { $null }
  $envEnabled = [bool]$envRawPrimary
  $envPrimarySafe = Redact-ProxyUrl $envRawPrimary
  $sysUrlSafe = Redact-ProxyUrl $sysRawUrl
  $noProxyRisk = Check-NoProxyRisk $envNo

  $loopbackMissing = $false; $loopbackSources = @(); $loopbackMissingItems = @()
  if ($sysEnabled -and -not $sysPac -and $sysOverride) {
    $lbSys = Check-LoopbackBypass $sysOverride
    if ($lbSys.missingLoopback) {
      $loopbackMissing = $true; $loopbackSources += 'system'
      foreach ($it in $lbSys.missingItems) { if ($loopbackMissingItems -notcontains $it) { $loopbackMissingItems += $it } }
    }
  }
  if ($envEnabled -and $envNo) {
    $lbEnv = Check-LoopbackBypass $envNo
    if ($lbEnv.missingLoopback) {
      $loopbackMissing = $true; $loopbackSources += 'env'
      foreach ($it in $lbEnv.missingItems) { if ($loopbackMissingItems -notcontains $it) { $loopbackMissingItems += $it } }
    }
  }

  function Probe-IpRisk([string]$Ip, [string]$ProxyUrl) {
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $null }
    $mAsn = ''; $mOrg = ''; $mIsp = ''
    $res = Invoke-HttpProbe "https://api.ipquery.io/$Ip" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 2000))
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
      } catch {}
    }
    $res2 = Invoke-HttpProbe "http://ip-api.com/json/${Ip}?fields=status,countryCode,isp,org,as,hosting,proxy,mobile" $ProxyUrl 'GET' ([math]::Min($TimeoutMs, 1500))
    if ($res2.ok -and $res2.statusCode -ge 200 -and $res2.statusCode -lt 300) {
      try {
        $d2 = $res2.body | ConvertFrom-Json
        if ($d2.status -eq 'success') {
          if (-not $mAsn -and $d2.as -match '^(AS\d+)\s*(.*)$') { $mAsn = $Matches[1].ToUpperInvariant() }
          if (-not $mOrg -and $d2.org) { $mOrg = [string]$d2.org }
          if (-not $mIsp -and $d2.isp) { $mIsp = [string]$d2.isp }
          if ($d2.hosting) { return @{ type = 'datacenter'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
          if ($d2.proxy) { return @{ type = 'vpn'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
          if ($d2.mobile) { return @{ type = 'residential'; asn = $mAsn; org = $mOrg; isp = $mIsp } }
        }
      } catch {}
    }
    if ($mAsn -or $mOrg -or $mIsp) { return @{ type = $null; asn = $mAsn; org = $mOrg; isp = $mIsp } }
    return $null
  }

  function Resolve-AsnProfile([string]$Ip, [string]$ProxyUrl, [string]$Warp, [string]$Asn, [string]$Org, [string]$Isp) {
    if ($Warp -in @('on','plus')) { return @{ asnType = 'vpn'; asn = $Asn; org = $Org; isp = $Isp } }
    $at = Classify-Asn $Asn $Org $Isp
    if ($at -eq 'unknown' -and $Ip) {
      $rk = Probe-IpRisk $Ip $ProxyUrl
      if ($rk) {
        if (-not $Asn -and $rk.asn) { $Asn = $rk.asn }
        if (-not $Org -and $rk.org) { $Org = $rk.org }
        if (-not $Isp -and $rk.isp) { $Isp = $rk.isp }
        $at = Classify-Asn $Asn $Org $Isp
        if ($at -eq 'unknown' -and $rk.type) { $at = $rk.type }
      }
    }
    return @{ asnType = $at; asn = $Asn; org = $Org; isp = $Isp }
  }

  function Probe-EgressV4([string]$ProxyUrl) {
    $tRes = Invoke-HttpProbe 'https://claude.ai/cdn-cgi/trace' $ProxyUrl 'GET' $TimeoutMs
    if ($tRes.ok -and $tRes.statusCode -ge 200 -and $tRes.statusCode -lt 300) {
      $tIp = (($tRes.body -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', '').Trim()
      $tLoc = (($tRes.body -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', '').Trim().ToUpperInvariant()
      $tColo = (($tRes.body -split "`n" | Where-Object { $_ -match '^colo=' } | Select-Object -First 1) -replace '^colo=', '').Trim().ToUpperInvariant()
      $tWarp = (($tRes.body -split "`n" | Where-Object { $_ -match '^warp=' } | Select-Object -First 1) -replace '^warp=', '').Trim().ToLowerInvariant()
      if ($tIp) {
        $meta = Enrich-IpMeta $tIp $ProxyUrl
        $cc = if ($tLoc) { $tLoc } elseif ($meta) { $meta.cc } else { '' }
        $asn = if ($meta) { $meta.asn } else { '' }
        $org = if ($meta) { $meta.org } else { '' }
        $isp = if ($meta) { $meta.isp } else { '' }
        $prof = Resolve-AsnProfile $tIp $ProxyUrl $tWarp $asn $org $isp
        $isRelay = ($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)
        return @{ ok = $true; ip = $tIp; cc = $cc; colo = $tColo; warp = $tWarp; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = $isRelay }
      }
    }
    $res = Invoke-HttpProbe 'https://ipwho.is/' $ProxyUrl 'GET' $TimeoutMs
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.success -ne $false -and $d.ip) {
          $asnStr = if ($d.connection.asn) { "AS$($d.connection.asn)" } else { '' }
          $cc = ([string]$d.country_code).ToUpperInvariant()
          $prof = Resolve-AsnProfile $d.ip $ProxyUrl '' $asnStr ([string]$d.connection.org) ([string]$d.connection.isp)
          return @{ ok = $true; ip = $d.ip; cc = $cc; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)) }
        }
      } catch {}
    }
    $res = Invoke-HttpProbe 'https://ipinfo.io/json' $ProxyUrl 'GET' $TimeoutMs
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.ip) {
          $asnStr = ''; $orgStr = [string]$d.org
          if ($orgStr -match '^(AS\d+)\s*(.*)$') { $asnStr = $Matches[1].ToUpperInvariant(); $orgStr = $Matches[2] }
          $cc = ([string]$d.country).ToUpperInvariant()
          $prof = Resolve-AsnProfile $d.ip $ProxyUrl '' $asnStr $orgStr ''
          return @{ ok = $true; ip = $d.ip; cc = $cc; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)) }
        }
      } catch {}
    }
    $res = Invoke-HttpProbe 'https://cloudflare.com/cdn-cgi/trace' $ProxyUrl 'GET' $TimeoutMs
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      $ipLine = ($res.body -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', ''
      $locLine = ($res.body -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', ''
      if ($ipLine) {
        $cc = $locLine.Trim().ToUpperInvariant()
        $prof = Resolve-AsnProfile $ipLine.Trim() $ProxyUrl '' '' '' ''
        return @{ ok = $true; ip = $ipLine.Trim(); cc = $cc; asn = $prof.asn; org = $prof.org; isp = $prof.isp; regionStatus = (Classify-Region $cc); asnType = $prof.asnType; isRelayVps = (($prof.asnType -eq 'datacenter') -and (Is-RelayVpsAsn $prof.asn)) }
      }
    }
    return @{ ok = $false; ip = ''; cc = ''; asn = ''; org = ''; isp = ''; regionStatus = 'unknown'; asnType = 'unknown'; isRelayVps = $false }
  }

  function Invoke-WatchMode {
    $isEn = ($Lang -eq 'en')
    $watchProxy = if ($envRawPrimary) { $envRawPrimary } elseif ($sysRawUrl) { $sysRawUrl } else { $null }
    $baseline = $null
    $ticks = 0
    while ($WatchCount -eq 0 -or $ticks -lt $WatchCount) {
      $ticks++
      $eg = Probe-EgressV4 $watchProxy
      $ep = Invoke-HttpProbe 'https://api.anthropic.com/' $watchProxy 'HEAD' ([math]::Min($TimeoutMs, 4000))
      $status = 'ok'; $alert = ''
      if (-not $eg.ok -or -not $ep.ok) { $status = 'blocked'; $alert = 'kill_switch_or_offline' }
      elseif ($eg.regionStatus -eq 'unsupported') { $status = 'leak'; $alert = "unsupported_region:$($eg.cc)" }
      elseif ($baseline -and ($eg.ip -ne $baseline.ip -or $eg.cc -ne $baseline.cc)) { $status = 'drift'; $alert = "egress_changed:$($baseline.cc)->$($eg.cc)" }
      if (-not $baseline -and $eg.ok) { $baseline = @{ ip = $eg.ip; cc = $eg.cc } }
      $ts = (Get-Date).ToString('HH:mm:ss')
      if ($JsonMode) {
        @{ tick = $ticks; timestamp = (Get-Date).ToUniversalTime().ToString('o'); status = $status; alert = $alert; ip = (Mask-Ip $eg.ip); countryCode = $eg.cc; apiOk = $ep.ok } | ConvertTo-Json -Compress
      } else {
        $badge = switch ($status) { 'ok' {(_U '\u25cf OK')}; 'blocked' {(_U '\u25cf BLOCKED')}; 'leak' {(_U '\u2716 LEAK!')}; default {(_U '\u25b2 DRIFT')} }
        Write-Host ("[$ts] #$ticks $badge  ip=$(Mask-Ip $eg.ip) ($($eg.cc))  $alert")
      }
      if ($WatchCount -gt 0 -and $ticks -ge $WatchCount) { break }
      Start-Sleep -Seconds $WatchIntervalSec
    }
  }

  # 2. Enrich helper & Watch dispatch
  function Enrich-IpMeta([string]$Ip, [string]$ProxyUrl) {
    $res = Invoke-HttpProbe "https://ipwho.is/$Ip" $ProxyUrl 'GET' 4000
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.success -ne $false -and $d.ip) {
          return @{ asn = $(if($d.connection.asn){"AS$($d.connection.asn)"}else{''}); org = $d.connection.org; isp = $d.connection.isp; cc = ([string]$d.country_code).ToUpperInvariant() }
        }
      } catch {}
    }
    $res = Invoke-HttpProbe "https://ipinfo.io/$Ip/json" $ProxyUrl 'GET' 4000
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.ip) {
          $asnStr = ''; $orgStr = [string]$d.org
          if ($orgStr -match '^(AS\d+)\s*(.*)$') { $asnStr = $Matches[1].ToUpperInvariant(); $orgStr = $Matches[2] }
          return @{ asn = $asnStr; org = $orgStr; isp = ''; cc = ([string]$d.country).ToUpperInvariant() }
        }
      } catch {}
    }
    return $null
  }

  if ($WatchMode) { Invoke-WatchMode; return }

  $directEgress = $null; $envEgress = $null; $sysEgress = $null; $activeEgress = $null
  $activeSource = 'offline'; $activeProxyUrl = $null; $egressStatus = 'info'

  if (-not $Offline) {
    $directEgress = Probe-EgressV4 $null
    if ($envRawPrimary) { $envEgress = Probe-EgressV4 $envRawPrimary }
    if ($sysRawUrl) {
      if ($sysRawUrl -eq $envRawPrimary) { $sysEgress = $envEgress }
      else { $sysEgress = Probe-EgressV4 $sysRawUrl }
    }

    if ($envRawPrimary -and $envEgress.ok) { $activeEgress = $envEgress; $activeSource = 'env_proxy'; $activeProxyUrl = $envRawPrimary }
    elseif ($sysRawUrl -and $sysEgress.ok) { $activeEgress = $sysEgress; $activeSource = 'system_proxy'; $activeProxyUrl = $sysRawUrl }
    elseif ($envRawPrimary) { $activeEgress = $envEgress; $activeSource = 'env_proxy'; $activeProxyUrl = $envRawPrimary }
    elseif ($sysRawUrl) { $activeEgress = $sysEgress; $activeSource = 'system_proxy'; $activeProxyUrl = $sysRawUrl }
    else { $activeEgress = $directEgress; $activeSource = 'direct'; $activeProxyUrl = $null }

    $webApiSplit = @{ status = 'pass'; code = 'aligned'; webCountry = ''; apiCountry = '' }
    if ($activeEgress.ok) {
      $apiProbe = Invoke-HttpProbe 'https://api.anthropic.com/cdn-cgi/trace' $activeProxyUrl 'GET' 4500
      if ($apiProbe.ok -and $apiProbe.statusCode -ge 200 -and $apiProbe.statusCode -lt 300) {
        $apiIp = (($apiProbe.body -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', '').Trim()
        $apiCc = (($apiProbe.body -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', '').Trim().ToUpperInvariant()
        if ($activeEgress.cc -and $apiCc -and $activeEgress.cc -ne $apiCc) {
          $webApiSplit = @{ status = 'fail'; code = 'region_split'; webCountry = $activeEgress.cc; apiCountry = $apiCc }
        } elseif ($activeEgress.ip -and $apiIp -and $activeEgress.ip -ne $apiIp) {
          $webApiSplit = @{ status = 'warn'; code = 'ip_split'; webCountry = $activeEgress.cc; apiCountry = $apiCc }
        }
      }
    }

    if (-not $activeEgress.ok) { $egressStatus = 'warn' }
    elseif ($activeEgress.regionStatus -eq 'unsupported' -or $webApiSplit.status -eq 'fail') { $egressStatus = 'fail' }
    elseif ($activeEgress.regionStatus -eq 'unknown' -or $activeEgress.asnType -in @('datacenter', 'transit', 'vpn') -or $webApiSplit.status -eq 'warn') { $egressStatus = 'warn' }
    elseif ($activeEgress.asnType -eq 'unknown') { $egressStatus = 'info' }
    else { $egressStatus = 'pass' }
  }

  # 3. Proxy Split Evaluation
  $proxyStatus = 'pass'; $proxyCode = 'direct_or_tun'
  if ($noProxyRisk.bypassed -and $envEnabled) { $proxyStatus = 'fail'; $proxyCode = 'no_proxy_bypass' }
  elseif ($sysEnabled -and -not $envEnabled) {
    if ($directEgress -and ($directEgress.regionStatus -eq 'unsupported' -or ($directEgress.cc -and $sysEgress.cc -and $directEgress.cc -ne $sysEgress.cc))) {
      $proxyStatus = 'fail'; $proxyCode = 'system_on_env_empty_split'
    } elseif ($directEgress -and $directEgress.ip -and $sysEgress.ip -and $directEgress.ip -eq $sysEgress.ip) {
      $proxyStatus = 'warn'; $proxyCode = 'system_on_env_empty_tun_masked'
    } else {
      $proxyStatus = 'warn'; $proxyCode = 'system_on_env_empty_unverified'
    }
  } elseif ($sysEnabled -and $envEnabled) {
    if ($envEgress.cc -and $sysEgress.cc -and $envEgress.cc -ne $sysEgress.cc) { $proxyStatus = 'warn'; $proxyCode = 'system_env_region_mismatch' }
    else { $proxyStatus = 'pass'; $proxyCode = 'aligned_both_enabled' }
  } elseif (-not $sysEnabled -and $envEnabled) {
    if ($directEgress -and $directEgress.regionStatus -eq 'unsupported') { $proxyStatus = 'warn'; $proxyCode = 'env_on_system_off_direct_unsupported' }
    else { $proxyStatus = 'pass'; $proxyCode = 'env_only_clean' }
  }

  # 4. Direct IPv6 Leak Check + Boolean-only Local Global IPv6 Guard
  $ipv6Status = 'info'; $ipv6Code = 'offline'; $ipv6Reachable = $false; $ipv6Ip = ''; $ipv6Cc = ''
  $hasLocalGlobalV6 = $false; $hasCnGlobalV6 = $false
  if (-not $Offline) {
    $curlExe = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curlExe) {
      $v6Sec = [math]::Min([double]$TimeoutMs / 1000.0, 3.5).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
      $v6Out = try { (& curl.exe -6 --noproxy '*' -fs --max-time $v6Sec 'https://claude.ai/cdn-cgi/trace' 2>$null) -join "`n" } catch { '' }
      if ($v6Out) {
        $ip6 = ($v6Out -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', ''
        $loc6 = ($v6Out -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', ''
        if ($ip6 -and $ip6.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $ip6.Trim(); $ipv6Cc = $loc6.Trim().ToUpperInvariant() }
      }
      if (-not $ipv6Reachable) {
        $v6Out = try { (& curl.exe -6 --noproxy '*' -fs --max-time $v6Sec 'https://api6.ip.sb/geoip' 2>$null) -join "`n" } catch { '' }
        if ($v6Out) {
          try {
            $d6 = $v6Out | ConvertFrom-Json
            if ($d6.ip -and $d6.ip.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $d6.ip; $ipv6Cc = ([string]$d6.country_code).ToUpperInvariant() }
          } catch {}
        }
      }
      if (-not $ipv6Reachable) {
        $v6Out = try { (& curl.exe -6 --noproxy '*' -fs --max-time $v6Sec 'https://cloudflare.com/cdn-cgi/trace' 2>$null) -join "`n" } catch { '' }
        if ($v6Out) {
          $ip6 = ($v6Out -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', ''
          $loc6 = ($v6Out -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', ''
          if ($ip6 -and $ip6.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $ip6.Trim(); $ipv6Cc = $loc6.Trim().ToUpperInvariant() }
        }
      }
    }
    if (-not $ipv6Reachable) {
      try {
        $localAddrs = Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue
        foreach ($la in $localAddrs) {
          $s = ([string]$la.IPAddress).ToLowerInvariant()
          if ($s -match '^[23][0-9a-f]{0,3}:') {
            $hasLocalGlobalV6 = $true
            if ($s -match '^(240[89e]:|2400:da00:)') { $hasCnGlobalV6 = $true }
          }
        }
      } catch {}
      if ($hasLocalGlobalV6) { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_local_enabled' }
      else { $ipv6Status = 'pass'; $ipv6Code = 'ipv6_unreachable' }
    } else {
      $v6Reg = Classify-Region $ipv6Cc
      if ($v6Reg -eq 'unsupported') { $ipv6Status = 'fail'; $ipv6Code = 'ipv6_unsupported_leak' }
      elseif ($activeEgress.cc -and $ipv6Cc -and $activeEgress.cc -ne $ipv6Cc) { $ipv6Status = 'warn'; $ipv6Code = 'ipv6_region_split' }
      else { $ipv6Status = 'pass'; $ipv6Code = 'ipv6_aligned' }
    }
  }

  # 5. DNS, DNS Leak Check & TUN Correlation
  $DomesticDnsIps = @('114.114.114.114','114.114.115.115','223.5.5.5','223.6.6.6','119.29.29.29','182.254.116.116','180.76.76.76','101.226.4.6','218.30.118.6','123.125.81.6','1.2.4.8','210.2.4.8','180.184.1.1','180.184.2.2','117.50.10.10','117.50.20.20')
  $osDnsHasDomestic = $false
  try {
    $dnsServers = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses } | Select-Object -Unique)
    foreach ($ds in $dnsServers) { if ($DomesticDnsIps -contains $ds) { $osDnsHasDomestic = $true } }
  } catch {}

  $dnsStatus = 'info'; $dnsFakeIp = $false; $dnsHijack = $false; $dnsTlsErr = $false; $dnsUnreach = @(); $dnsMaxRtt = 0
  $dnsResolverIp = ''; $dnsResolverCc = ''; $dnsLeakStatus = 'clean'
  $epSummaries = @{}
  if (-not $Offline) {
    foreach ($h in @('claude.ai', 'api.anthropic.com')) {
      $short = if ($h -eq 'api.anthropic.com') { 'api' } else { 'claude.ai' }
      $hijack = $false
      try {
        $addrs = [System.Net.Dns]::GetHostAddresses($h)
        foreach ($ipObj in $addrs) {
          $sIp = $ipObj.IPAddressToString
          if ($sIp -match '^(127\.|0\.0\.0\.0$|::1$|::$|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|fe80:|fc|fd)') { $hijack = $true }
          elseif ($sIp -match '^198\.(18|19)\.') { $dnsFakeIp = $true }
        }
      } catch {}
      if ($hijack) { $dnsHijack = $true; $epSummaries[$short] = "${short}:hijack"; continue }
      $probe = Invoke-HttpProbe "https://$h/" $activeProxyUrl 'HEAD' $TimeoutMs
      if ($probe.ok -and $probe.statusCode -eq 405) { $probe = Invoke-HttpProbe "https://$h/" $activeProxyUrl 'GET' $TimeoutMs }
      if (-not $probe.ok -or $probe.statusCode -eq 451) {
        if ($probe.error -match 'SSL|TLS|certificate|Authentication') { $dnsTlsErr = $true; $epSummaries[$short] = "${short}:tls_err" }
        else { $dnsUnreach += $h; $epSummaries[$short] = "${short}:err" }
      } else {
        $epSummaries[$short] = "${short}:$($probe.timingMs)ms"
        if ($probe.timingMs -gt $dnsMaxRtt) { $dnsMaxRtt = $probe.timingMs }
      }
    }

    # Egress DNS leak probe via whoami.ds.akahelp.net TXT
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
    if ($dnsResolverIp) {
      $resMeta = Enrich-IpMeta $dnsResolverIp $activeProxyUrl
      if ($resMeta -and $resMeta.cc) { $dnsResolverCc = $resMeta.cc }
    }
    $resIsDomestic = $DomesticDnsIps -contains $dnsResolverIp
    $resRegion = Classify-Region $dnsResolverCc
    if ($dnsFakeIp) {
      if ($resRegion -eq 'unsupported' -or $resIsDomestic -or $osDnsHasDomestic) { $dnsLeakStatus = 'fakeip_domestic_underlying' }
    } else {
      if ($resRegion -eq 'unsupported') { $dnsLeakStatus = 'leak_unsupported' }
      elseif ($osDnsHasDomestic -or $resIsDomestic) { $dnsLeakStatus = 'domestic_resolver' }
      elseif ($dnsResolverCc -and $activeEgress.cc -and $dnsResolverCc -ne $activeEgress.cc) { $dnsLeakStatus = 'leak_mismatch' }
    }

    if ($dnsHijack -or $dnsTlsErr -or $dnsUnreach.Count -gt 0 -or $dnsLeakStatus -eq 'leak_unsupported') { $dnsStatus = 'fail' }
    elseif ($dnsMaxRtt -gt 2000 -or $dnsLeakStatus -in @('domestic_resolver', 'leak_mismatch')) { $dnsStatus = 'warn' }
    else { $dnsStatus = 'pass' }
  }

  $tunActive = [bool]($tunRouteActive -or $dnsFakeIp)
  if ($activeSource -eq 'direct' -and $tunActive) { $activeSource = 'tun_proxy' }
  $missingTunWarn = [bool](($sysEnabled -or $envEnabled) -and -not $tunActive)

  # 6. Environment Consistency (Anti-myth + allowlist-only settings.json & settings.local.json)
  $localTz = [System.TimeZoneInfo]::Local.Id
  $localLocale = [System.Globalization.CultureInfo]::CurrentCulture.Name
  $tzCountry = switch -Regex ($localTz) {
    'China Standard Time|Asia/Shanghai' { 'CN'; break }
    'Tokyo Standard Time|Asia/Tokyo'    { 'JP'; break }
    'Singapore Standard Time|Asia/Singapore' { 'SG'; break }
    'Korea Standard Time|Asia/Seoul'    { 'KR'; break }
    'Taipei Standard Time|Asia/Taipei'  { 'TW'; break }
    'GMT Standard Time|Europe/London'   { 'GB'; break }
    'Eastern|Pacific|Central|Mountain|America/' { 'US'; break }
    default { $null }
  }
  $tzMismatch = [bool]($tzCountry -and $activeEgress.cc -and $tzCountry -ne $activeEgress.cc)

  $envBaseUrl = Redact-BaseUrl $env:ANTHROPIC_BASE_URL
  $settingsBaseUrl = $null; $settingsProxy = $null; $settingsNoProxy = $null; $baseUrlSource = $null
  $localSettingsFound = $false
  $tlsVerifDisabled = ($env:NODE_TLS_REJECT_UNAUTHORIZED -eq '0')
  $hasApiKey = [bool]$env:ANTHROPIC_API_KEY
  $hasAuthToken = [bool]$env:ANTHROPIC_AUTH_TOKEN
  $cloudOverrides = @()
  foreach ($ck in @('CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY')) {
    $cv = [Environment]::GetEnvironmentVariable($ck)
    if ($cv -and $cv -ne '0' -and $cv -ne 'false') { $cloudOverrides += $ck }
  }

  foreach ($item in @(
    @{ path = (Join-Path $HOME '.claude\settings.json'); label = '~/.claude/settings.json'; isLocal = $false },
    @{ path = (Join-Path $HOME '.claude\settings.local.json'); label = '~/.claude/settings.local.json'; isLocal = $true }
  )) {
    if (Test-Path $item.path) {
      try {
        $parsed = Get-Content -Path $item.path -Raw | ConvertFrom-Json
        if ($item.isLocal) { $localSettingsFound = $true }
        if ($parsed.env) {
          if ($parsed.env.ANTHROPIC_BASE_URL) { $settingsBaseUrl = Redact-BaseUrl ([string]$parsed.env.ANTHROPIC_BASE_URL); $baseUrlSource = $item.label }
          $rawSP = $parsed.env.HTTPS_PROXY; if (-not $rawSP) { $rawSP = $parsed.env.HTTP_PROXY }; if (-not $rawSP) { $rawSP = $parsed.env.ALL_PROXY }
          if ($rawSP) { $settingsProxy = Redact-ProxyUrl ([string]$rawSP) }
          if ($parsed.env.NO_PROXY) { $settingsNoProxy = [string]$parsed.env.NO_PROXY }
          if ([string]$parsed.env.NODE_TLS_REJECT_UNAUTHORIZED -eq '0') { $tlsVerifDisabled = $true }
          # Key-presence check ONLY: never capture or print values
          if ($parsed.env.ANTHROPIC_API_KEY) { $hasApiKey = $true }
          if ($parsed.env.ANTHROPIC_AUTH_TOKEN) { $hasAuthToken = $true }
          foreach ($ck in @('CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY')) {
            $sv = [string]$parsed.env.$ck
            if ($sv -and $sv -ne '0' -and $sv -ne 'false' -and $cloudOverrides -notcontains $ck) { $cloudOverrides += $ck }
          }
        }
      } catch {}
    }
  }
  $authEnvConflict = ($hasApiKey -and $hasAuthToken)
  $sNoProxyBypass = (Check-NoProxyRisk $settingsNoProxy).bypassed
  $sProxyConflict = [bool]($settingsProxy -and $envPrimarySafe -and $settingsProxy -ne $envPrimarySafe)
  $activeBase = if ($settingsBaseUrl) { $settingsBaseUrl } else { $envBaseUrl }
  if (-not $baseUrlSource -and $envBaseUrl) { $baseUrlSource = 'env' }
  $baseUrlKind = $null
  if ($activeBase) {
    try {
      $bHost = ([Uri]$activeBase).Host.ToLowerInvariant()
      if ($bHost -eq 'api.anthropic.com') { $baseUrlKind = 'official' }
      elseif ($bHost -in @('127.0.0.1','localhost','::1','0.0.0.0')) { $baseUrlKind = 'local_gateway' }
      else { $baseUrlKind = 'remote_gateway' }
    } catch { $baseUrlKind = 'remote_gateway' }
  }
  function Test-LocalTcpPort([string]$rawUrl, [int]$timeoutMs = 400) {
    if (-not $rawUrl) { return $null }
    try {
      $u = [Uri]$rawUrl
      $h = $u.Host
      if ($h -eq '0.0.0.0') { $h = '127.0.0.1' }
      $p = if ($u.Port -gt 0) { $u.Port } elseif ($u.Scheme -eq 'https') { 443 } else { 80 }
      $client = New-Object System.Net.Sockets.TcpClient
      try {
        $ar = $client.BeginConnect($h, $p, $null, $null)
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
  $envStatus = if ($sNoProxyBypass -or $sProxyConflict -or $tlsVerifDisabled -or $authEnvConflict -or ($localGwReachable -eq $false)) { 'warn' } elseif ($tzMismatch -or ($baseUrlKind -and $baseUrlKind -ne 'official') -or $cloudOverrides.Count -gt 0) { 'info' } else { 'pass' }

  # 7. Scoring
  $script:score = 100; $script:hasFail = $false; $script:findings = @()
  function Add-Finding($id, $sev, $pts, $title, $detail, $fix) {
    if ($pts -gt 0) { $script:score -= $pts }
    if ($sev -eq 'fail') { $script:hasFail = $true }
    $script:findings += @{ id = $id; severity = $sev; deduction = $pts; title = $title; detail = $detail; fix = $fix }
  }
  $isEn = ($Lang -eq 'en')

  if (-not $Offline) {
    if (-not $activeEgress.ok) {
      Add-Finding 'egress_probe_failed' 'warn' 25 $(if($isEn){'Could not determine public egress IP'}else{(_U '\u65e0\u6cd5\u63a2\u6d4b\u5f53\u524d\u51fa\u53e3 IP')}) $(if($isEn){'All lookup providers timed out.'}else{(_U '\u6240\u6709\u516c\u7f51 IP \u67e5\u8be2\u6e90\u5747\u8d85\u65f6\u6216\u5931\u8d25\u3002')}) '--timeout 8000'
    } else {
      if ($activeEgress.regionStatus -eq 'unsupported') {
        Add-Finding 'egress_unsupported_region' 'fail' 45 $(if($isEn){'Egress country is unsupported by Anthropic'}else{(_U '\u51fa\u53e3\u5730\u533a\u4e0d\u5728 Anthropic \u652f\u6301\u5217\u8868\u5185')}) $(if($isEn){"Active egress is $($activeEgress.cc)."}else{(_U "\u5f53\u524d\u4e3b\u51fa\u53e3\u5730\u533a\u4e3a $($activeEgress.cc)\uff0c\u76f4\u63a5\u8bbf\u95ee\u4f1a\u89e6\u53d1\u98ce\u63a7\u3002")}) $(if($isEn){'Switch proxy to US/JP/SG/GB.'}else{(_U '\u8bf7\u5c06\u4ee3\u7406\u5207\u6362\u81f3 US / JP / SG / GB \u7b49\u53d7\u652f\u6301\u5730\u533a\u8282\u70b9\u3002')})
      }
      $asnOwner = (@($activeEgress.asn, $activeEgress.org) | Where-Object { $_ }) -join ' '
      if ($activeEgress.asnType -eq 'datacenter') {
        $dcDetail = if ($activeEgress.isRelayVps) {
          if ($isEn) { "Owner: $asnOwner (common relay VPS). Best kept as an upstream transit hop rather than your direct Claude exit." }
          else { (_U "\u5f52\u5c5e $asnOwner\uff08\u5e38\u89c1\u4e2d\u8f6c\u673a\u623f ASN\uff09\u3002\u8fd9\u7c7b\u8282\u70b9\u66f4\u9002\u5408\u505a\u524d\u7f6e\u4e2d\u8f6c\u62c9\u6d41\uff0c\u4e0d\u5efa\u8bae\u76f4\u51fa\u767b\u5f55\u6216\u6ce8\u518c Claude\u3002") }
        } else {
          if ($isEn) { "Owner: $asnOwner. Shared cloud/VPS ranges are more likely to trigger extra verification than residential ISPs." }
          else { (_U "\u5f52\u5c5e $asnOwner\u3002\u673a\u623f\u5171\u4eab IP \u6613\u88ab\u591a\u4eba\u5171\u7528\u89e6\u53d1\u9891\u7e41\u9a8c\u8bc1\u6216\u964d\u6743\uff0c\u5efa\u8bae\u4f18\u5148\u9009\u4f4f\u5b85\u5bbd\u5e26\u6216\u5e72\u51c0\u72ec\u4eab\u7ebf\u8def\u3002") }
        }
        Add-Finding 'egress_datacenter_asn' 'warn' 20 $(if($isEn){'Exit IP belongs to a Datacenter / VPS ASN'}else{(_U '\u5f53\u524d\u51fa\u53e3\u4e3a\u5e38\u89c1\u673a\u623f / VPS ASN')}) $dcDetail $null
      } elseif ($activeEgress.asnType -eq 'transit') {
        $trDetail = if ($isEn) { "Owner: $asnOwner. Backbone/transit carriers often back commercial proxies rather than native home broadband and face higher KYC rates." }
          else { (_U "\u5f52\u5c5e $asnOwner\u3002\u867d\u7136\u540d\u79f0\u7c7b\u4f3c\u8fd0\u8425\u5546\uff0c\u4f46\u5b9e\u9645\u5e38\u4e3a\u673a\u623f\u4e0a\u6e38\u6216\u5ec9\u4ef7\u5e7f\u64ad\u4f4f\u5b85\u6bb5\uff0c\u5f39 KYC \u6982\u7387\u9ad8\u4e8e\u539f\u751f\u6d88\u8d39\u8005\u5bb6\u5bbd\u3002") }
        Add-Finding 'egress_transit_asn' 'warn' 10 $(if($isEn){'Exit IP belongs to a backbone / transit ASN'}else{(_U '\u5f53\u524d\u51fa\u53e3\u4e3a\u9aa8\u5e72\u8f6c\u63a5/\u6258\u7ba1\u5546 ASN')}) $trDetail $null
      } elseif ($activeEgress.asnType -eq 'vpn') {
        $vpnDetail = if ($isEn) { "Owner: $asnOwner. Shared public VPN exits face higher abuse/risk scoring." }
          else { (_U "\u5f52\u5c5e $asnOwner\u3002\u516c\u5171 VPN \u51fa\u53e3\u5e76\u53d1\u6df7\u6742\u5ea6\u9ad8\uff0c\u66f4\u5bb9\u6613\u9047\u5230\u98ce\u63a7\u6821\u9a8c\u3002") }
        Add-Finding 'egress_vpn_asn' 'warn' 20 $(if($isEn){'Exit IP belongs to a commercial VPN ASN'}else{(_U '\u5f53\u524d\u51fa\u53e3\u4e3a\u5546\u4e1a VPN \u516c\u5171\u51fa\u53e3')}) $vpnDetail $null
      } elseif ($activeEgress.asnType -eq 'unknown') {
        $ownerTxt = (@($activeEgress.asn, $activeEgress.org) | Where-Object { $_ }) -join ' '
        $uDetail = if ($ownerTxt) {
          if ($isEn) { "Reported owner: $ownerTxt. Unverified ASN ownership (conservative -5); verify whether this is a residential ISP or VPS." }
          else { (_U "\u63a2\u6d4b\u5f52\u5c5e\u4e3a $ownerTxt\uff0c\u6682\u65e0\u6cd5\u81ea\u52a8\u786e\u8ba4\u662f\u5426\u5c5e\u4e8e\u4f4f\u5b85\u5bbd\u5e26\uff0c\u4fdd\u5b88\u6263 5 \u5206\uff0c\u8bf7\u7ed3\u5408\u7ebf\u8def\u6765\u6e90\u81ea\u67e5\u3002") }
        } else {
          if ($isEn) { 'IP provider did not return ASN or org metadata (conservative -5); verify your line type manually.' }
          else { (_U '\u5f53\u524d\u67e5\u8be2\u6e90\u672a\u8fd4\u56de ASN \u4e0e\u7ec4\u7ec7\u4fe1\u606f\uff0c\u65e0\u6cd5\u786e\u8ba4\u662f\u5426\u5c5e\u4e8e\u4f4f\u5b85\u5bbd\u5e26\uff08\u4fdd\u5b88\u6263 5 \u5206\uff09\uff0c\u8bf7\u7ed3\u5408\u5b9e\u9645\u7ebf\u8def\u81ea\u67e5\u3002') }
        }
        Add-Finding 'egress_unknown_asn' 'info' 5 $(if($isEn){'Egress ASN not yet verified as residential'}else{(_U '\u51fa\u53e3 ASN \u6682\u672a\u6536\u5f55\u4e8e\u5185\u7f6e\u89c4\u5219\u5e93')}) $uDetail $null
      }
    }
    if ($webApiSplit.code -eq 'region_split') {
      Add-Finding 'anthropic_web_api_region_split' 'fail' 25 $(if($isEn){'claude.ai and api.anthropic.com exit in different countries'}else{(_U 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3\u5730\u533a\u5206\u88c2')}) $(if($isEn){"Web=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)"}else{(_U "\u7f51\u9875\u7aef=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)")}) $(if($isEn){'Route both domains to one region.'}else{(_U '\u8bf7\u5c06 anthropic.com \u4e0e claude.ai \u6307\u5411\u540c\u4e00\u7b56\u7565\u7ec4\u3002')})
    } elseif ($webApiSplit.code -eq 'ip_split') {
      Add-Finding 'anthropic_web_api_ip_split' 'warn' 10 $(if($isEn){'claude.ai and api.anthropic.com use different exit IPs'}else{(_U 'claude.ai \u4e0e api.anthropic.com \u51fa\u53e3 IP \u4e0d\u4e00\u81f4')}) '' $null
    }
    if ($ipv6Code -eq 'ipv6_unsupported_leak') {
      Add-Finding 'ipv6_unsupported_leak' 'fail' 30 $(if($isEn){'Direct IPv6 leak into unsupported region'}else{(_U '\u68c0\u6d4b\u5230 IPv6 \u88f8\u8fde\u6cc4\u9732\uff08\u9ad8\u5371\uff09')}) $(if($isEn){"Direct IPv6 exits in $ipv6Cc."}else{(_U "\u76f4\u8fde IPv6 \u51fa\u53e3\u843d\u5728 $ipv6Cc\uff0c\u800c\u4ee3\u7406\u4ec5\u63a5\u7ba1 IPv4\u3002")}) $(if($isEn){'Disable interface IPv6 or proxy IPv6.'}else{(_U '\u5efa\u8bae\u5173\u95ed\u7f51\u5361 IPv6 \u6216\u5728\u4ee3\u7406\u4e2d\u5f00\u542f IPv6 \u63a5\u7ba1\u3002')})
    } elseif ($ipv6Code -eq 'ipv6_region_split') {
      Add-Finding 'ipv6_region_split' 'warn' 15 $(if($isEn){'IPv4 and IPv6 egress countries differ'}else{(_U 'IPv4 \u4e0e IPv6 \u51fa\u53e3\u5730\u533a\u4e0d\u4e00\u81f4')}) "IPv4=$($activeEgress.cc) IPv6=$ipv6Cc" $null
    } elseif ($ipv6Code -eq 'ipv6_local_enabled') {
      Add-Finding 'ipv6_local_enabled' 'warn' 5 $(if($isEn){'Local interface still has global IPv6 enabled'}else{(_U '\u672c\u5730\u7f51\u5361\u4ecd\u542f\u7528\u5168\u5c40 IPv6\uff08\u5b58\u5728\u56de\u9000\u6cc4\u9732\u9690\u60a3\uff09')}) $(if($hasCnGlobalV6){if($isEn){'Global IPv6 (domestic ISP prefix) bound locally.'}else{(_U '\u672c\u673a\u7f51\u5361\u4ecd\u7ed1\u5b9a\u5168\u5c40 IPv6\uff08\u542b\u56fd\u5185\u8fd0\u8425\u5546\u524d\u7f00\uff09\u3002')}}else{if($isEn){'Global IPv6 bound locally; dropping TUN may leak.'}else{(_U '\u672c\u673a\u7f51\u5361\u4ecd\u7ed1\u5b9a\u5168\u5c40 IPv6\uff0c\u65ad\u5f00 TUN \u5b58\u5728\u56de\u9000\u6cc4\u9732\u9690\u60a3\u3002')}}) $(if($isEn){'Disable IPv6 on active adapter or route IPv6 via TUN.'}else{(_U '\u5efa\u8bae\u5728\u7f51\u5361\u8bbe\u7f6e\u4e2d\u7981\u7528 IPv6 \u6216\u786e\u8ba4\u4ee3\u7406\u5df2\u63a5\u7ba1 IPv6\u3002')})
    }
  }
  switch ($proxyCode) {
    'no_proxy_bypass' { Add-Finding 'no_proxy_bypass' 'fail' 25 $(if($isEn){'NO_PROXY bypasses Anthropic'}else{(_U 'NO_PROXY \u89c4\u5219\u7ed5\u8fc7\u4e86 Anthropic \u57df\u540d')}) ($noProxyRisk.matched -join ', ') $(if($isEn){'Remove * and anthropic.com from NO_PROXY.'}else{(_U '\u8bf7\u4ece NO_PROXY \u4e2d\u79fb\u9664 * \u6216 anthropic.com / claude.ai\u3002')}) }
    'system_on_env_empty_split' { Add-Finding 'proxy_split_system_vs_terminal' 'fail' 25 $(if($isEn){'Proxy split: Browser proxied, terminal direct'}else{(_U '\u6d4f\u89c8\u5668\u8d70\u4e86\u4ee3\u7406\uff0c\u4f46\u7ec8\u7aef\u76f4\u8fde\uff08\u5206\u6d41\u5206\u88c2\uff09')}) $(if($isEn){"OS proxy $($sysEgress.cc) vs direct $($directEgress.cc)."}else{(_U "\u7cfb\u7edf\u4ee3\u7406\u5df2\u5f00\u542f\uff0c\u4f46\u7ec8\u7aef\u672a\u8bbe\u7f6e HTTP(S)_PROXY\u3002")}) '$env:HTTPS_PROXY="http://127.0.0.1:<PORT>"' }
    { $_ -in @('system_on_env_empty_tun_masked','system_on_env_empty_unverified') } { Add-Finding 'proxy_env_missing_tun_masked' 'warn' 10 $(if($isEn){'System proxy ON, terminal env vars unset'}else{(_U '\u7cfb\u7edf\u4ee3\u7406\u5df2\u5f00\u4f46\u7ec8\u7aef\u73af\u5883\u53d8\u91cf\u4e3a\u7a7a')}) $(if($isEn){'Likely masked by TUN mode.'}else{(_U '\u82e5\u5173\u95ed TUN\uff0cClaude Code \u5c06\u76f4\u63a5\u88f8\u8fde\u3002')}) $null }
    'system_env_region_mismatch' { Add-Finding 'proxy_system_env_mismatch' 'warn' 10 $(if($isEn){'System and terminal proxies exit in different countries'}else{(_U '\u7cfb\u7edf\u4ee3\u7406\u4e0e\u7ec8\u7aef\u4ee3\u7406\u51fa\u53e3\u5730\u533a\u4e0d\u4e00\u81f4')}) "OS=$($sysEgress.cc) ENV=$($envEgress.cc)" $null }
    'env_on_system_off_direct_unsupported' { Add-Finding 'proxy_env_only_browser_risk' 'warn' 10 $(if($isEn){'Terminal proxy ON, OS system proxy OFF'}else{(_U '\u4ec5\u7ec8\u7aef\u8bbe\u7f6e\u4e86\u4ee3\u7406\uff0c\u7cfb\u7edf\u4ee3\u7406\u672a\u5f00\u542f')}) $(if($isEn){'Browser/Desktop may leak unless TUN is active.'}else{(_U '\u82e5\u672a\u5f00\u542f TUN\uff0c\u7f51\u9875\u4e0e\u684c\u9762\u7aef\u53ef\u80fd\u88f8\u8fde\u3002')}) $null }
  }
  if ($missingTunWarn) {
    Add-Finding 'tun_not_active' 'warn' 5 $(if($isEn){'System/Env proxy enabled without TUN takeover'}else{(_U '\u5df2\u5f00\u7cfb\u7edf/\u7ec8\u7aef\u4ee3\u7406\uff0c\u4f46\u672a\u68c0\u6d4b\u5230 TUN \u63a5\u7ba1')}) $(if($isEn){'Electron desktop apps or child tools may bypass OS proxy without TUN.'}else{(_U '\u672a\u68c0\u6d4b\u5230 TUN \u865a\u62df\u7f51\u5361\u6216 Fake-IP\uff0c\u684c\u9762\u7aef/\u5b50\u8fdb\u7a0b\u4ecd\u53ef\u80fd\u7ed5\u8fc7\u7cfb\u7edf\u4ee3\u7406\u3002')}) $(if($isEn){'Enable TUN mode in Clash / Mihomo.'}else{(_U '\u5efa\u8bae\u5f00\u542f Clash / Mihomo \u7684 TUN \u6a21\u5f0f\u3002')})
  }
  if ($loopbackMissing) {
    Add-Finding 'proxy_missing_localhost_bypass' 'warn' 5 $(if($isEn){'Proxy bypass list omits localhost / 127.0.0.1'}else{(_U '\u4ee3\u7406\u7ed5\u8fc7\u5217\u8868\u7f3a\u5c11 localhost / 127.0.0.1')}) "$(($loopbackSources -join ', ')): $($loopbackMissingItems -join ', ')" $(if($isEn){'Add localhost,127.0.0.1,::1 to ProxyOverride / NO_PROXY.'}else{(_U '\u8bf7\u5c06 localhost,127.0.0.1,<local> \u52a0\u5165\u7cfb\u7edf\u4ee3\u7406\u5ffd\u7565\u5217\u8868\u4e0e NO_PROXY\u3002')})
  }
  if ($envConflicts.Count -gt 0) {
    Add-Finding 'proxy_env_var_conflict' 'warn' 5 $(if($isEn){'Conflicting proxy environment variables'}else{(_U '\u4ee3\u7406\u73af\u5883\u53d8\u91cf\u5927\u5c0f\u5199/\u534f\u8bae\u7aef\u53e3\u51b2\u7a81')}) ($envConflicts -join ', ') $(if($isEn){'Align HTTP_PROXY / HTTPS_PROXY / ALL_PROXY.'}else{(_U '\u8bf7\u7edf\u4e00\u4ee3\u7406\u73af\u5883\u53d8\u91cf\u7aef\u53e3\u914d\u7f6e\u3002')})
  }
  if (-not $Offline) {
    if ($dnsHijack) { Add-Finding 'dns_hijack' 'fail' 25 $(if($isEn){'DNS resolves to loopback/private IP'}else{(_U 'Claude \u57df\u540d\u89e3\u6790\u5f02\u5e38\uff08\u7591\u4f3c\u52ab\u6301\uff09')}) 'Check hosts file.' $null }
    elseif ($dnsTlsErr) { Add-Finding 'tls_verification_failed' 'fail' 25 $(if($isEn){'TLS verification failed'}else{(_U 'HTTPS \u8bc1\u4e66\u6821\u9a8c\u5931\u8d25')}) '' $null }
    elseif ($dnsUnreach.Count -gt 0) { Add-Finding 'endpoint_unreachable' 'fail' 20 $(if($isEn){'Anthropic endpoint unreachable'}else{(_U 'Anthropic \u6838\u5fc3\u57df\u540d\u4e0d\u53ef\u8fbe')}) ($dnsUnreach -join ', ') $null }
    elseif ($dnsMaxRtt -gt 2000) { Add-Finding 'endpoint_high_latency' 'warn' 5 $(if($isEn){'High RTT latency to Anthropic'}else{(_U 'Anthropic \u63a5\u53e3\u5f80\u8fd4\u5ef6\u8fdf\u504f\u9ad8')}) "$dnsMaxRtt ms" $null }
    $maskedRes = Mask-Ip $dnsResolverIp
    if ($dnsLeakStatus -eq 'leak_unsupported') {
      Add-Finding 'dns_leak_unsupported' 'fail' 20 $(if($isEn){'DNS queries leak to an unsupported region'}else{(_U 'DNS \u89e3\u6790\u51fa\u53e3\u6cc4\u9732\u81f3\u4e0d\u53d7\u652f\u6301\u5730\u533a')}) "$dnsResolverCc ($maskedRes)" $(if($isEn){'Enable TUN Fake-IP or proxy DoH.'}else{(_U '\u5efa\u8bae\u5f00\u542f TUN Fake-IP \u6216\u8fdc\u7a0b DoH \u89e3\u6790\u3002')})
    } elseif ($dnsLeakStatus -in @('domestic_resolver', 'leak_mismatch')) {
      Add-Finding 'dns_domestic_resolver' 'warn' 10 $(if($isEn){'OS DNS / upstream resolver differs from proxy region'}else{(_U '\u672c\u673a DNS \u6216\u4e0a\u6e38\u89e3\u6790\u4e0e\u4ee3\u7406\u5730\u533a\u4e0d\u4e00\u81f4')}) "$dnsResolverCc ($maskedRes)" $(if($isEn){'Use TUN Fake-IP or 1.1.1.1 DoH over proxy.'}else{(_U '\u5efa\u8bae\u5f00\u542f TUN Fake-IP \u6216\u4f7f\u7528\u6d77\u5916 DoH\u3002')})
    } elseif ($dnsLeakStatus -eq 'fakeip_domestic_underlying') {
      $resLoc = if ($dnsResolverCc) { $dnsResolverCc } else { if ($isEn) { 'domestic' } else { (_U '\u56fd\u5185') } }
      $resDetail = if ($isEn) {
        "Fake-IP proxies claude.ai lookups safely, though raw DNS egress still hits $resLoc ($maskedRes) if TUN stops."
      } else {
        (_U "Fake-IP \u6a21\u5f0f\u4e0b claude.ai \u7531\u4ee3\u7406\u8fdc\u7aef\u4ee3\u89e3\u6790\uff0c\u98ce\u9669\u8f83\u4f4e\uff1b\u4f46\u7cfb\u7edf\u5e95\u5c42 DNS \u63a2\u6d4b\u51fa\u53e3\u4ecd\u5728 $resLoc ($maskedRes)\uff0c\u5173\u95ed TUN \u540e\u5c06\u7acb\u5373\u56de\u843d\u76f4\u51fa\u3002")
      }
      Add-Finding 'dns_leak_under_fakeip' 'info' 0 $(if($isEn){'Underlying OS DNS still points domestically (currently masked by Fake-IP)'}else{(_U '\u5e95\u5c42\u9012\u5f52 DNS \u4ecd\u663e\u793a\u56fd\u5185\u5f52\u5c5e\uff08\u5f53\u524d\u5df2\u88ab Fake-IP \u63a5\u7ba1\uff09')}) $resDetail $null
    }
  }
  if ($sNoProxyBypass) { Add-Finding 'claude_settings_no_proxy_bypass' 'warn' 10 $(if($isEn){'settings.json NO_PROXY bypasses Anthropic'}else{(_U '~/.claude/settings.json NO_PROXY \u7ed5\u8fc7\u4ee3\u7406')}) '' $null }
  if ($sProxyConflict) { Add-Finding 'claude_settings_proxy_conflict' 'warn' 5 $(if($isEn){'settings.json proxy differs from shell'}else{(_U '~/.claude/settings.json \u4ee3\u7406\u4e0e\u7ec8\u7aef\u4e0d\u4e00\u81f4')}) $settingsProxy $null }
  if ($tlsVerifDisabled) { Add-Finding 'tls_reject_unauthorized_disabled' 'warn' 10 $(if($isEn){'NODE_TLS_REJECT_UNAUTHORIZED=0 disables TLS verification'}else{(_U '\u68c0\u6d4b\u5230 NODE_TLS_REJECT_UNAUTHORIZED=0\uff08\u8df3\u8fc7\u8bc1\u4e66\u6821\u9a8c\uff09')}) $(if($isEn){'Exposes Claude Code to MITM risk.'}else{(_U '\u5168\u5c40\u5173\u95ed\u8bc1\u4e66\u9a8c\u8bc1\u5b58\u5728\u52ab\u6301\u98ce\u9669\uff0c\u8bf7\u79fb\u9664\u3002')}) $null }
  if ($authEnvConflict) { Add-Finding 'claude_auth_env_conflict' 'warn' 5 $(if($isEn){'Both ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are set'}else{(_U '\u540c\u65f6\u5b9a\u4e49\u4e86 ANTHROPIC_API_KEY \u4e0e ANTHROPIC_AUTH_TOKEN')}) $(if($isEn){'Variable names only checked; keep one auth var.'}else{(_U '\u4ec5\u68c0\u6d4b\u5230\u53d8\u91cf\u540d\u540c\u65f6\u5b58\u5728\uff08\u4e0d\u8bfb\u503c\uff09\uff0c\u6df7\u7528\u6613\u5bfc\u81f4\u9274\u6743\u51b2\u7a81\u3002')}) $null }
  if ($cloudOverrides.Count -gt 0) { Add-Finding 'claude_cloud_provider_override' 'info' 0 $(if($isEn){"Cloud provider override enabled ($($cloudOverrides -join ', '))"}else{(_U "\u68c0\u6d4b\u5230\u4e91\u5382\u5546\u6258\u7ba1\u5f00\u5173\uff08$($cloudOverrides -join ', ')\uff09")}) $(if($isEn){'Routes via cloud backend instead of claude.ai OAuth.'}else{(_U '\u5f53\u524d\u901a\u8fc7\u4e91\u5e73\u53f0\u540e\u7aef\u63a5\u5165\u6a21\u578b\u3002')}) $null }
  if ($baseUrlKind -eq 'local_gateway') {
    if ($localGwReachable -eq $false) {
      Add-Finding 'claude_local_gateway_unreachable' 'warn' 5 $(if($isEn){'Local gateway port is not listening (ANTHROPIC_BASE_URL)'}else{(_U '\u672c\u5730\u7f51\u5173\u7aef\u53e3\u672a\u76d1\u542c (ANTHROPIC_BASE_URL)')}) $(if($isEn){"Configured to use $activeBase (from $baseUrlSource), but nothing is listening on that loopback port, so Claude Code requests will fail."}else{(_U "\u5f53\u524d\u914d\u7f6e\u6307\u5411 $activeBase\uff08\u6765\u81ea${baseUrlSource}\uff09\uff0c\u4f46\u672c\u5730\u56de\u73af\u7aef\u53e3\u5f53\u524d\u65e0\u670d\u52a1\u76d1\u542c\uff0cClaude Code \u8bf7\u6c42\u5c06\u76f4\u63a5\u8fde\u63a5\u5931\u8d25\u3002")}) $(if($isEn){'Start cc-switch / your local router, or remove the stale ANTHROPIC_BASE_URL entry.'}else{(_U '\u8bf7\u5148\u542f\u52a8 cc-switch / \u672c\u5730\u4ee3\u7406\u7f51\u5173\uff0c\u6216\u79fb\u9664\u65e0\u6548\u7684 ANTHROPIC_BASE_URL \u914d\u7f6e\u3002')})
    } else {
      $gwNote = if ($localGwReachable -eq $true) { if ($isEn) { ' (port listening)' } else { (_U '\uff08\u672c\u5730\u7aef\u53e3\u76d1\u542c\u6b63\u5e38\uff09') } } else { '' }
      Add-Finding 'claude_local_gateway' 'info' 0 $(if($isEn){'Local loopback gateway configured (ANTHROPIC_BASE_URL)'}else{(_U '\u68c0\u6d4b\u5230\u672c\u5730\u4ee3\u7406/\u5207\u6362\u7f51\u5173 (ANTHROPIC_BASE_URL)')}) $(if($isEn){"Points to $activeBase (from $baseUrlSource, common with cc-switch/local routers)$gwNote; upstream may still use official API depending on that service's proxy."}else{(_U "\u5f53\u524d\u6307\u5411 $activeBase\uff08\u6765\u81ea${baseUrlSource}\uff0c\u5e38\u89c1\u4e8e cc-switch \u7b49\u5de5\u5177\uff09$gwNote\uff0c\u4e0a\u6e38\u4ecd\u53ef\u80fd\u8d70\u5b98\u65b9\u63a5\u53e3\uff0c\u5b9e\u9645\u51fa\u53e3\u53d6\u51b3\u4e8e\u8be5\u670d\u52a1\u81ea\u8eab\u4ee3\u7406\u914d\u7f6e\u3002")}) $null
    }
  }
  elseif ($baseUrlKind -eq 'remote_gateway') { Add-Finding 'claude_custom_base_url' 'info' 0 $(if($isEn){'Remote custom gateway configured (ANTHROPIC_BASE_URL)'}else{(_U '\u68c0\u6d4b\u5230\u8fdc\u7a0b\u81ea\u5b9a\u4e49 API \u7f51\u5173 (ANTHROPIC_BASE_URL)')}) $(if($isEn){"Points to $activeBase (from $baseUrlSource). Claude Code routes via that remote endpoint rather than your local egress."}else{(_U "\u5f53\u524d\u6307\u5411 $activeBase\uff08\u6765\u81ea ${baseUrlSource}\uff09\uff0cClaude Code \u8bf7\u6c42\u5c06\u7ecf\u7531\u8be5\u8fdc\u7aef\u4e2d\u8f6c\uff0c\u672c\u673a\u51fa\u53e3\u68c0\u6d4b\u5bf9\u8fdc\u7aef\u4e0a\u6e38\u4e0d\u76f4\u63a5\u751f\u6548\u3002")}) $null }
  if ($tzMismatch) { Add-Finding 'timezone_mismatch_harmless' 'info' 0 $(if($isEn){'Local timezone differs (Harmless)'}else{(_U '\u672c\u5730\u65f6\u533a\u4e0e\u51fa\u53e3\u4e0d\u540c\uff08\u65e0\u9700\u5904\u7406\uff09')}) $(if($isEn){'No need to change OS time or warm up account.'}else{(_U '\u65e0\u9700\u4fee\u6539\u7cfb\u7edf\u65f6\u95f4\u6216\u6240\u8c13\u201c\u517b\u53f7\u201d\u3002')}) $null }

  $finalScore = [math]::Max(0, [math]::Min(100, $script:score))
  $grade = if ($finalScore -lt 60) { 'high_risk' } elseif ($finalScore -lt 85) { 'medium_risk' } else { 'low_risk' }

  if ($JsonMode) {
    $payload = @{
      version = $Version; timestamp = (Get-Date).ToUniversalTime().ToString('o'); platform = 'win32'; runtime = 'powershell'
      offline = $Offline; masked = $MaskIp; score = $finalScore; grade = $grade
      checks = @{
        egress = @{ offline = $Offline; activeSource = $activeSource; status = $egressStatus; active = $(if($activeEgress){@{ ok=$activeEgress.ok; ip=(Mask-Ip $activeEgress.ip); countryCode=$activeEgress.cc; asn=$activeEgress.asn; regionStatus=$activeEgress.regionStatus; asnType=$activeEgress.asnType; isRelayVps=$activeEgress.isRelayVps }}else{$null}) }
        ipv6 = @{ reachable = $ipv6Reachable; ip = (Mask-Ip $ipv6Ip); countryCode = $ipv6Cc; status = $ipv6Status; code = $ipv6Code; localGlobalEnabled = $hasLocalGlobalV6; hasCnGlobalPrefix = $hasCnGlobalV6 }
        proxy = @{ status = $proxyStatus; code = $proxyCode; tunActive = $tunActive; tunIface = $tunIface; missingTunWarning = $missingTunWarn; loopbackMissing = $loopbackMissing; envConflicts = $envConflicts; system = @{ enabled = $sysEnabled; url = $sysUrlSafe }; env = @{ enabled = $envEnabled; primary = $envPrimarySafe } }
        dns = @{ status = $dnsStatus; hasFakeIp = $dnsFakeIp; hasHijack = $dnsHijack; maxRttMs = $dnsMaxRtt; leakStatus = $dnsLeakStatus; resolverIp = (Mask-Ip $dnsResolverIp); resolverCountry = $dnsResolverCc; systemDnsHasDomestic = $osDnsHasDomestic }
        env = @{ localTimezone = $localTz; localLocale = $localLocale; timezoneMismatch = $tzMismatch; localSettingsFound = $localSettingsFound; tlsVerificationDisabled = $tlsVerifDisabled; authEnvConflict = $authEnvConflict; cloudProviderOverrides = $cloudOverrides; localGatewayReachable = $localGwReachable; status = $envStatus }
      }
      findings = $script:findings
    }
    $payload | ConvertTo-Json -Depth 6
    if ($Strict -and ($grade -eq 'high_risk' -or $script:hasFail)) { exit 1 }
    return
  }

  $title = if($isEn){'Claude Environment & Network Check'}else{(_U 'Claude \u73af\u5883\u4e0e\u7f51\u7edc\u5065\u5eb7\u4f53\u68c0')}
  $ver = "v$Version"
  Write-Host $top
  Box-Line ($title + (' ' * [math]::Max(1, $INNER - (Get-DispW $title) - (Get-DispW $ver))) + $ver)
  Box-Line $(if($isEn){(_U 'Read-only local check \u00b7 Zero credentials accessed')}else{(_U '\u4ec5\u672c\u5730\u53ea\u8bfb\u68c0\u6d4b \u00b7 \u4e0d\u8bfb\u5199\u51ed\u8bc1\u4e0e\u5386\u53f2\u8bb0\u5f55')})
  Write-Host $mid
  $filled = [int][math]::Round(($finalScore / 100.0) * 16)
  $bar = (([string][char]0x2588) * $filled) + (([string][char]0x2591) * (16 - $filled))
  $gText = switch ($grade) { 'low_risk' { if($isEn){'Low Risk (Clean)'}else{(_U '\u4f4e\u98ce\u9669\uff08\u73af\u5883\u5065\u5eb7\uff09')} }; 'medium_risk' { if($isEn){'Medium Risk'}else{(_U '\u4e2d\u98ce\u9669\uff08\u5efa\u8bae\u6392\u67e5\uff09')} }; default { if($isEn){'High Risk'}else{(_U '\u9ad8\u98ce\u9669\uff08\u5b58\u5728\u5c01\u53f7\u96f7\u533a\uff09')} } }
  Box-Line ("$(if($isEn){'Health Score'}else{(_U '\u5065\u5eb7\u8bc4\u5206')}): $($finalScore.ToString().PadLeft(3)) / 100  $bar  $gText")
  function Fmt-AsnType([string]$t) {
    if ($isEn) {
      switch ($t) { 'residential'{'Residential ISP'}; 'datacenter'{'Datacenter / VPS'}; 'transit'{'Backbone / Transit'}; 'vpn'{'Commercial VPN / Proxy'}; default{'Unknown ASN'} }
    } else {
      switch ($t) { 'residential'{(_U '\u4f4f\u5b85/\u6d88\u8d39\u7ea7\u5bbd\u5e26')}; 'datacenter'{(_U '\u673a\u623f/VPS \u8282\u70b9')}; 'transit'{(_U '\u9aa8\u5e72\u8f6c\u63a5\u7f51\u7edc')}; 'vpn'{(_U '\u5546\u4e1a VPN / \u4ee3\u7406')}; default{(_U '\u672a\u77e5\u7f51\u7edc\u5f52\u5c5e')} }
    }
  }
  function Fmt-Source([string]$src) {
    if ($isEn) {
      switch ($src) { 'env_proxy'{'Env Proxy'}; 'system_proxy'{'System Proxy'}; 'tun_proxy'{'TUN Transparent Proxy'}; 'direct'{'Direct Exit'}; default{'Offline'} }
    } else {
      switch ($src) { 'env_proxy'{(_U '\u73af\u5883\u53d8\u91cf\u4ee3\u7406')}; 'system_proxy'{(_U '\u7cfb\u7edf\u4ee3\u7406')}; 'tun_proxy'{(_U 'TUN \u900f\u660e\u4ee3\u7406')}; 'direct'{(_U '\u76f4\u8fde\u51fa\u53e3')}; default{(_U '\u79bb\u7ebf\u6a21\u5f0f')} }
    }
  }
  $exitTxt = if ($Offline) { if($isEn){'Offline local checks only'}else{(_U '\u79bb\u7ebf\u4ec5\u672c\u5730\u68c0\u67e5')} } elseif ($activeEgress.ok) { $locTag = if($activeEgress.colo){(_U "$($activeEgress.cc)\u00b7$($activeEgress.colo)")}else{$activeEgress.cc}; (_U "$(Mask-Ip $activeEgress.ip) ($locTag) \u00b7 $(Fmt-AsnType $activeEgress.asnType) \u00b7 $(Fmt-Source $activeSource)") } else { Fmt-Source $activeSource }
  Box-Line ("$(if($isEn){'Active Exit'}else{(_U '\u5f53\u524d\u4e3b\u51fa\u53e3')}): $exitTxt")
  $tunTxt = if ($tunActive -or $activeSource -eq 'tun_proxy') { if($isEn){' (TUN Proxy)'}else{(_U ' (TUN \u900f\u660e\u4ee3\u7406)')} } else { '' }
  $osDisp = if ($isEn) { if($sysEnabled){"ON ($sysUrlSafe)"}else{'OFF'} } else { if($sysEnabled){(_U "\u5df2\u5f00\u542f ($sysUrlSafe)")}else{(_U '\u672a\u8bbe\u7f6e')} }
  $envDisp = if ($isEn) { if($envEnabled){"ON ($envPrimarySafe)"}else{'OFF'} } else { if($envEnabled){(_U "\u5df2\u5f00\u542f ($envPrimarySafe)")}else{(_U '\u672a\u8bbe\u7f6e')} }
  Box-Line ("$(if($isEn){'Proxy State'}else{(_U '\u4ee3\u7406\u72b6\u6001')}): OS=$osDisp | ENV=$envDisp$tunTxt")
  Write-Host $mid
  Box-Line $(if($isEn){'Check Breakdown'}else{(_U '\u5206\u9879\u4f53\u68c0\u7ed3\u679c')})
  function Row-Fmt($st, $lbl, $val) {
    $gl = switch ($st) { 'pass'{(_U '\u25cf')}; 'warn'{(_U '\u25b2')}; 'fail'{(_U '\u2716')}; default{(_U '\u25cb')} }
    $bd = switch ($st) { 'pass'{if($isEn){'PASS'}else{(_U '\u6b63\u5e38')}}; 'warn'{if($isEn){'WARN'}else{(_U '\u6ce8\u610f')}}; 'fail'{if($isEn){'FAIL'}else{(_U '\u9ad8\u5371')}}; default{if($isEn){'INFO'}else{(_U '\u63d0\u793a')}} }
    $prefix = "$gl $(Pad-R $bd 4)  $(Pad-R $lbl 20)  "
    return ($prefix + (Trunc-W $val ($INNER - (Get-DispW $prefix))))
  }
  $offlineLbl = if($isEn){'Offline'}else{(_U '\u79bb\u7ebf')}
  Box-Line (Row-Fmt $egressStatus $(if($isEn){'Egress IP & ASN'}else{(_U '\u51fa\u53e3\u5730\u533a\u4e0e\u5f52\u5c5e')}) $(if($Offline){$offlineLbl}elseif($activeEgress.ok){(_U "$($activeEgress.cc) \u00b7 $($activeEgress.asn) $(Fmt-AsnType $activeEgress.asnType)")}else{if($isEn){'Lookup failed'}else{(_U '\u63a2\u6d4b\u5931\u8d25')}}))
  $v6Text = if($Offline){$offlineLbl}elseif($ipv6Reachable){"$(Mask-Ip $ipv6Ip) ($ipv6Cc)"}elseif($ipv6Code -eq 'ipv6_local_enabled'){if($isEn){'Unreachable (local global IPv6 active)'}else{(_U '\u63a2\u6d4b\u8d85\u65f6\uff08\u672c\u5730\u7f51\u5361\u4ecd\u542f\u7528\u5168\u5c40 IPv6\uff09')}}else{if($isEn){'Unreachable (Safe)'}else{(_U '\u4e0d\u53ef\u8fbe\uff08\u65e0\u6cc4\u9732\uff09')}}
  Box-Line (Row-Fmt $ipv6Status $(if($isEn){'IPv6 Leak Guard'}else{(_U 'IPv6 \u88f8\u8fde\u6cc4\u9732')}) $v6Text)
  $effProxyStatus = if ($webApiSplit -and $webApiSplit.status -eq 'fail') { 'fail' } elseif ($proxyStatus -eq 'fail') { 'fail' } elseif (($webApiSplit -and $webApiSplit.status -eq 'warn') -or $proxyStatus -eq 'warn' -or $missingTunWarn -or $loopbackMissing -or $envConflicts.Count -gt 0) { 'warn' } else { 'pass' }
  $proxyValText = if ($effProxyStatus -eq 'pass') { if($tunActive -or $activeSource -eq 'tun_proxy'){if($isEn){'TUN transparent proxy'}else{(_U 'TUN \u900f\u660e\u4ee3\u7406\u63a5\u7ba1')}}else{'Proxy State OK'} } elseif ($webApiSplit -and $webApiSplit.code -ne 'aligned') { $webApiSplit.code } elseif ($proxyStatus -eq 'pass' -and $loopbackMissing) { if($isEn){'Bypass omits localhost'}else{(_U '\u7ed5\u8fc7\u5217\u8868\u7f3a\u5c11 localhost')} } elseif ($proxyStatus -eq 'pass' -and $envConflicts.Count -gt 0) { if($isEn){'Conflicting proxy env vars'}else{(_U '\u4ee3\u7406\u73af\u5883\u53d8\u91cf\u7aef\u53e3\u51b2\u7a81')} } elseif ($proxyStatus -eq 'pass' -and $missingTunWarn) { if($isEn){'Proxy active without TUN'}else{(_U '\u672a\u68c0\u6d4b\u5230 TUN \u63a5\u7ba1')} } else { $proxyCode }
  Box-Line (Row-Fmt $effProxyStatus $(if($isEn){'Proxy Split Check'}else{(_U '\u4ee3\u7406\u5206\u6d41\u4e00\u81f4\u6027')}) $proxyValText)
  $dnsLeakTag = if ($dnsLeakStatus -eq 'leak_unsupported') { if($isEn){' (DNS Leak)'}else{(_U ' (DNS\u6cc4\u9732)')} } elseif ($dnsLeakStatus -in @('domestic_resolver','leak_mismatch')) { if($isEn){' (Domestic DNS)'}else{(_U ' (\u56fd\u5185DNS)')} } elseif ($dnsFakeIp) { ' (Fake-IP)' } else { '' }
  Box-Line (Row-Fmt $dnsStatus $(if($isEn){'DNS & Connectivity'}else{(_U 'DNS \u4e0e\u94fe\u8def\u53ef\u8fbe')}) $(if($Offline){$offlineLbl}else{(_U "$($epSummaries['claude.ai']) \u00b7 $($epSummaries['api'])$dnsLeakTag")}))
  Box-Line (Row-Fmt $envStatus $(if($isEn){'Env Consistency'}else{(_U '\u672c\u5730\u73af\u5883\u4e00\u81f4\u6027')}) "$localTz ($localLocale)")
  if ($script:findings.Count -gt 0) {
    Write-Host $mid
    Box-Line $(if($isEn){'Findings & Fixes'}else{(_U '\u98ce\u9669\u4e0e\u5efa\u8bae')})
    foreach ($f in $script:findings) {
      $gl = switch ($f.severity) { 'pass'{(_U '\u25cf')}; 'warn'{(_U '\u25b2')}; 'fail'{(_U '\u2716')}; default{(_U '\u25cb')} }
      $ded = if ($f.deduction -gt 0) { " (-$($f.deduction))" } else { '' }
      Box-Line "$gl $($f.title)$ded"
      if ($f.detail) { Wrap-Emit $f.detail ($INNER - 2) '  ' }
      if ($f.fix)    { Wrap-Emit ((_U '\u25b8 ') + $f.fix) ($INNER - 2) '  ' }
    }
  }
  Write-Host $mid
  Wrap-Emit $(if($isEn){'OS timezone/locale differences are normal; avoid anti-detect browsers and never share Cookies or Org IDs.'}else{(_U '\u65f6\u533a/\u8bed\u8a00\u5dee\u5f02\u5c5e\u6b63\u5e38\u73b0\u8c61\uff0c\u65e0\u9700\u517b\u53f7\u6216\u7528\u6307\u7eb9\u6d4f\u89c8\u5668\uff1b\u91cd\u70b9\u9632\u5730\u533a/IPv6/DNS \u6cc4\u9732\uff0c\u5207\u52ff\u628a Cookie \u6216 Org ID \u53d1\u7ed9\u7b2c\u4e09\u65b9\u3002')}) $INNER ''
  Write-Host $mid
  Box-Line $(if($isEn){(_U 'Read-only \u00b7 Masked IP \u00b7 --watch | --cleanup-check | --en | --json')}else{(_U '\u53ea\u8bfb\u96f6\u91c7\u96c6 \u00b7 --watch | --cleanup-check | --en | --show-ip | --json')})
  Write-Host $bot

  if ($Strict -and ($grade -eq 'high_risk' -or $script:hasFail)) { exit 1 }
}

Invoke-ClaudeEnvCheck -RawArgs $args
