$root = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path $root "logs"
$pidFile = Join-Path $logDir "monitor.pid"
$statusFile = Join-Path $logDir "status.json"
$supervisorStop = Join-Path $logDir "supervisor.stop"
$taskName = "ChatGPT Desktop Bridge Supervisor"

function Test-PidAlive {
  param($Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  $value = (Get-Content -Raw -LiteralPath $Path).Trim()
  if (-not $value) { return $false }
  return [bool](Get-Process -Id ([int]$value) -ErrorAction SilentlyContinue)
}

$monitorRunning = Test-PidAlive $pidFile
$clawdRunning = @(Get-Process -Name 'Clawd on Desk' -ErrorAction SilentlyContinue).Count -gt 0

$taskInstalled = $false
cmd.exe /c "schtasks /Query /TN `"$taskName`" >nul 2>&1"
$taskInstalled = ($LASTEXITCODE -eq 0)

$runValue = $null
try { $runValue = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'com.clawd.on-desk' -ErrorAction SilentlyContinue).'com.clawd.on-desk' } catch {}

Write-Output "== ChatGPT Desktop Bridge =="
Write-Output ("Clawd:        " + $(if ($clawdRunning) { "running" } else { "not running" }))
Write-Output ("monitor:      " + $(if ($monitorRunning) { "running (PID $(Get-Content $pidFile))" } else { "not running" }))
Write-Output ("supervisor:   " + $(if ($taskInstalled) { "scheduled task active (every 1 min)" } else { "scheduled task NOT installed" }))
Write-Output ("manual stop:  " + $(if (Test-Path $supervisorStop) { "pending" } else { "no" }))
Write-Output ("login entry:  " + $(if ($runValue) { $runValue } else { "(none)" }))
Write-Output ""
if ($monitorRunning -and (Test-Path -LiteralPath $statusFile)) {
  Get-Content -Raw -LiteralPath $statusFile
} else {
  Write-Output "No status.json (monitor not running or has not snapshotted yet)."
}
