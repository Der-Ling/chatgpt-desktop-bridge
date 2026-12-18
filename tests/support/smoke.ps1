# One unmodified -Simulate pass. The only child is a finite file-writing stub.
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$work=(Get-Location).ProviderPath
if ($env:BRIDGE_FIXTURE -ne $work -or $env:USERPROFILE -ne $work -or
    (Split-Path $work -Leaf) -notmatch '^_run-[A-Za-z0-9]+$') { throw 'Missing isolated workspace' }
$sim=Join-Path $work 'smoke with spaces'
if (Test-Path -LiteralPath $sim) { throw 'Expected a new smoke directory' }
$null=New-Item -ItemType Directory -Path "$sim\logs"
[IO.File]::Copy("$work\supervisor.ps1","$sim\supervisor.ps1")
[IO.File]::Copy("$work\config.example.json","$sim\config.json")
[IO.File]::WriteAllText("$sim\logs\fake-clawd.pid",[string]$PID)
$stub=@'
$ErrorActionPreference='Stop'
if ($PSScriptRoot -ne (Join-Path $env:BRIDGE_FIXTURE 'smoke with spaces')) { throw 'Unexpected stub path' }
[IO.File]::WriteAllText("$PSScriptRoot\logs\monitor.pid",[string]$PID)
[IO.File]::WriteAllText("$PSScriptRoot\logs\heartbeat",'stub')
for($n=0;$n -lt 100;$n++){
    if (Test-Path -LiteralPath "$PSScriptRoot\logs\done") { break }
    Start-Sleep -Milliseconds 100
}
'@
[IO.File]::WriteAllText("$sim\monitor.ps1",$stub)
& "$sim\supervisor.ps1" -Root $sim -Simulate
for($n=0;$n -lt 100;$n++){
    if (Test-Path -LiteralPath "$sim\logs\heartbeat") { break }
    Start-Sleep -Milliseconds 100
}
try {
    if ([IO.File]::ReadAllText("$sim\logs\heartbeat") -ne 'stub') {throw 'Missing stub heartbeat'}
    $childId=[int][IO.File]::ReadAllText("$sim\logs\monitor.pid")
    if ($childId -eq $PID -or $childId -le 0) {throw 'Missing child PID'}
    $proc=Get-Process -Id $childId -ErrorAction Stop
} finally {
    [IO.File]::WriteAllText("$sim\logs\done",'')
}
if (!$proc.WaitForExit(15000)) { throw 'Stub did not exit' }
[IO.File]::WriteAllText("$work\smoke.txt",'child-exited')
