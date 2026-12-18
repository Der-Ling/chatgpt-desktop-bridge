$ErrorActionPreference = "Stop"
$logs = Join-Path (Split-Path -Parent $PSScriptRoot) "logs"
$null = [IO.Directory]::CreateDirectory($logs)
$pidFile = Join-Path $logs "monitor.pid"
$stopFile = Join-Path $logs "monitor.stop"
[IO.File]::WriteAllText((Join-Path $logs "supervisor.stop"), "")
# A stale PID may belong to an unrelated application. Request cooperative exit only.
if (Test-Path -LiteralPath $pidFile) {
  [IO.File]::WriteAllText($stopFile, "")
  for ($i = 0; $i -lt 75; $i++) {
    if (!(Test-Path -LiteralPath $pidFile)) { break }
    $value = [IO.File]::ReadAllText($pidFile).Trim()
    if ($value -match '^[1-9]\d*$' -and !(Get-Process -Id ([int]$value) -ErrorAction SilentlyContinue)) {
      Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
      break
    }
    Start-Sleep -Milliseconds 200
  }
  if (Test-Path -LiteralPath $pidFile) {
    throw "Exit unconfirmed. Stop markers retained. Check status and logs before uninstalling."
  }
}
Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
Write-Output "Manual stop set. Use start-monitor.ps1 to resume."
