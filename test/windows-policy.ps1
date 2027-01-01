# Run only in the disposable CI shell. No external calls or registry changes.
$ErrorActionPreference = 'Stop'
$env:HTTPS_PROXY = 'socks5://127.0.0.1:7891'
$env:ALL_PROXY = ''
$env:HTTP_PROXY = ''
$env:NO_PROXY = '*'
$env:CLAUDE_ENV_CHECK_ARGS = ''
$global:requests = 0
$global:badArgs = $false
function Get-NetRoute {}
function Get-ItemProperty {}
function Get-NetIPAddress {}
function Get-DnsClientServerAddress {}
$global:scenario = @{ web = 'US'; api = 'US'; status = 403 }
function curl.exe {
  $global:requests++
  if ($args[0] -ne '-q' -or $args -notcontains 'no-bypass.invalid' -or $args -notcontains 'socks5h://127.0.0.1:7891') {
    $global:badArgs = $true
  }
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return [string]$global:scenario.status }
  if ($args[-1] -like '*/cdn-cgi/trace') {
    'ip=192.0.2.1'
    if ($args[-1] -like 'https://claude.ai/*') { 'loc=' + $global:scenario.web }
    else { 'loc=' + $global:scenario.api }
    'colo=SJC'
  } else {
    '{"success":true,"ip":"192.0.2.1","country_code":"US","connection":{"asn":7922}}'
  }
  '__CEC_CODE__:200'
}
function Resolve-DnsName { $global:badArgs = $true }
$target = (Resolve-Path ./check.ps1).Path
$report = (& $target --json) -join "`n" | ConvertFrom-Json
if ($global:requests -lt 5 -or $global:badArgs -or $report.mode -ne 'proxy' -or
    $report.checks.egress.active.evidence -ne 'verified' -or $report.checks.egress.webApiSplit.code -ne 'aligned' -or
    $report.checks.proxy.code -ne 'no_proxy_bypass') { throw 'Proxy isolation check failed' }
$before = $global:requests
$local = (& $target --json --offline) -join "`n" | ConvertFrom-Json
if ($local.coverage.complete -or $before -ne $global:requests -or $local.scored -ne $false -or $null -ne $local.score) { throw 'Offline probe or unscored contract failed' }
$watch = (& $target --json --watch --count 1) -join "`n" | ConvertFrom-Json
if ($watch.state -ne 'ok' -or $global:badArgs) { throw 'Watch isolation failed' }
foreach ($flag in @('--watch', '--full')) {
  $caught = $false
  try { & $target --offline $flag --count 1 } catch { $caught = $_.Exception.Message -match 'conflicts' }
  if (-not $caught) { throw 'Missing offline conflict' }
}

$env:NO_PROXY = 'localhost,127.0.0.1'
$matrix = Get-Content ./test/scenarios.json -Raw | ConvertFrom-Json
foreach ($item in $matrix) {
  $global:scenario = $item
  $global:LASTEXITCODE = 0
  $lines = & $target --json --strict
  $code = $LASTEXITCODE
  $report = ($lines -join [Environment]::NewLine) | ConvertFrom-Json
  if (-not $item.complete -and $item.grade -eq 'high_risk') {
    $output = (& $target --en --no-color 6>&1) -join [Environment]::NewLine
    foreach ($label in @('High Risk','Incomplete checks','Web exit','Third-party estimate')) {
      if (-not $output.Contains($label)) { throw "Missing label $label" }
    }
  }
  $evidence = if ($item.missing -contains 'web_trace') { 'reference' } else { 'verified' }
  if ($report.score -ne $item.score -or $report.grade -ne $item.grade -or
      $report.coverage.complete -ne $item.complete -or $report.mode -ne 'proxy' -or
      ($report.coverage.missing -join ',') -ne ($item.missing -join ',') -or
      ($report.coverage.skipped -join ',') -ne 'direct,ipv6,local_dns' -or
      $report.checks.egress.active.evidence -ne $evidence -or
      $report.checks.egress.webApiSplit.code -ne $item.split -or
      $report.checks.dns.leakStatus -ne 'unverified' -or $code -ne $item.strict -or $global:badArgs) {
    throw "Scenario $($item.name) failed. Score $($report.score), grade $($report.grade), exit $code."
  }
}
$global:LASTEXITCODE = 0

