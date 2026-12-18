# ChatGPT Desktop Bridge supervisor (transient, single pass).
#
# Replaces the former persistent watchdog. It is meant to be invoked:
#   - by the per-user scheduled task every minute (native crash/lifecycle recovery)
#   - by the combined Clawd+launcher at login
#   - manually by start-monitor.ps1
#
# Each invocation is short-lived and idempotent, so there is no resident
# supervisor process and no duplicate monitor instances.
[CmdletBinding()]
param(
  [switch]$Simulate,
  [string]$Root = "",
  [string]$ClawdProcessName = "Clawd on Desk",
  [int]$GraceSeconds = 0
)

$ErrorActionPreference = "Continue"
if (-not $Root) { $Root = $PSScriptRoot }
$logs = Join-Path $Root "logs"
New-Item -ItemType Directory -Force -Path $logs | Out-Null

$configPath = Join-Path $Root "config.json"
$monitorScript = Join-Path $Root "monitor.ps1"
$monitorPidFile = Join-Path $logs "monitor.pid"
$monitorStop = Join-Path $logs "monitor.stop"
$supervisorStop = Join-Path $logs "supervisor.stop"
$stateFile = Join-Path $logs "supervisor.state"
$heartbeat = Join-Path $logs "heartbeat"
$fakeClawdPid = Join-Path $logs "fake-clawd.pid"
$runtimePath = Join-Path $env:USERPROFILE ".clawd\runtime.json"
$logPath = Join-Path $logs "supervisor.log"

$grace = 15
$stale = 30
$backoffMin = 2
$backoffMax = 300
try {
  $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $configPath | ConvertFrom-Json
  if ($cfg.supervisor.graceSeconds) { $grace = [int]$cfg.supervisor.graceSeconds }
  if ($cfg.supervisor.staleSeconds) { $stale = [double]$cfg.supervisor.staleSeconds }
  if ($cfg.supervisor.backoffMinSeconds) { $backoffMin = [double]$cfg.supervisor.backoffMinSeconds }
  if ($cfg.supervisor.backoffMaxSeconds) { $backoffMax = [double]$cfg.supervisor.backoffMaxSeconds }
} catch {}
if ($GraceSeconds -gt 0) { $grace = $GraceSeconds }

function Write-SupLog { param([string]$m); try { Add-Content -LiteralPath $logPath -Value ("[{0}] {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.fff"), $m) -Encoding UTF8 } catch {} }
function Get-Epoch { return [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0) }
function Test-ProcAlive { param($PidValue); if (-not $PidValue) { return $false }; try { return [bool](Get-Process -Id ([int]$PidValue) -ErrorAction SilentlyContinue) } catch { return $false } }

function Test-ClawdRunning {
  if ($Simulate) {
    if (Test-Path -LiteralPath $fakeClawdPid) {
      $p = (Get-Content -Raw -ErrorAction SilentlyContinue -LiteralPath $fakeClawdPid).Trim()
      if ($p -and (Test-ProcAlive $p)) { return $true }
    }
    return $false
  }
  $owner = $null
  try {
    if (Test-Path -LiteralPath $runtimePath) {
      $rt = Get-Content -Raw -Encoding UTF8 -LiteralPath $runtimePath | ConvertFrom-Json
      if ($rt.ownerPid) { $owner = [int]$rt.ownerPid }
    }
  } catch {}
  if ($owner) {
    try {
      $proc = Get-Process -Id $owner -ErrorAction SilentlyContinue
      if ($proc -and $proc.ProcessName -eq $ClawdProcessName) { return $true }
    } catch {}
  }
  try {
    if (@(Get-Process -Name $ClawdProcessName -ErrorAction SilentlyContinue).Count -gt 0) { return $true }
  } catch {}
  return $false
}

function Get-MonitorState {
  if (-not (Test-Path -LiteralPath $monitorPidFile)) { return @{ alive = $false; pid = "" } }
  $p = (Get-Content -Raw -ErrorAction SilentlyContinue -LiteralPath $monitorPidFile).Trim()
  if (-not $p) { return @{ alive = $false; pid = "" } }
  return @{ alive = Test-ProcAlive $p; pid = $p }
}

function Start-Monitor {
  Remove-Item -LiteralPath $monitorPidFile -Force -ErrorAction SilentlyContinue
  $ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
  Start-Process -FilePath $ps -ArgumentList @("-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", ('"' + $monitorScript + '"')) -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
  Write-SupLog "started-monitor"
}

