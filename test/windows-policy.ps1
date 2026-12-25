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
if ($local.coverage.complete -or $before -ne $global:requests) { throw 'Offline probe attempted' }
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

# Active TUN route without explicit proxy: default mode probes active exit & reachability via TUN
function Get-NetRoute { [pscustomobject]@{ InterfaceAlias = 'Clash'; DestinationPrefix = '0.0.0.0/0' } }
function curl.exe {
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return '403' }
  if ($args[-1] -like '*/cdn-cgi/trace*') { 'ip=73.15.20.10'; 'loc=US'; 'colo=SJC'; '__CEC_CODE__:200' }
  else { '{"success":true,"ip":"73.15.20.10","country_code":"US","connection":{"asn":7922,"org":"Comcast"}}'; '__CEC_CODE__:200' }
}
$tunReport = (& $target --json) -join [Environment]::NewLine | ConvertFrom-Json
if ($tunReport.checks.egress.activeSource -ne 'tun_proxy' -or $tunReport.checks.egress.active.evidence -ne 'verified' -or
    $tunReport.checks.proxy.status -ne 'pass' -or $tunReport.checks.ipv6.code -ne 'unverified' -or $tunReport.score -ne 100) {
  throw 'Windows TUN default probe check failed'
}
