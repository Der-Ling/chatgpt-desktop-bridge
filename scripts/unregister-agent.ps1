$ErrorActionPreference = "Stop"
$running = Get-Process -Name "Clawd on Desk" -ErrorAction SilentlyContinue
if ($running) {
  throw "Close Clawd on Desk completely (tray Exit) before unregistering the custom agent, then run this script again. Running PIDs: $($running.Id -join ', ')"
}
$node = Get-Command node.exe -ErrorAction SilentlyContinue
if (-not $node) { $node = Get-Command node -ErrorAction SilentlyContinue }
if (-not $node) { throw "Node.js was not found on PATH" }
& $node.Source (Join-Path $PSScriptRoot "unregister-agent.cjs")
exit $LASTEXITCODE
