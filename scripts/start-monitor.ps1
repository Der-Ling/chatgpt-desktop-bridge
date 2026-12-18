param(
  [switch]$Quiet
)

$ErrorActionPreference = "Stop"
& node.exe (Join-Path $PSScriptRoot 'configure.cjs') --check
if ($LASTEXITCODE -ne 0) { throw "Configuration check failed" }
$root = Split-Path -Parent $PSScriptRoot
$logs = Join-Path $root "logs"
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$supervisor = Join-Path $root "supervisor.ps1"
$supervisorStop = Join-Path $logs "supervisor.stop"
$pidFile = Join-Path $logs "monitor.pid"

function Test-ClawdRunning {
  $owner = $null
  $runtimePath = Join-Path $env:USERPROFILE ".clawd\runtime.json"
  try {
    if (Test-Path -LiteralPath $runtimePath) {
      $rt = Get-Content -Raw -Encoding UTF8 -LiteralPath $runtimePath | ConvertFrom-Json
      if ($rt.ownerPid) { $owner = [int]$rt.ownerPid }
    }
  } catch {}
  if ($owner) {
    try { $p = Get-Process -Id $owner -ErrorAction SilentlyContinue; if ($p -and $p.ProcessName -eq 'Clawd on Desk') { return $true } } catch {}
  }
  try { return @(Get-Process -Name 'Clawd on Desk' -ErrorAction SilentlyContinue).Count -gt 0 } catch { return $false }
}

# Clear any manual-stop marker so the supervisor may start the monitor.
Remove-Item -LiteralPath $supervisorStop -Force -ErrorAction SilentlyContinue

# Run one supervisor pass.
& $supervisor

for ($i = 0; $i -lt 20; $i++) {
  Start-Sleep -Milliseconds 200
  if (Test-Path -LiteralPath $pidFile) {
    $m = (Get-Content -Raw -LiteralPath $pidFile).Trim()
    if ($m -and (Get-Process -Id ([int]$m) -ErrorAction SilentlyContinue)) {
      if (-not $Quiet) { Write-Output "ChatGPT Desktop Bridge started (monitor PID $m)." }
      exit 0
    }
  }
}

if (Test-ClawdRunning) {
  if (-not $Quiet) { Write-Output "Clawd is running but the monitor did not start; see $logs\supervisor.log and $logs\monitor.log" }
  exit 1
} else {
  if (-not $Quiet) { Write-Output "Clawd is not running. Start Clawd and run this script again." }
  exit 1
}
