<#
.SYNOPSIS
  Read-only quick launcher for claude-env-check (Windows PowerShell).
  Runs the full Node 20+ CLI via npx if available, or performs a minimal read-only fallback check.
#>
[CmdletBinding()]
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs
)

$ErrorActionPreference = 'Stop'

if (Get-Command node -ErrorAction SilentlyContinue) {
  $nodeVer = & node -p "process.versions.node.split('.')[0]" 2>$null
  if ([int]$nodeVer -ge 20 -and (Get-Command npx -ErrorAction SilentlyContinue)) {
    & npx -y github:rongyishuaige7/claude-env-check @CliArgs
    exit $LASTEXITCODE
  }
}

Write-Host "== claude-env-check (fallback read-only quick check) =="
Write-Host "Note: Install Node.js 20+ for full proxy-split, ASN, DNS & report card checks.`n"

Write-Host "[1/3] Windows System Proxy (HKCU Internet Settings)"
try {
  $reg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
  Write-Host ("  ProxyEnable={0} ProxyServer={1}" -f $reg.ProxyEnable, $reg.ProxyServer)
} catch {
  Write-Host "  Unable to read registry proxy settings."
}

Write-Host "`n[2/3] PowerShell Proxy Env (redacted)"
foreach ($v in @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY')) {
  $val = [Environment]::GetEnvironmentVariable($v)
  if ($val) {
    $safe = $val -replace '(://)?[^/@]+@', '$1***@'
    Write-Host "  $v=$safe"
  }
}

Write-Host "`n[3/3] Active Egress Probe"
try {
  $res = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 5
  Write-Host ("  IP={0} Country={1} Org={2}" -f $res.ip, $res.country, $res.org)
} catch {
  Write-Host "  Egress probe failed."
}
