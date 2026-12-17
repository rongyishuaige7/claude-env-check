<#
.SYNOPSIS
  claude-env-check v0.3.1 - Zero-dependency, read-only Claude network & environment check (Windows PowerShell 5.1+ / 7+).
  100% read-only: never modifies system settings and never reads credentials, cookies, tokens, or API keys.

.EXAMPLE
  irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
  $env:CLAUDE_ENV_CHECK_ARGS="--en --cleanup-check"; irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex
#>

$ErrorActionPreference = 'Stop'

function Invoke-ClaudeEnvCheck {
  param([string[]]$RawArgs)

  $Version = '0.3.1'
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
          Write-Host "claude-env-check v$Version`n用法: irm https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1 | iex`n参数: --en, --zh, --json, --no-color, --mask-ip, --show-ip, --offline, --strict, --timeout <ms>, --watch, --interval <秒>, --count <次>, --cleanup-check"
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
      if ($w + $cw -gt ($maxW - 1)) { return "$acc…" }
      $acc += $ch; $w += $cw
    }
    return $acc
  }
  function Wrap-Emit([string]$text, [int]$maxW, [string]$prefix, [string]$contPrefix = '') {
    $t = $text.Trim()
    if (-not $t) { return }
    if ($contPrefix -eq '') { $contPrefix = $prefix }
    $cur = ''; $cw = 0; $emitted = $false
    foreach ($ch in $t.ToCharArray()) {
      $w = Get-DispW ([string]$ch)
      if ($cw + $w -gt $maxW) {
        Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur)
        $emitted = $true
        if ($ch -eq ' ') { $cur = ''; $cw = 0 } else { $cur = [string]$ch; $cw = $w }
      } else {
        $cur += $ch; $cw += $w
      }
    }
    if ($cur) { Box-Line ($(if ($emitted) { $contPrefix } else { $prefix }) + $cur) }
  }
  $INNER = 70; $top = "╭" + ("─" * 72) + "╮"; $mid = "├" + ("─" * 72) + "┤"; $bot = "╰" + ("─" * 72) + "╯"
  function Box-Line([string]$c) { Write-Host ("│ " + (Pad-R (Trunc-W $c $INNER) $INNER) + " │") }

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
  $DcAsns  = @(16509,14618,15169,396982,8075,14061,20473,63949,24940,16276,31898,45102,132203,136907,9009,212238,60068,25820,906,54574,60781,28753,51167,12876,36352,13335,209242,46562,53667,398101,3223,49505,49981,62240,54600,21859,40676,46844,35916,63473,917,3214,138997,397373,398493,141039)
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
    if ($label -match '\b(aws|amazon|google cloud|google llc|azure|microsoft|digitalocean|vultr|choopa|linode|akamai|hetzner|ovh|oracle|alicloud|alibaba|tencent|huawei|m247|datacamp|cdn77|bandwagon|it7|dmit|leaseweb|contabo|scaleway|racknerd|colocrossing|buyvm|frantech|peg tech|zenlayer|psychz|sharktech|multacom|hosthatch|misaka|xtom|hosting|cloud|datacenter|data center|vps|colocation|dedicated server)\b') { return 'datacenter' }
    if ($label -match '\b(gtt communications|cogent|hurricane electric|arelion|telia carrier|ntt communications|tata communications|lumen|level 3|tier 1|transit)\b') { return 'transit' }
    if ($label -match '\b(residential|broadband|fiber|fibre|cable|telecom|telecommunications|wireless|mobile|cellular|t-mobile|verizon wireless|comcast|xfinity|at&t|verizon|spectrum|charter|cox|ntt|kddi|softbank|singtel|starhub|british telecom|virgin media|deutsche telekom|telstra|rogers|bell canada|telus|chunghwa|chinanet|china unicom|china mobile)\b') { return 'residential' }
    return 'unknown'
  }

  function Invoke-HttpProbe([string]$Url, [string]$ProxyUrl, [string]$Method = 'GET', [int]$ReqTimeoutMs = 5000) {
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
      $envKeys = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(ANTHROPIC_|CLAUDE_)' } | Select-Object -ExpandProperty Name | Sort-Object -Unique)
    } catch {}

    $foundCount = $procs.Count + $existingCount + $envKeys.Count
    if ($JsonMode) {
      @{ version = $Version; runtime = 'powershell'; cleanup = $true; processes = $procs; paths = $pathResults; backupReminders = $backups; envVarNames = $envKeys; foundCount = $foundCount } | ConvertTo-Json -Depth 5
      return
    }

    Write-Host $top
    $ttl = if($isEn){'Claude Account Switch Local Residue Audit'}else{'Claude 换号前本地残留只读审计'}
    $ver = "v$Version"
    Box-Line ($ttl + (' ' * [math]::Max(1, $INNER - (Get-DispW $ttl) - (Get-DispW $ver))) + $ver)
    Box-Line $(if($isEn){'100% Read-only · Checks presence only, never reads secrets or deletes'}else{'100% 只读·仅检测路径与变量名是否存在，绝不读取凭证或删文件'})
    Write-Host $mid
    if ($foundCount -eq 0) { Box-Line $(if($isEn){'● Clean: No Claude processes or residue found'}else{'● 本地非常干净：未发现 Claude 进程或残留目录'}) }
    else { Box-Line $(if($isEn){"▲ Found $foundCount local residue item(s) / running processes"}else{"▲ 发现 $foundCount 项本地残留或运行中进程（换新号前建议先清场）"}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Running Claude Processes'}else{'运行中 Claude 进程'})
    if ($procs.Count -gt 0) { Box-Line $(if($isEn){"▲ Active ($($procs.Count)): $($procs -join ', ')"}else{"▲ 发现 $($procs.Count) 个相关进程，请先完全退出: $($procs -join ', ')"}) }
    else { Box-Line $(if($isEn){'● No running Claude Desktop / Claude Code processes detected'}else{'● 未检测到运行中的 Claude Desktop / Claude Code 进程'}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Local Config & Cache Paths'}else{'本地配置文件与缓存路径'})
    foreach ($pr in $pathResults) {
      $tag = if ($pr.exists) { if($isEn){'[EXISTS]'}else{'[存在]'} } else { if($isEn){'[CLEAN] '}else{'[已清]'} }
      Box-Line "$tag $($pr.path)"
    }
    if ($backups.Count -gt 0) {
      Write-Host $mid
      Box-Line $(if($isEn){'Back Up Personal Configs First'}else{'清理前建议先备份以下个人配置'})
      foreach ($bk in $backups) { Box-Line "○ $bk" }
    }
    Write-Host $mid
    Box-Line $(if($isEn){'Residual Env Var Names (Values Never Read)'}else{'Shell 残留环境变量名（不读取值）'})
    if ($envKeys.Count -gt 0) { Box-Line "▲ $($envKeys -join ', ')" }
    else { Box-Line $(if($isEn){'● No ANTHROPIC_* / CLAUDE_* shell variables detected'}else{'● 未检测到残留 ANTHROPIC_* / CLAUDE_* 变量'}) }
    Write-Host $mid
    Box-Line $(if($isEn){'Manual High-Risk Traces (Untouched by Tool)'}else{'必须手动核对的高风险痕迹（本工具不触碰）'})
    if ($isEn) {
      Wrap-Emit 'OS Credentials: Search "claude" / "anthropic" in Windows Credential Manager and delete stale entries.' ($INNER - 2) '• ' '  '
      Wrap-Emit 'Browser Isolation: Create a fresh Profile (do NOT just log out); avoid anti-detect browsers.' ($INNER - 2) '• ' '  '
      Wrap-Emit 'Site Data: Clear cookies & storage for claude.ai, anthropic.com, stripe.com (incl. Stripe Link).' ($INNER - 2) '• ' '  '
      Wrap-Emit 'IP Rotation: Switch to a clean residential IP before re-registering if banned on this IP.' ($INNER - 2) '• ' '  '
    } else {
      Wrap-Emit '系统凭据：Windows「凭据管理器」或 macOS「钥匙串访问」搜 claude / anthropic 删除旧条目。' ($INNER - 2) '• ' '  '
      Wrap-Emit '浏览器隔离：新建独立 Profile（不要只点退出登录），并避免使用指纹浏览器。' ($INNER - 2) '• ' '  '
      Wrap-Emit '彻底清站：若沿用原浏览器，清除 claude.ai、anthropic.com、stripe.com（含 Stripe Link）站点数据。' ($INNER - 2) '• ' '  '
      Wrap-Emit '出口更换：若旧号在该 IP 被封（尤其机房 IP），务必同时更换干净住宅出口，否则清机无效。' ($INNER - 2) '• ' '  '
    }
    Write-Host $mid
    Box-Line $(if($isEn){'100% read-only · --zh for Chinese | --json for JSON'}else{'100% 只读检查 · 如需英文请加 --en · 输出 JSON 请加 --json'})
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
        $asnType = if ($tWarp -in @('on','plus')) { 'vpn' } else { Classify-Asn $asn $org $isp }
        $isRelay = ($asnType -eq 'datacenter') -and (Is-RelayVpsAsn $asn)
        return @{ ok = $true; ip = $tIp; cc = $cc; colo = $tColo; warp = $tWarp; asn = $asn; org = $org; isp = $isp; regionStatus = (Classify-Region $cc); asnType = $asnType; isRelayVps = $isRelay }
      }
    }
    $res = Invoke-HttpProbe 'https://ipwho.is/' $ProxyUrl 'GET' $TimeoutMs
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      try {
        $d = $res.body | ConvertFrom-Json
        if ($d.success -ne $false -and $d.ip) {
          $asnStr = if ($d.connection.asn) { "AS$($d.connection.asn)" } else { '' }
          $cc = ([string]$d.country_code).ToUpperInvariant()
          $aType = Classify-Asn $asnStr $d.connection.org $d.connection.isp
          return @{ ok = $true; ip = $d.ip; cc = $cc; asn = $asnStr; org = $d.connection.org; isp = $d.connection.isp; regionStatus = (Classify-Region $cc); asnType = $aType; isRelayVps = (($aType -eq 'datacenter') -and (Is-RelayVpsAsn $asnStr)) }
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
          $aType = Classify-Asn $asnStr $orgStr ''
          return @{ ok = $true; ip = $d.ip; cc = $cc; asn = $asnStr; org = $orgStr; isp = ''; regionStatus = (Classify-Region $cc); asnType = $aType; isRelayVps = (($aType -eq 'datacenter') -and (Is-RelayVpsAsn $asnStr)) }
        }
      } catch {}
    }
    $res = Invoke-HttpProbe 'https://cloudflare.com/cdn-cgi/trace' $ProxyUrl 'GET' $TimeoutMs
    if ($res.ok -and $res.statusCode -ge 200 -and $res.statusCode -lt 300) {
      $ipLine = ($res.body -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', ''
      $locLine = ($res.body -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', ''
      if ($ipLine) {
        $cc = $locLine.Trim().ToUpperInvariant()
        return @{ ok = $true; ip = $ipLine.Trim(); cc = $cc; asn = ''; org = ''; isp = ''; regionStatus = (Classify-Region $cc); asnType = 'unknown'; isRelayVps = $false }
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
        $badge = switch ($status) { 'ok' {'● OK'}; 'blocked' {'● BLOCKED'}; 'leak' {'✖ LEAK!'}; default {'▲ DRIFT'} }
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
      $v6Out = (& curl.exe -6 --noproxy '*' -fsS --max-time $v6Sec 'https://claude.ai/cdn-cgi/trace' 2>$null) -join "`n"
      if ($v6Out) {
        $ip6 = ($v6Out -split "`n" | Where-Object { $_ -match '^ip=' } | Select-Object -First 1) -replace '^ip=', ''
        $loc6 = ($v6Out -split "`n" | Where-Object { $_ -match '^loc=' } | Select-Object -First 1) -replace '^loc=', ''
        if ($ip6 -and $ip6.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $ip6.Trim(); $ipv6Cc = $loc6.Trim().ToUpperInvariant() }
      }
      if (-not $ipv6Reachable) {
        $v6Out = (& curl.exe -6 --noproxy '*' -fsS --max-time $v6Sec 'https://api6.ip.sb/geoip' 2>$null) -join "`n"
        if ($v6Out) {
          try {
            $d6 = $v6Out | ConvertFrom-Json
            if ($d6.ip -and $d6.ip.Contains(':')) { $ipv6Reachable = $true; $ipv6Ip = $d6.ip; $ipv6Cc = ([string]$d6.country_code).ToUpperInvariant() }
          } catch {}
        }
      }
      if (-not $ipv6Reachable) {
        $v6Out = (& curl.exe -6 --noproxy '*' -fsS --max-time $v6Sec 'https://cloudflare.com/cdn-cgi/trace' 2>$null) -join "`n"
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
      Add-Finding 'egress_probe_failed' 'warn' 25 $(if($isEn){'Could not determine public egress IP'}else{'无法探测当前出口 IP'}) $(if($isEn){'All lookup providers timed out.'}else{'所有公网 IP 查询源均超时或失败。'}) '--timeout 8000'
    } else {
      if ($activeEgress.regionStatus -eq 'unsupported') {
        Add-Finding 'egress_unsupported_region' 'fail' 45 $(if($isEn){'Egress country is unsupported by Anthropic'}else{'出口地区不在 Anthropic 支持列表内'}) $(if($isEn){"Active egress is $($activeEgress.cc)."}else{"当前主出口地区为 $($activeEgress.cc)，直接访问会触发风控。"}) $(if($isEn){'Switch proxy to US/JP/SG/GB.'}else{'请将代理切换至 US / JP / SG / GB 等受支持地区节点。'})
      }
      if ($activeEgress.asnType -eq 'datacenter') {
        $relayMsg = if ($activeEgress.isRelayVps) { if($isEn){' (shared/relay VPS ASN, medium-high risk)'}else{'（常见中转/机房 ASN，中高风险）'} } else { '' }
        Add-Finding 'egress_datacenter_asn' 'warn' 20 $(if($isEn){'Exit IP belongs to a Datacenter / VPS ASN'}else{'当前出口为常见机房 / VPS ASN'}) "$($activeEgress.asn) $($activeEgress.org)$relayMsg" $null
      } elseif ($activeEgress.asnType -eq 'transit') {
        Add-Finding 'egress_transit_asn' 'warn' 10 $(if($isEn){'Exit IP belongs to a backbone / transit ASN'}else{'当前出口为骨干转接/托管商 ASN'}) "$($activeEgress.asn) $($activeEgress.org)" $null
      } elseif ($activeEgress.asnType -eq 'vpn') {
        Add-Finding 'egress_vpn_asn' 'warn' 20 $(if($isEn){'Exit IP belongs to a commercial VPN ASN'}else{'当前出口为商业 VPN 公共出口'}) "$($activeEgress.asn) $($activeEgress.org)" $null
      }
    }
    if ($webApiSplit.code -eq 'region_split') {
      Add-Finding 'anthropic_web_api_region_split' 'fail' 25 $(if($isEn){'claude.ai and api.anthropic.com exit in different countries'}else{'claude.ai 与 api.anthropic.com 出口地区分裂'}) $(if($isEn){"Web=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)"}else{"网页端=$($webApiSplit.webCountry) API=$($webApiSplit.apiCountry)"}) $(if($isEn){'Route both domains to one region.'}else{'请将 anthropic.com 与 claude.ai 指向同一策略组。'})
    } elseif ($webApiSplit.code -eq 'ip_split') {
      Add-Finding 'anthropic_web_api_ip_split' 'warn' 10 $(if($isEn){'claude.ai and api.anthropic.com use different exit IPs'}else{'claude.ai 与 api.anthropic.com 出口 IP 不一致'}) '' $null
    }
    if ($ipv6Code -eq 'ipv6_unsupported_leak') {
      Add-Finding 'ipv6_unsupported_leak' 'fail' 30 $(if($isEn){'Direct IPv6 leak into unsupported region'}else{'检测到 IPv6 裸连泄露（高危）'}) $(if($isEn){"Direct IPv6 exits in $ipv6Cc."}else{"直连 IPv6 出口落在 $ipv6Cc，而代理仅接管 IPv4。"}) $(if($isEn){'Disable interface IPv6 or proxy IPv6.'}else{'建议关闭网卡 IPv6 或在代理中开启 IPv6 接管。'})
    } elseif ($ipv6Code -eq 'ipv6_region_split') {
      Add-Finding 'ipv6_region_split' 'warn' 15 $(if($isEn){'IPv4 and IPv6 egress countries differ'}else{'IPv4 与 IPv6 出口地区不一致'}) "IPv4=$($activeEgress.cc) IPv6=$ipv6Cc" $null
    } elseif ($ipv6Code -eq 'ipv6_local_enabled') {
      Add-Finding 'ipv6_local_enabled' 'warn' 5 $(if($isEn){'Local interface still has global IPv6 enabled'}else{'本地网卡仍启用全局 IPv6（存在回退泄露隐患）'}) $(if($hasCnGlobalV6){if($isEn){'Global IPv6 (domestic ISP prefix) bound locally.'}else{'本机网卡仍绑定全局 IPv6（含国内运营商前缀）。'}}else{if($isEn){'Global IPv6 bound locally; dropping TUN may leak.'}else{'本机网卡仍绑定全局 IPv6，断开 TUN 存在回退泄露隐患。'}}) $(if($isEn){'Disable IPv6 on active adapter or route IPv6 via TUN.'}else{'建议在网卡设置中禁用 IPv6 或确认代理已接管 IPv6。'})
    }
  }
  switch ($proxyCode) {
    'no_proxy_bypass' { Add-Finding 'no_proxy_bypass' 'fail' 25 $(if($isEn){'NO_PROXY bypasses Anthropic'}else{'NO_PROXY 规则绕过了 Anthropic 域名'}) ($noProxyRisk.matched -join ', ') $(if($isEn){'Remove * and anthropic.com from NO_PROXY.'}else{'请从 NO_PROXY 中移除 * 或 anthropic.com / claude.ai。'}) }
    'system_on_env_empty_split' { Add-Finding 'proxy_split_system_vs_terminal' 'fail' 25 $(if($isEn){'Proxy split: Browser proxied, terminal direct'}else{'浏览器走了代理，但终端直连（分流分裂）'}) $(if($isEn){"OS proxy $($sysEgress.cc) vs direct $($directEgress.cc)."}else{"系统代理已开启，但终端未设置 HTTP(S)_PROXY。"}) '$env:HTTPS_PROXY="http://127.0.0.1:<PORT>"' }
    { $_ -in @('system_on_env_empty_tun_masked','system_on_env_empty_unverified') } { Add-Finding 'proxy_env_missing_tun_masked' 'warn' 10 $(if($isEn){'System proxy ON, terminal env vars unset'}else{'系统代理已开但终端环境变量为空'}) $(if($isEn){'Likely masked by TUN mode.'}else{'若关闭 TUN，Claude Code 将直接裸连。'}) $null }
    'system_env_region_mismatch' { Add-Finding 'proxy_system_env_mismatch' 'warn' 10 $(if($isEn){'System and terminal proxies exit in different countries'}else{'系统代理与终端代理出口地区不一致'}) "OS=$($sysEgress.cc) ENV=$($envEgress.cc)" $null }
    'env_on_system_off_direct_unsupported' { Add-Finding 'proxy_env_only_browser_risk' 'warn' 10 $(if($isEn){'Terminal proxy ON, OS system proxy OFF'}else{'仅终端设置了代理，系统代理未开启'}) $(if($isEn){'Browser/Desktop may leak unless TUN is active.'}else{'若未开启 TUN，网页与桌面端可能裸连。'}) $null }
  }
  if ($missingTunWarn) {
    Add-Finding 'tun_not_active' 'warn' 5 $(if($isEn){'System/Env proxy enabled without TUN takeover'}else{'已开系统/终端代理，但未检测到 TUN 接管'}) $(if($isEn){'Electron desktop apps or child tools may bypass OS proxy without TUN.'}else{'未检测到 TUN 虚拟网卡或 Fake-IP，桌面端/子进程仍可能绕过系统代理。'}) $(if($isEn){'Enable TUN mode in Clash / Mihomo.'}else{'建议开启 Clash / Mihomo 的 TUN 模式。'})
  }
  if ($loopbackMissing) {
    Add-Finding 'proxy_missing_localhost_bypass' 'warn' 5 $(if($isEn){'Proxy bypass list omits localhost / 127.0.0.1'}else{'代理绕过列表缺少 localhost / 127.0.0.1'}) "$(($loopbackSources -join ', ')): $($loopbackMissingItems -join ', ')" $(if($isEn){'Add localhost,127.0.0.1,::1 to ProxyOverride / NO_PROXY.'}else{'请将 localhost,127.0.0.1,<local> 加入系统代理忽略列表与 NO_PROXY。'})
  }
  if ($envConflicts.Count -gt 0) {
    Add-Finding 'proxy_env_var_conflict' 'warn' 5 $(if($isEn){'Conflicting proxy environment variables'}else{'代理环境变量大小写/协议端口冲突'}) ($envConflicts -join ', ') $(if($isEn){'Align HTTP_PROXY / HTTPS_PROXY / ALL_PROXY.'}else{'请统一代理环境变量端口配置。'})
  }
  if (-not $Offline) {
    if ($dnsHijack) { Add-Finding 'dns_hijack' 'fail' 25 $(if($isEn){'DNS resolves to loopback/private IP'}else{'Claude 域名解析异常（疑似劫持）'}) 'Check hosts file.' $null }
    elseif ($dnsTlsErr) { Add-Finding 'tls_verification_failed' 'fail' 25 $(if($isEn){'TLS verification failed'}else{'HTTPS 证书校验失败'}) '' $null }
    elseif ($dnsUnreach.Count -gt 0) { Add-Finding 'endpoint_unreachable' 'fail' 20 $(if($isEn){'Anthropic endpoint unreachable'}else{'Anthropic 核心域名不可达'}) ($dnsUnreach -join ', ') $null }
    elseif ($dnsMaxRtt -gt 2000) { Add-Finding 'endpoint_high_latency' 'warn' 5 $(if($isEn){'High RTT latency to Anthropic'}else{'Anthropic 接口往返延迟偏高'}) "$dnsMaxRtt ms" $null }
    $maskedRes = Mask-Ip $dnsResolverIp
    if ($dnsLeakStatus -eq 'leak_unsupported') {
      Add-Finding 'dns_leak_unsupported' 'fail' 20 $(if($isEn){'DNS queries leak to an unsupported region'}else{'DNS 解析出口泄露至不受支持地区'}) "$dnsResolverCc ($maskedRes)" $(if($isEn){'Enable TUN Fake-IP or proxy DoH.'}else{'建议开启 TUN Fake-IP 或远程 DoH 解析。'})
    } elseif ($dnsLeakStatus -in @('domestic_resolver', 'leak_mismatch')) {
      Add-Finding 'dns_domestic_resolver' 'warn' 10 $(if($isEn){'OS DNS / upstream resolver differs from proxy region'}else{'本机 DNS 或上游解析与代理地区不一致'}) "$dnsResolverCc ($maskedRes)" $(if($isEn){'Use TUN Fake-IP or 1.1.1.1 DoH over proxy.'}else{'建议开启 TUN Fake-IP 或使用海外 DoH。'})
    } elseif ($dnsLeakStatus -eq 'fakeip_domestic_underlying') {
      Add-Finding 'dns_leak_under_fakeip' 'info' 0 $(if($isEn){'Underlying domestic DNS detected (Safe under Fake-IP)'}else{'底层存在国内 DNS，但已由 Fake-IP 接管（安全）'}) "$maskedRes" $null
    }
  }
  if ($sNoProxyBypass) { Add-Finding 'claude_settings_no_proxy_bypass' 'warn' 10 $(if($isEn){'settings.json NO_PROXY bypasses Anthropic'}else{'~/.claude/settings.json NO_PROXY 绕过代理'}) '' $null }
  if ($sProxyConflict) { Add-Finding 'claude_settings_proxy_conflict' 'warn' 5 $(if($isEn){'settings.json proxy differs from shell'}else{'~/.claude/settings.json 代理与终端不一致'}) $settingsProxy $null }
  if ($tlsVerifDisabled) { Add-Finding 'tls_reject_unauthorized_disabled' 'warn' 10 $(if($isEn){'NODE_TLS_REJECT_UNAUTHORIZED=0 disables TLS verification'}else{'检测到 NODE_TLS_REJECT_UNAUTHORIZED=0（跳过证书校验）'}) $(if($isEn){'Exposes Claude Code to MITM risk.'}else{'全局关闭证书验证存在劫持风险，请移除。'}) $null }
  if ($authEnvConflict) { Add-Finding 'claude_auth_env_conflict' 'warn' 5 $(if($isEn){'Both ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are set'}else{'同时定义了 ANTHROPIC_API_KEY 与 ANTHROPIC_AUTH_TOKEN'}) $(if($isEn){'Variable names only checked; keep one auth var.'}else{'仅检测到变量名同时存在（不读值），混用易导致鉴权冲突。'}) $null }
  if ($cloudOverrides.Count -gt 0) { Add-Finding 'claude_cloud_provider_override' 'info' 0 $(if($isEn){"Cloud provider override enabled ($($cloudOverrides -join ', '))"}else{"检测到云厂商托管开关（$($cloudOverrides -join ', ')）"}) $(if($isEn){'Routes via cloud backend instead of claude.ai OAuth.'}else{'当前通过云平台后端接入模型。'}) $null }
  if ($baseUrlKind -eq 'local_gateway') {
    if ($localGwReachable -eq $false) {
      Add-Finding 'claude_local_gateway_unreachable' 'warn' 5 $(if($isEn){'Local gateway port is not listening (ANTHROPIC_BASE_URL)'}else{'本地网关端口未监听 (ANTHROPIC_BASE_URL)'}) $(if($isEn){"Configured to use $activeBase (from $baseUrlSource), but nothing is listening on that loopback port, so Claude Code requests will fail."}else{"当前配置指向 $activeBase（来自${baseUrlSource}），但本地回环端口当前无服务监听，Claude Code 请求将直接连接失败。"}) $(if($isEn){'Start cc-switch / your local router, or remove the stale ANTHROPIC_BASE_URL entry.'}else{'请先启动 cc-switch / 本地代理网关，或移除无效的 ANTHROPIC_BASE_URL 配置。'})
    } else {
      $gwNote = if ($localGwReachable -eq $true) { if ($isEn) { ' (port listening)' } else { '（本地端口监听正常）' } } else { '' }
      Add-Finding 'claude_local_gateway' 'info' 0 $(if($isEn){'Local loopback gateway configured (ANTHROPIC_BASE_URL)'}else{'检测到本地代理/切换网关 (ANTHROPIC_BASE_URL)'}) $(if($isEn){"Points to $activeBase (from $baseUrlSource, common with cc-switch/local routers)$gwNote; upstream may still use official API depending on that service's proxy."}else{"当前指向 $activeBase（来自${baseUrlSource}，常见于 cc-switch 等工具）$gwNote，上游仍可能走官方接口，实际出口取决于该服务自身代理配置。"}) $null
    }
  }
  elseif ($baseUrlKind -eq 'remote_gateway') { Add-Finding 'claude_custom_base_url' 'info' 0 $(if($isEn){'Remote custom gateway configured (ANTHROPIC_BASE_URL)'}else{'检测到远程自定义 API 网关 (ANTHROPIC_BASE_URL)'}) "$activeBase (from $baseUrlSource)" $null }
  if ($tzMismatch) { Add-Finding 'timezone_mismatch_harmless' 'info' 0 $(if($isEn){'Local timezone differs (Harmless)'}else{'本地时区与出口不同（无需处理）'}) $(if($isEn){'No need to change OS time or warm up account.'}else{'无需修改系统时间或所谓“养号”。'}) $null }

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

  $title = if($isEn){'Claude Environment & Network Check'}else{'Claude 环境与网络健康体检'}
  $ver = "v$Version"
  Write-Host $top
  Box-Line ($title + (' ' * [math]::Max(1, $INNER - (Get-DispW $title) - (Get-DispW $ver))) + $ver)
  Box-Line $(if($isEn){'Read-only local check · Zero credentials accessed'}else{'仅本地只读检测 · 不读写凭证与历史记录'})
  Write-Host $mid
  $filled = [int][math]::Round(($finalScore / 100.0) * 16)
  $bar = ("█" * $filled) + ("░" * (16 - $filled))
  $gText = switch ($grade) { 'low_risk' { if($isEn){'Low Risk (Clean)'}else{'低风险（环境健康）'} }; 'medium_risk' { if($isEn){'Medium Risk'}else{'中风险（建议排查）'} }; default { if($isEn){'High Risk'}else{'高风险（存在封号雷区）'} } }
  Box-Line ("$(if($isEn){'Health Score'}else{'健康评分'}): $($finalScore.ToString().PadLeft(3)) / 100  $bar  $gText")
  $exitTxt = if ($Offline) { if($isEn){'Offline local checks only'}else{'离线仅本地检查'} } elseif ($activeEgress.ok) { $locTag = if($activeEgress.colo){"$($activeEgress.cc)·$($activeEgress.colo)"}else{$activeEgress.cc}; "$(Mask-Ip $activeEgress.ip) ($locTag) · $($activeEgress.asnType) · $activeSource" } else { $activeSource }
  Box-Line ("$(if($isEn){'Active Exit'}else{'当前主出口'}): $exitTxt")
  $tunTxt = if ($tunActive -or $activeSource -eq 'tun_proxy') { if($isEn){' (TUN Proxy)'}else{' (TUN 透明代理)'} } else { '' }
  Box-Line ("$(if($isEn){'Proxy State'}else{'代理状态'}): OS=$(if($sysEnabled){"ON ($sysUrlSafe)"}else{'OFF'}) | ENV=$(if($envEnabled){"ON ($envPrimarySafe)"}else{'OFF'})$tunTxt")
  Write-Host $mid
  Box-Line $(if($isEn){'Check Breakdown'}else{'分项体检结果'})
  function Row-Fmt($st, $lbl, $val) {
    $gl = switch ($st) { 'pass'{'●'}; 'warn'{'▲'}; 'fail'{'✖'}; default{'○'} }
    $bd = switch ($st) { 'pass'{if($isEn){'PASS'}else{'正常'}}; 'warn'{if($isEn){'WARN'}else{'注意'}}; 'fail'{if($isEn){'FAIL'}else{'高危'}}; default{if($isEn){'INFO'}else{'提示'}} }
    $prefix = "$gl $(Pad-R $bd 4)  $(Pad-R $lbl 20)  "
    return ($prefix + (Trunc-W $val ($INNER - (Get-DispW $prefix))))
  }
  Box-Line (Row-Fmt $egressStatus $(if($isEn){'Egress IP & ASN'}else{'出口地区与归属'}) $(if($Offline){'Offline'}elseif($activeEgress.ok){"$($activeEgress.cc) · $($activeEgress.asn) $($activeEgress.asnType)"}else{'Lookup failed'}))
  $v6Text = if($Offline){'Offline'}elseif($ipv6Reachable){"$(Mask-Ip $ipv6Ip) ($ipv6Cc)"}elseif($ipv6Code -eq 'ipv6_local_enabled'){if($isEn){'Unreachable (local global IPv6 active)'}else{'探测超时（本地网卡仍启用全局 IPv6）'}}else{if($isEn){'Unreachable (Safe)'}else{'不可达（无泄露）'}}
  Box-Line (Row-Fmt $ipv6Status $(if($isEn){'IPv6 Leak Guard'}else{'IPv6 裸连泄露'}) $v6Text)
  $effProxyStatus = if ($webApiSplit -and $webApiSplit.status -eq 'fail') { 'fail' } elseif ($proxyStatus -eq 'fail') { 'fail' } elseif (($webApiSplit -and $webApiSplit.status -eq 'warn') -or $proxyStatus -eq 'warn' -or $missingTunWarn -or $loopbackMissing -or $envConflicts.Count -gt 0) { 'warn' } else { 'pass' }
  $proxyValText = if ($effProxyStatus -eq 'pass') { if($tunActive -or $activeSource -eq 'tun_proxy'){if($isEn){'TUN transparent proxy'}else{'TUN 透明代理接管'}}else{'Proxy State OK'} } elseif ($webApiSplit -and $webApiSplit.code -ne 'aligned') { $webApiSplit.code } elseif ($proxyStatus -eq 'pass' -and $loopbackMissing) { if($isEn){'Bypass omits localhost'}else{'绕过列表缺少 localhost'} } elseif ($proxyStatus -eq 'pass' -and $envConflicts.Count -gt 0) { if($isEn){'Conflicting proxy env vars'}else{'代理环境变量端口冲突'} } elseif ($proxyStatus -eq 'pass' -and $missingTunWarn) { if($isEn){'Proxy active without TUN'}else{'未检测到 TUN 接管'} } else { $proxyCode }
  Box-Line (Row-Fmt $effProxyStatus $(if($isEn){'Proxy Split Check'}else{'代理分流一致性'}) $proxyValText)
  $dnsLeakTag = if ($dnsLeakStatus -eq 'leak_unsupported') { if($isEn){' (DNS Leak)'}else{' (DNS泄露)'} } elseif ($dnsLeakStatus -in @('domestic_resolver','leak_mismatch')) { if($isEn){' (Domestic DNS)'}else{' (国内DNS)'} } elseif ($dnsFakeIp) { ' (Fake-IP)' } else { '' }
  Box-Line (Row-Fmt $dnsStatus $(if($isEn){'DNS & Connectivity'}else{'DNS 与链路可达'}) $(if($Offline){'Offline'}else{"$($epSummaries['claude.ai']) · $($epSummaries['api'])$dnsLeakTag"}))
  Box-Line (Row-Fmt $envStatus $(if($isEn){'Env Consistency'}else{'本地环境一致性'}) "$localTz ($localLocale)")
  if ($script:findings.Count -gt 0) {
    Write-Host $mid
    Box-Line $(if($isEn){'Findings & Fixes'}else{'风险与建议'})
    foreach ($f in $script:findings) {
      $gl = switch ($f.severity) { 'pass'{'●'}; 'warn'{'▲'}; 'fail'{'✖'}; default{'○'} }
      $ded = if ($f.deduction -gt 0) { " (-$($f.deduction))" } else { '' }
      Box-Line "$gl $($f.title)$ded"
      if ($f.detail) { Wrap-Emit $f.detail ($INNER - 2) '  ' }
      if ($f.fix)    { Wrap-Emit "▸ $($f.fix)" ($INNER - 2) '  ' }
    }
  }
  Write-Host $mid
  Wrap-Emit $(if($isEn){'OS timezone/locale differences are normal; avoid anti-detect browsers and never share Cookies or Org IDs.'}else{'时区/语言差异属正常现象，无需养号或用指纹浏览器；重点防地区/IPv6/DNS 泄露，切勿把 Cookie 或 Org ID 发给第三方。'}) $INNER ''
  Write-Host $mid
  Box-Line $(if($isEn){'Read-only · Masked IP · --watch | --cleanup-check | --en | --json'}else{'只读零采集 · --watch | --cleanup-check | --en | --show-ip | --json'})
  Write-Host $bot

  if ($Strict -and ($grade -eq 'high_risk' -or $script:hasFail)) { exit 1 }
}

Invoke-ClaudeEnvCheck -RawArgs $args
