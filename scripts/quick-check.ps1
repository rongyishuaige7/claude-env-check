<#
.SYNOPSIS
  Wrapper kept for backward compatibility: delegates to standalone check.ps1.
#>
$ErrorActionPreference = 'Stop'
$rootScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'check.ps1'
if (Test-Path $rootScript) {
  & $rootScript @args
  exit $LASTEXITCODE
}
$env:CLAUDE_ENV_CHECK_ARGS = ($args -join ' ')
Invoke-RestMethod -Uri 'https://raw.githubusercontent.com/rongyishuaige7/claude-env-check/main/check.ps1' | Invoke-Expression
