# Run only in the disposable CI shell. No external calls or registry changes.
$ErrorActionPreference = 'Stop'
$env:HTTPS_PROXY = 'socks5://127.0.0.1:7891'
$env:ALL_PROXY = ''
$env:HTTP_PROXY = ''
$env:NO_PROXY = '*'
$env:CLAUDE_ENV_CHECK_ARGS = ''
$global:requests = 0
$global:badArgs = $false
function curl.exe {
  $global:requests++
  if ($args[0] -ne '-q' -or $args -notcontains 'no-bypass.invalid' -or $args -notcontains 'socks5h://127.0.0.1:7891') {
    $global:badArgs = $true
  }
  $global:LASTEXITCODE = 0
  if ($args -contains '-I') { return '403' }
  if ($args[-1] -like '*/cdn-cgi/trace') {
    'ip=192.0.2.1'
    'loc=US'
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