function Stop-VerifiedMonitor([int]$ProcessId) {
  # A PID file can outlive its process. Pin a handle before verifying the command.
  try {
    $target = Get-Process -Id $ProcessId -ErrorAction Stop
    if (!$target -or $target.ProcessName -ne 'powershell' -or !$target.Handle) { return $false }
    $row = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction Stop
    $pattern = '\s-File\s+(?:"' + [regex]::Escape($monitorScript) + '"|' + [regex]::Escape($monitorScript) + ')\s*$'
    if (!$row -or $row.CommandLine -notmatch $pattern -or $target.HasExited) { return $false }
    Stop-Process -InputObject $target -Force -ErrorAction Stop
    return $true
  } catch { return $false }
}

function Stop-Monitor {
  if (-not (Test-Path -LiteralPath $monitorPidFile)) { return }
  $p = (Get-Content -Raw -ErrorAction SilentlyContinue -LiteralPath $monitorPidFile).Trim()
  if ($p -and (Test-ProcAlive $p)) {
    New-Item -ItemType File -Force -Path $monitorStop | Out-Null
    for ($i = 0; $i -lt 20; $i++) { Start-Sleep -Milliseconds 200; if (-not (Test-ProcAlive $p)) { break } }
    if ((Test-ProcAlive $p) -and !(Stop-VerifiedMonitor $p)) {
      Write-SupLog "stop declined; monitor ownership unverified or stop failed"
      return
    }
    Remove-Item -LiteralPath $monitorStop -Force -ErrorAction SilentlyContinue
  }
  Remove-Item -LiteralPath $monitorPidFile -Force -ErrorAction SilentlyContinue
  Write-SupLog "stopped-monitor"
}

$state = @{ clawdRunningAt = $null; clawdExitAt = $null; lastStartAttemptAt = 0.0; backoff = 0.0 }
try {
  if (Test-Path -LiteralPath $stateFile) {
    $loaded = Get-Content -Raw -Encoding UTF8 -LiteralPath $stateFile | ConvertFrom-Json
    if ($loaded.clawdExitAt) { $state.clawdExitAt = [double]$loaded.clawdExitAt }
    if ($loaded.clawdRunningAt) { $state.clawdRunningAt = [double]$loaded.clawdRunningAt }
    if ($loaded.lastStartAttemptAt) { $state.lastStartAttemptAt = [double]$loaded.lastStartAttemptAt }
    if ($loaded.backoff) { $state.backoff = [double]$loaded.backoff }
  }
} catch {}
function Save-State {
  try { ($state | ConvertTo-Json -Compress) | Set-Content -LiteralPath $stateFile -Encoding UTF8 } catch {}
}

if (Test-Path -LiteralPath $supervisorStop) {
  Write-SupLog "supervisor-stop-marker present; no action"
  return
}

$clawdRunning = Test-ClawdRunning
$mon = Get-MonitorState

if ($clawdRunning) {
  $state.clawdExitAt = $null
  if (-not $state.clawdRunningAt) { $state.clawdRunningAt = Get-Epoch }
  if (-not $mon.alive) {
    $now = Get-Epoch
    if (($now - $state.lastStartAttemptAt) -ge $state.backoff) {
      Start-Monitor
      $state.lastStartAttemptAt = $now
      $state.backoff = if ($state.backoff -eq 0.0) { $backoffMin } else { [Math]::Min($state.backoff * 2, $backoffMax) }
    }
  } else {
    $hbAge = 0.0
    if (Test-Path -LiteralPath $heartbeat) { $hbAge = ((Get-Date) - (Get-Item -LiteralPath $heartbeat).LastWriteTime).TotalSeconds }
    if ($hbAge -gt ($stale * 2)) {
      Write-SupLog ("monitor-hung heartbeat-age={0}s pid={1}; restarting" -f $hbAge, $mon.pid)
      if (!(Stop-VerifiedMonitor $mon.pid)) {
        Write-SupLog "restart declined; monitor ownership unverified or stop failed"
        return
      }
      Remove-Item -LiteralPath $monitorPidFile -Force -ErrorAction SilentlyContinue
      $state.lastStartAttemptAt = 0.0
      $state.backoff = 0.0
    } elseif ($state.backoff -gt $backoffMin) {
      $state.backoff = $backoffMin
    }
  }
} else {
  $state.clawdRunningAt = $null
  if ($mon.alive) {
    $now = Get-Epoch
    if (-not $state.clawdExitAt) {
      $state.clawdExitAt = $now
      Write-SupLog "clawd-exited grace-start"
    } elseif (($now - $state.clawdExitAt) -ge $grace) {
      Write-SupLog "clawd-exited grace-elapsed stopping-monitor"
      Stop-Monitor
      $state.clawdExitAt = $null
    }
  } else {
    $state.clawdExitAt = $null
    if (Test-Path -LiteralPath $monitorPidFile) { Remove-Item -LiteralPath $monitorPidFile -Force -ErrorAction SilentlyContinue }
  }
}

Save-State
