# Combined launcher: start Clawd (if not already running) and then the Desktop
# Bridge supervisor. This is the single login entry replacing both the old
# bridge-only Startup shortcut and Clawd's own autostart value.
[CmdletBinding()]
param()

$ErrorActionPreference = "Continue"
$root = $PSScriptRoot
$configPath = Join-Path $root "config.json"
$supervisor = Join-Path $root "supervisor.ps1"

function Test-ClawdProcess {
  try { return @(Get-Process -Name 'Clawd on Desk' -ErrorAction SilentlyContinue).Count -gt 0 } catch { return $false }
}

$clawdPath = $null
try {
  if (Test-Path -LiteralPath $configPath) {
    $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $configPath | ConvertFrom-Json
    if ($cfg.clawdPath) { $clawdPath = [string]$cfg.clawdPath }
  }
} catch {}
if (-not $clawdPath) {
  try {
    $runValue = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'com.clawd.on-desk' -ErrorAction Stop).'com.clawd.on-desk'
    if ($runValue) { $clawdPath = $runValue.Trim('"') }
  } catch {}
}

if ($clawdPath -and (Test-Path -LiteralPath $clawdPath)) {
  if (-not (Test-ClawdProcess)) {
    Start-Process -FilePath $clawdPath | Out-Null
    Start-Sleep -Seconds 2
  }
}

# Run one supervisor pass so the bridge attaches immediately (the scheduled
# task remains the long-term crash/lifecycle safety net).
if (Test-Path -LiteralPath $supervisor) {
  $ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
  Start-Process -FilePath $ps -ArgumentList @("-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", ('"' + $supervisor + '"')) -WorkingDirectory $root -WindowStyle Hidden | Out-Null
}