# An empty settings file cannot be verified. Use only the disposable CI directory.
$tmpDir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item -ItemType Directory -Path (Join-Path $tmpDir '.claude') -Force
Push-Location $tmpDir
try {
  $null = New-Item -ItemType File -Path '.claude\settings.json'
  $report = (& $target --offline --json) -join [Environment]::NewLine | ConvertFrom-Json
  if ($report.coverage.missing -notcontains 'settings') { throw 'Empty settings file went unreported' }
} finally {
  Pop-Location
  Remove-Item -LiteralPath $tmpDir -Recurse -Force
}

# API CN trace is still probed when web + third-party fallbacks fail with HTTP 503 (non-refused)
function curl.exe {
  $global:LASTEXITCODE = 0
  if ($args[-1] -like 'https://api.anthropic.com/cdn-cgi/trace*') {
    'ip=114.80.10.5'
    'loc=CN'
    '__CEC_CODE__:200'
  } elseif ($args -contains '-I') {
    '503'
  } else {
    ''
    '__CEC_CODE__:503'
  }
}
$apiOnly = (& $target --json) -join [Environment]::NewLine | ConvertFrom-Json
$unsup = $apiOnly.findings | Where-Object { $_.id -eq 'egress_unsupported_region' } | Select-Object -First 1
if ($apiOnly.grade -ne 'high_risk' -or $apiOnly.checks.egress.status -ne 'fail' -or -not $unsup -or -not $unsup.detail) {
  throw 'Windows API-only CN detection or finding detail check failed'
}

# No explicit proxy + no TUN: zero network probes and unscored -- / 100 card (never fake 100 / 100)
$env:HTTPS_PROXY = ''
$global:noNetCalls = 0
function curl.exe { $global:noNetCalls++; $global:LASTEXITCODE = 7 }
$noNetCard = (& $target --en --no-color 6>&1) -join [Environment]::NewLine
if ($global:noNetCalls -ne 0 -or -not $noNetCard.Contains(' -- / 100') -or $noNetCard.Contains('100 / 100') -or -not $noNetCard.Contains('Network skipped')) {
  throw "Windows unscored no-proxy check failed: calls=$global:noNetCalls`n$noNetCard"
}

# P0: Partial 198.18.0.0/15 TUN route and full default TUN without --tun must send 0 network probes
function Get-NetRoute {
  @(
    [pscustomobject]@{ InterfaceAlias = 'Ethernet'; DestinationPrefix = '0.0.0.0/0'; RouteMetric = 10; InterfaceMetric = 5 }
    [pscustomobject]@{ InterfaceAlias = 'Clash'; DestinationPrefix = '198.18.0.0/15'; RouteMetric = 1; InterfaceMetric = 1 }
  )
}
$global:tunNetCalls = 0
function curl.exe { $global:tunNetCalls++; $global:LASTEXITCODE = 7 }
$partialTunRep = (& $target --tun --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($global:tunNetCalls -ne 0 -or $partialTunRep.checks.proxy.tunActive -or $partialTunRep.checks.egress.activeSource -ne 'unverified') {
  throw "Windows partial Fake-IP TUN leaked requests: calls=$global:tunNetCalls"
}

function Get-NetRoute { [pscustomobject]@{ InterfaceAlias = 'Clash'; DestinationPrefix = '0.0.0.0/0'; RouteMetric = 1; InterfaceMetric = 1 } }
$defaultTunRep = (& $target --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($global:tunNetCalls -ne 0 -or -not $defaultTunRep.checks.proxy.tunActive -or $defaultTunRep.checks.egress.activeSource -ne 'unverified' -or
    $defaultTunRep.scored -ne $false -or $null -ne $defaultTunRep.score -or $defaultTunRep.grade -ne 'unscored') {
  throw "Windows default mode with TUN leaked requests or mis-scored: calls=$global:tunNetCalls"
}

# Non-TTY --full without override exits 2, and --agent blocks --full/--show-ip with exit 2
$env:CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY = ''
$env:CLAUDE_ENV_CHECK_AGENT = ''
$global:LASTEXITCODE = 0
$null = & $target --full --json 2>$null
if ($LASTEXITCODE -ne 2) { throw "Windows non-TTY --full must exit 2 without override, got $LASTEXITCODE" }

$env:CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY = '1'
$global:LASTEXITCODE = 0
$null = & $target --agent --full --json 2>$null
if ($LASTEXITCODE -ne 2) { throw "Windows --agent --full must exit 2 even with non-TTY override, got $LASTEXITCODE" }
$global:LASTEXITCODE = 0
$null = & $target --agent --show-ip --offline 2>$null
if ($LASTEXITCODE -ne 2) { throw "Windows --agent --show-ip must exit 2, got $LASTEXITCODE" }
$agentHelp = (& $target --agent --en --help 6>&1) -join [Environment]::NewLine
if ($agentHelp.Contains('--full') -or $agentHelp.Contains('--show-ip') -or -not $agentHelp.Contains('--agent')) {
  throw "Windows --agent --help leaked restricted flags:`n$agentHelp"
}
$agentJson = (& $target --agent --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($agentJson.agentMode -ne $true -or -not $agentJson.agentGuidance -or ($agentJson.agentGuidance -notmatch '--agent --tun --json')) {
  throw "Windows --agent --json missing agentMode/agentGuidance"
}
$agentCard = (& $target --agent --en --no-color 6>&1) -join [Environment]::NewLine
if ($agentCard.Contains('--full') -or -not $agentCard.Contains('--agent')) {
  throw "Windows --agent card leaked --full:`n$agentCard"
}

# P1-1: --full with direct IPv4 timeout leaves direct missing, caps at 85, and fails --strict
$env:HTTPS_PROXY = 'http://127.0.0.1:8000'
$env:NO_PROXY = 'localhost,127.0.0.1'
function Resolve-DnsName { [pscustomobject]@{ Strings = @('ns 1.1.1.1') } }
function curl.exe {
  $hasProxy = $args -contains '-x'
  $isV6 = $args -contains '-6'
  if ($isV6) { $global:LASTEXITCODE = 7; return '' }
  if (-not $hasProxy) { $global:LASTEXITCODE = 28; return '' }
  $proxyVal = $args[[Array]::IndexOf($args, '-x') + 1]
  if ($proxyVal -eq 'http://127.0.0.1:7890') {
    if ($args[-1] -like 'https://ipwho.is/*') {
      $global:LASTEXITCODE = 0
      '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'
      '__CEC_CODE__:200'
      return
    }
    $global:LASTEXITCODE = 22; '__CEC_CODE__:503'; return
  }
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return '403' }
  if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=73.15.20.10'; 'loc=US'; 'colo=SJC'; '__CEC_CODE__:200' }
  elseif ($args[-1] -like '*1.1.1.1*') { '{"success":true,"ip":"1.1.1.1","country_code":"US","connection":{"asn":13335}}'; '__CEC_CODE__:200' }
  else { '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; '__CEC_CODE__:200' }
}
$global:LASTEXITCODE = 0
$p1FullOut = (& $target --full --json --strict) -join [Environment]::NewLine
$p1FullCode = $LASTEXITCODE
$env:CLAUDE_ENV_CHECK_ALLOW_DIRECT_NON_TTY = ''
$p1Full = $p1FullOut | ConvertFrom-Json
if ($p1FullCode -ne 1 -or $p1Full.coverage.complete -or ($p1Full.coverage.missing -notcontains 'direct') -or $p1Full.score -ne 85) {
  throw "Windows P1-1 direct IPv4 timeout check failed: code=$p1FullCode score=$($p1Full.score) missing=$($p1Full.coverage.missing -join ',')"
}
function Get-ItemProperty { [pscustomobject]@{ ProxyEnable = 1; ProxyServer = '127.0.0.1:7890'; ProxyOverride = 'localhost;127.0.0.1' } }
$global:LASTEXITCODE = 0
$p1DualOut = (& $target --json --strict) -join [Environment]::NewLine
$p1DualCode = $LASTEXITCODE
$p1Dual = $p1DualOut | ConvertFrom-Json
if ($p1DualCode -ne 1 -or $p1Dual.checks.proxy.code -ne 'unverified' -or $p1Dual.coverage.complete -or ($p1Dual.coverage.missing -notcontains 'system_proxy') -or $p1Dual.score -ne 85) {
  throw "Windows P1-1 secondary reference proxy check failed: code=$p1DualCode proxy=$($p1Dual.checks.proxy.code) missing=$($p1Dual.coverage.missing -join ',')"
}
function Get-ItemProperty {}
function Resolve-DnsName { $global:badArgs = $true }
$env:HTTPS_PROXY = ''
$global:LASTEXITCODE = 0

# Explicit --tun opt-in on active full-default TUN probes IPv4-pinned (-4) exit & reachability
$global:tunMissingV4 = $false
function curl.exe {
  if ($args -notcontains '-4') { $global:tunMissingV4 = $true }
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return '403' }
  if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=73.15.20.10'; 'loc=US'; 'colo=SJC'; '__CEC_CODE__:200' }
  else { '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; '__CEC_CODE__:200' }
}
$tunReport = (& $target --tun --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($global:tunMissingV4 -or $tunReport.mode -ne 'tun' -or $tunReport.checks.egress.activeSource -ne 'tun_proxy' -or $tunReport.checks.egress.active.evidence -ne 'verified' -or
    $tunReport.checks.proxy.status -ne 'pass' -or $tunReport.checks.ipv6.code -ne 'unverified' -or $tunReport.score -ne 85 -or
    -not $tunReport.scoreCap -or $tunReport.scoreCap.reason -ne 'unverified') {
  throw "Windows --tun opt-in probe check failed: score=$($tunReport.score) missingV4=$global:tunMissingV4"
}

# v0.7.0: High-risk relay VPS ASN (AS54600) deducts -35 and caps at 60
function curl.exe {
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return '403' }
  if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=107.148.216.65'; 'loc=US'; 'colo=SJC'; '__CEC_CODE__:200' }
  else { '{"success":true,"ip":"107.148.216.65","country_code":"US","connection":{"asn":54600,"org":"PEG TECH INC"}}'; '__CEC_CODE__:200' }
}
$relayRep = (& $target --tun --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($relayRep.score -ne 60 -or $relayRep.grade -ne 'medium_risk' -or
    -not $relayRep.scoreCap -or $relayRep.scoreCap.reason -ne 'relay_vps' -or
    -not ($relayRep.findings | Where-Object { $_.id -eq 'egress_relay_vps_asn' -and $_.deduction -eq 35 })) {
  throw "Windows v0.7.0 relay VPS cap check failed: score=$($relayRep.score)"
}

# v0.5.0: 6th main residue row + deep --cleanup-check (tracking keys without secret leaks, telemetry/projects, cmdkey, Desktop storage)
$resHome = Join-Path ([IO.Path]::GetTempPath()) ('cec-win-res-' + [guid]::NewGuid().ToString())
$oldHome = $HOME
$oldAppData = $env:APPDATA
try {
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome '.claude\telemetry') -Force
  Set-Content -Path (Join-Path $resHome '.claude\telemetry\event.json') -Value '{}' -Encoding UTF8
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome '.claude\projects\proj1') -Force
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome '.claude\projects\proj2') -Force
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome 'AppData\Roaming\Claude\Local Storage') -Force
  Set-Content -Path (Join-Path $resHome 'AppData\Roaming\Claude\Cookies') -Value 'secret-cookie' -Encoding UTF8
  Set-Content -Path (Join-Path $resHome '.claude.json') -Value '{"userID":"WIN-SECRET-UUID","oauthAccount":{"emailAddress":"win@secret.invalid"},"cachedStatsigGates":{}}' -Encoding UTF8

  $env:APPDATA = Join-Path $resHome 'AppData\Roaming'
  function cmdkey {
    'Currently stored credentials:'
    '    Target: LegacyGeneric:target=Claude Code-credentials'
  }
  $origHomeVar = Get-Variable HOME -Scope Global -ErrorAction SilentlyContinue
  # Point script's $HOME resolution via temporary wrapper scope where $HOME is overridden
  $psSrc = Get-Content -LiteralPath $target -Raw
  $psSrcPatched = $psSrc.Replace('$HOME', '($env:CEC_TEST_HOME)')
  $env:CEC_TEST_HOME = $resHome
  $patchedScript = Join-Path $resHome 'check-patched.ps1'
  Set-Content -LiteralPath $patchedScript -Value $psSrcPatched -Encoding Ascii

  $resMainRaw = (& $patchedScript --offline --json) -join [Environment]::NewLine
  if ($resMainRaw.Contains('WIN-SECRET-UUID') -or $resMainRaw.Contains('win@secret.invalid')) {
    throw 'Windows residue check leaked secret value in main JSON'
  }
  $resMain = $resMainRaw | ConvertFrom-Json
  if (-not $resMain.checks.residue.hasResidue -or $resMain.checks.residue.status -ne 'warn' -or
      ($resMain.checks.residue.claudeJsonTrackingKeys -join ',') -ne 'userID,oauthAccount' -or
      -not ($resMain.findings | Where-Object { $_.id -eq 'local_account_residue_heavy' -and $_.deduction -eq 10 })) {
    throw "Windows main residue check failed: $resMainRaw"
  }

  $resMainCard = (& $patchedScript --offline --en --no-color 6>&1) -join [Environment]::NewLine
  if (-not $resMainCard.Contains('Account / Device ID') -or -not $resMainCard.Contains('multi-surface traces (-10)') -or $resMainCard.Contains('WIN-SECRET-UUID')) {
    throw "Windows 6th main row rendering failed:`n$resMainCard"
  }

  $resCleanRaw = (& $patchedScript --cleanup-check --json) -join [Environment]::NewLine
  if ($resCleanRaw.Contains('WIN-SECRET-UUID')) { throw 'Windows cleanup JSON leaked secret value' }
  $resClean = $resCleanRaw | ConvertFrom-Json
  $projItem = $resClean.telemetryAndSessions | Where-Object { $_.kind -eq 'projects' } | Select-Object -First 1
  $credHit = $resClean.osCredentials | Where-Object { $_.store -eq 'windows_credman' -and $_.exists } | Select-Object -First 1
  $deskHit = $resClean.desktopStorage | Where-Object { $_.name -eq 'Cookies' -and $_.exists } | Select-Object -First 1
  if ($resClean.clean -or -not $projItem -or $projItem.projectCount -ne 2 -or -not $credHit -or -not $deskHit) {
    throw "Windows deep cleanup audit failed: $resCleanRaw"
  }

  # v0.6.0: Chromium 96+ Network/Cookies, backups, PowerShell profile var name-only scan (zero leak), browserAdvisory, PAC CLI warn, clock skew, aux domain split
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome 'AppData\Roaming\Claude\Network') -Force
  Set-Content -Path (Join-Path $resHome 'AppData\Roaming\Claude\Network\Cookies') -Value 'net-cookie' -Encoding UTF8
  Set-Content -Path (Join-Path $resHome '.claude.json.backup') -Value '{"userID":"BAK-SECRET"}' -Encoding UTF8
  $null = New-Item -ItemType Directory -Path (Join-Path $resHome 'Documents\PowerShell') -Force
  Set-Content -Path (Join-Path $resHome 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1') -Value '$env:ANTHROPIC_API_KEY = "PS-PROFILE-SECRET-ZERO-LEAK"' -Encoding UTF8
  $oldLocalAppData = $env:LOCALAPPDATA
  try {
    $env:LOCALAPPDATA = Join-Path $resHome 'AppData\Local'
    $null = New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data\Default') -Force
    $null = New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'Programs\AdsPower') -Force
    $v06CleanRaw = (& $patchedScript --cleanup-check --json) -join [Environment]::NewLine
    if ($v06CleanRaw.Contains('PS-PROFILE-SECRET-ZERO-LEAK') -or $v06CleanRaw.Contains('BAK-SECRET')) {
      throw 'Windows v0.6.0 cleanup JSON leaked secret value'
    }
    $v06Clean = $v06CleanRaw | ConvertFrom-Json
    $netCookie = $v06Clean.desktopStorage | Where-Object { $_.name -eq 'Network/Cookies' -and $_.exists } | Select-Object -First 1
    $bakHit = $v06Clean.telemetryAndSessions | Where-Object { $_.kind -eq 'config_backup' -and $_.exists } | Select-Object -First 1
    $psProfHit = $v06Clean.shellProfileVars | Where-Object { $_.name -eq 'ANTHROPIC_API_KEY' -and $_.file -like '*PowerShell_profile.ps1' } | Select-Object -First 1
    if (-not $netCookie -or -not $bakHit -or -not $psProfHit -or ($v06Clean.browserAdvisory.singleProfileBrowsers -notcontains 'Chrome') -or ($v06Clean.browserAdvisory.antiDetectApps -notcontains 'AdsPower')) {
      throw "Windows v0.6.0 cleanup assertions failed: $v06CleanRaw"
    }
  } finally {
    $env:LOCALAPPDATA = $oldLocalAppData
  }
} finally {
  Remove-Item Env:CEC_TEST_HOME -ErrorAction SilentlyContinue
  $env:APPDATA = $oldAppData
  if (Test-Path -LiteralPath $resHome) { Remove-Item -LiteralPath $resHome -Recurse -Force }
}

# v0.6.0: PAC ignored by terminal CLI + UTC clock skew + aux domain split
$env:HTTPS_PROXY = ''
function Get-NetRoute {}
function Get-ItemProperty { [pscustomobject]@{ AutoConfigURL = 'http://127.0.0.1:7890/pac'; ProxyEnable = 0 } }
$pacRep = (& $target --offline --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($pacRep.checks.proxy.code -ne 'pac_ignored_by_cli' -or -not ($pacRep.findings | Where-Object { $_.id -eq 'proxy_pac_ignored_by_cli' -and $_.deduction -eq 10 })) {
  throw 'Windows v0.6.0 PAC CLI warning check failed'
}

$env:HTTPS_PROXY = 'http://127.0.0.1:7890'
$env:NO_PROXY = 'localhost,127.0.0.1'
function Get-ItemProperty {}
$unixEpoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
$global:skewedTs = [int64](([DateTime]::UtcNow - $unixEpoch).TotalSeconds - 360)
function curl.exe {
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') {
    if ($args[-1] -like '*assets-proxy.anthropic.com*') { return '503' }
    return '403'
  }
  if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=73.15.20.10'; 'loc=US'; 'colo=SJC'; "ts=$($global:skewedTs).000"; '__CEC_CODE__:200' }
  else { '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; '__CEC_CODE__:200' }
}
$v06Onl = (& $target --json) -join [Environment]::NewLine | ConvertFrom-Json
if (-not $v06Onl.checks.env.clockSkewWarning -or
    -not ($v06Onl.findings | Where-Object { $_.id -eq 'system_clock_skew' -and $_.deduction -eq 10 }) -or
    -not ($v06Onl.findings | Where-Object { $_.id -eq 'anthropic_aux_domain_issue' -and $_.deduction -eq 10 })) {
  throw 'Windows v0.6.0 clock skew / aux domain split check failed'
}

# P1-3 / P1-4 / P2-1: nested JSON keys ignored, empty dirs do not inflate highRiskCount, cmdkey error marks credentials missing
$hHome = Join-Path ([IO.Path]::GetTempPath()) ('cec-win-harden-' + [guid]::NewGuid().ToString())
$oldAppData2 = $env:APPDATA
try {
  foreach ($rel in @('.claude\telemetry', '.claude\statsig', '.claude\projects', '.claude\session-env', '.claude\backups', 'AppData\Roaming\Claude\Local Storage')) {
    $null = New-Item -ItemType Directory -Path (Join-Path $hHome $rel) -Force
  }
  Set-Content -Path (Join-Path $hHome '.claude\telemetry\Thumbs.db') -Value 'x' -Encoding UTF8
  Set-Content -Path (Join-Path $hHome '.claude.json') -Value '{"projects":{"/a":{"userID":"nested-ignore","oauthAccount":{"x":"y"}}},"anonymousId":"","cachedStatsigGates":{}}' -Encoding UTF8
  Set-Content -Path (Join-Path $hHome '.claude.ai.json') -Value '{"nested":{"userID":"nested-trunc-ignore"},"machineID":"top-trunc-real","tail":{"firstStartTime":"ignore"' -Encoding UTF8
  $env:APPDATA = Join-Path $hHome 'AppData\Roaming'
  $psSrc2 = (Get-Content -LiteralPath $target -Raw).Replace('$HOME', '($env:CEC_TEST_HOME)')
  $env:CEC_TEST_HOME = $hHome
  $patched2 = Join-Path $hHome 'check-harden.ps1'
  Set-Content -LiteralPath $patched2 -Value $psSrc2 -Encoding Ascii

  function cmdkey { $global:LASTEXITCODE = 0; 'Currently stored credentials:' }
  $hRep = (& $patched2 --offline --json) -join [Environment]::NewLine | ConvertFrom-Json
  if (($hRep.checks.residue.claudeJsonTrackingKeys -join ',') -ne 'machineID' -or $hRep.checks.residue.highRiskCount -ne 2 -or -not $hRep.checks.residue.coverage.complete) {
    throw "Windows P1-4/P2-1 nested+empty residue check failed: $($hRep.checks.residue | ConvertTo-Json -Depth 5)"
  }
  Remove-Item -LiteralPath (Join-Path $hHome '.claude.ai.json') -Force
  $hEmpty = (& $patched2 --offline --json) -join [Environment]::NewLine | ConvertFrom-Json
  if ($hEmpty.checks.residue.highRiskCount -ne 0 -or $hEmpty.checks.residue.hasResidue) {
    throw 'Windows P2-1 empty-only dirs must not inflate highRiskCount'
  }
  function cmdkey { $global:LASTEXITCODE = 5; throw 'access denied' }
  $hCredErr = (& $patched2 --cleanup-check --json) -join [Environment]::NewLine | ConvertFrom-Json
  if ($hCredErr.clean -or $hCredErr.coverage.complete -or ($hCredErr.coverage.missing -notcontains 'credentials') -or $null -ne $hCredErr.osCredentials[0].exists) {
    throw 'Windows P1-3 cmdkey failure must report exists=null and credentials missing'
  }
  $hMainErr = (& $patched2 --offline --json) -join [Environment]::NewLine | ConvertFrom-Json
  if ($hMainErr.checks.residue.coverage.complete -or ($hMainErr.coverage.missing -notcontains 'residue')) {
    throw 'Windows P1-3 main report must propagate residue missing'
  }
  # P2-2: proxy mode + listening local gateway must show cap_unverified_proxy_upstream and NEVER claim "--full for full score"
  function cmdkey { $global:LASTEXITCODE = 0; 'Currently stored credentials:' }
  $gwListener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
  $gwListener.Start()
  try {
    $gwPort = ([System.Net.IPEndPoint]$gwListener.LocalEndpoint).Port
    Set-Content -Path (Join-Path $hHome '.claude\settings.json') -Value ("{`"env`":{`"ANTHROPIC_BASE_URL`":`"http://127.0.0.1:$gwPort`"}}") -Encoding UTF8
    $env:HTTPS_PROXY = 'http://127.0.0.1:7890'
    $env:NO_PROXY = 'localhost,127.0.0.1'
    function Get-ItemProperty {}
    function curl.exe {
      $global:LASTEXITCODE = 0
      if ($args -contains '-I') { return '403' }
      if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=73.15.20.10'; 'loc=US'; 'colo=SJC'; '__CEC_CODE__:200' }
      else { '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; '__CEC_CODE__:200' }
    }
    $gwCardEn = (& $patched2 --en --no-color 6>&1) -join [Environment]::NewLine
    if ($gwCardEn.Contains('for full score') -or -not $gwCardEn.Contains('cannot verify gateway upstream')) {
      throw "Windows P2-2 proxy+local gw hint check failed:`n$gwCardEn"
    }
  } finally {
    $gwListener.Stop()
  }
} finally {
  Remove-Item Env:CEC_TEST_HOME -ErrorAction SilentlyContinue
  $env:APPDATA = $oldAppData2
  if (Test-Path -LiteralPath $hHome) { Remove-Item -LiteralPath $hHome -Recurse -Force }
}
