$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$work=(Get-Location).ProviderPath
if ($env:BRIDGE_FIXTURE -ne $work -or $env:USERPROFILE -ne $work -or
    (Split-Path $work -Leaf) -notmatch '^_run-[A-Za-z0-9]+$') { throw 'Missing isolated workspace' }
$observed=@{}
function Load-FixtureScript($file) {
    $text=[IO.File]::ReadAllText("$work\$file")
    $text=$text.Replace('Get-Process ','Read-FakeProcess ').
        Replace('Start-Process ','Start-FakeProcess ').
        Replace('Stop-Process ','Stop-FakeProcess ').
        Replace('Start-Sleep ','Wait-Fake ').
        Replace('Get-CimInstance ','Read-FakeCommand ').
        Replace('Get-Item -LiteralPath $runKey','Read-FakeKey').
        Replace('Get-ScheduledTask ','Read-FakeTask ').
        Replace('New-ScheduledTaskAction ','New-FakeAction ').
        Replace('New-ScheduledTaskTrigger ','New-FakeTrigger ').
        Replace('New-ScheduledTaskSettingsSet ','New-FakeSettings ').
        Replace('Unregister-ScheduledTask ','Remove-FakeTask ').
        Replace('Register-ScheduledTask ','Add-FakeTask ').
        Replace('& node.exe ','Test-FakeConfig ').
        Replace('[Environment]::GetFolderPath("Startup")','$startupDir').
        Replace('$PSScriptRoot','$testScripts').
        Replace('Get-ItemProperty ','Read-FakeValue ').
        Replace('Set-ItemProperty ','Set-FakeValue ').
        Replace('Remove-ItemProperty ','Remove-FakeValue ').
        Replace('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','fixture-login').
        Replace('return [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0)', 'return $script:instant')
    if ($text -match '(?:Start|Stop|Get)-Process|Start-Sleep|cmd\.exe|ScheduledTask|CimInstance|node\.exe|HKCU:|GetFolderPath|ItemProperty|DateTimeOffset|&\s+.*schtasks') {
        throw "Unexpected OS dependency in $file"
    }
    [scriptblock]::Create($text)
}
function Read-FakeProcess {
    param($Id,$Name,$ErrorAction)
    if ($script:live.ContainsKey([int]$Id)) { [pscustomobject]@{Id=$Id; ProcessName=$script:live[[int]$Id];Handle=1;HasExited=$false} }
}
function Read-FakeCommand {
    $folder=if ($script:foreign) {'wrong-folder'} else {$sim}
    @{CommandLine='powershell.exe -NoProfile -File "'+$folder+'\monitor.ps1"'}
}
function Start-FakeProcess {
    param($FilePath,$ArgumentList,$WorkingDirectory,$WindowStyle)
    $script:starts++
    $script:lastLaunch=@{hidden=$WindowStyle -eq 'Hidden';file=$ArgumentList[-1] -eq ('"'+$sim+'\monitor.ps1"');cwd=$WorkingDirectory -eq $sim}
}
function Stop-FakeProcess {
    param($InputObject,[switch]$Force,$ErrorAction)
    $Id=$InputObject.Id
    $script:kills += [int]$Id
    $script:live.Remove([int]$Id)
}
function Wait-Fake {
    param($Milliseconds)
    if ($script:cooperate -and (Test-Path -LiteralPath "$logsDir\monitor.stop")) { $script:live.Remove(42) }
}
$supervisor=Load-FixtureScript 'supervisor.ps1'
function Reset-Fixture($name) {
    $script:sim="$work\$name"
    $script:logsDir="$sim\logs"
    $null=[IO.Directory]::CreateDirectory($logsDir)
    [IO.File]::Copy("$work\config.example.json","$sim\config.json")
    [IO.File]::WriteAllText("$logsDir\fake-clawd.pid",'41')
    $script:live=@{41='FakeClawd'}
    $script:instant=1000.0
    $script:starts=0
    $script:kills=@()
    $script:cooperate=$false
}
function Set-Monitor([string]$name='monitor',[int]$age=1) {
    $script:live[42]=if ($name -eq 'monitor') {'powershell'} else {$name}
    [IO.File]::WriteAllText("$logsDir\monitor.pid",'42')
    if ($age -ge 0) {
        [IO.File]::WriteAllText("$logsDir\heartbeat",'1')
        [IO.File]::SetLastWriteTime("$logsDir\heartbeat",(Get-Date).AddSeconds(-$age))
    }
}
function Step-Supervisor([int]$seconds=0) {
    $script:instant+=$seconds
    & $supervisor -Simulate -Root $sim
}
function Read-State { Get-Content -Raw -Encoding UTF8 -LiteralPath "$logsDir\supervisor.state" | ConvertFrom-Json }

Reset-Fixture 'start'
Step-Supervisor
$observed.launch=$lastLaunch
Step-Supervisor 1
$observed.beforeBackoff=$starts
Step-Supervisor 1
$observed.afterBackoff=$starts
$observed.backoff=(Read-State).backoff
for($n=0;$n -lt 9;$n++){Step-Supervisor 301}
$observed.cap=(Read-State).backoff
Set-Monitor
$before=$starts
Step-Supervisor
$observed.noDuplicate=($starts -eq $before -and !$kills.Count)
$observed.reset=(Read-State).backoff
$live.Remove(42)
Step-Supervisor 3
$observed.restart=($starts -eq ($before+1))
Reset-Fixture 'manual'
[IO.File]::WriteAllText("$logsDir\supervisor.stop",'')
Step-Supervisor
Step-Supervisor 120
$observed.manualStarts=$starts
Reset-Fixture 'grace'
Set-Monitor
$live.Remove(41)
Step-Supervisor
Step-Supervisor 14
$observed.graceAlive=$live.ContainsKey(42)
$live[41]='FakeClawd'
Step-Supervisor 10
$observed.cancelled=($live.ContainsKey(42) -and $null -eq (Read-State).clawdExitAt)
$live.Remove(41)
$cooperate=$true
Step-Supervisor
Step-Supervisor 15
$observed.cleanExit=(!$live.ContainsKey(42) -and !$kills.Count -and !(Test-Path "$logsDir\monitor.pid"))
Reset-Fixture 'hung'
Set-Monitor 'monitor' 90
Step-Supervisor
$observed.stale=@{killed=$kills;starts=$starts}
Step-Supervisor 60
$observed.recovered=$starts
Reset-Fixture 'missing'
Set-Monitor 'monitor' -1
Step-Supervisor
Step-Supervisor 600
$observed.missing=@{alive=$live.ContainsKey(42);starts=$starts;killed=$kills}
Reset-Fixture 'reused'
Set-Monitor 'unrelated' 90
Step-Supervisor
$observed.reused=$kills


Reset-Fixture 'foreign-shell'
Set-Monitor 'monitor' 90
$script:foreign=$true
Step-Supervisor
$observed.foreignShell=$kills
$stop=Load-FixtureScript 'scripts\stop-monitor.ps1'
$script:testScripts="$sim\scripts"
$refused=$false
try { $null=& $stop } catch { $refused=$_.Exception.Message -like 'Exit unconfirmed*' }
$observed.stopGuard=($refused -and !$kills.Count -and (Test-Path "$logsDir\supervisor.stop"))
$live.Remove(42)
$null=& $stop
$observed.staleCleanup=!(Test-Path "$logsDir\monitor.pid")

function Read-FakeKey {
    $key=New-Object PSObject
    $key | Add-Member ScriptMethod GetValueNames {if ($null -ne $script:runEntry) {'com.clawd.on-desk'}}
    $key | Add-Member ScriptMethod GetValueKind {'String'}
    $key | Add-Member ScriptMethod GetValue {$script:runEntry}
    $key
}
function Set-FakeValue { param($Path,$Name,$Value); if($script:failSet){throw 'registry failure'}; $script:runEntry=$Value }
function Remove-FakeValue { $script:runEntry=$null }
function Read-FakeTask { $script:task }
function New-FakeAction { param($Execute,$Argument); @{Execute=$Execute;Arguments=$Argument} }
function New-FakeTrigger { param([switch]$Once,$At,$RepetitionInterval); $RepetitionInterval.TotalMinutes }
function New-FakeSettings { param([switch]$AllowStartIfOnBatteries,[switch]$DontStopIfGoingOnBatteries) }
function Add-FakeTask {
    param($TaskPath,$TaskName,$Action,$Trigger,$Settings)
    if ($script:failCreate) { throw 'task failure' }
    $script:task=@{TaskName=$TaskName;Actions=$Action;minutes=$Trigger}
}
function Remove-FakeTask {
    if ($script:failDelete) { throw 'delete failure' }
    $script:task=$null
}
function Test-FakeConfig { $global:LASTEXITCODE=0 }
$install=Load-FixtureScript 'scripts\install-startup.ps1'
$uninstall={ & $install -Uninstall }
function Reset-Install($name,$value) {
    $script:testScripts="$work\$name\scripts"
    $null=[IO.Directory]::CreateDirectory($testScripts)
    foreach ($item in 'clawd-with-bridge-launch.vbs','supervisor-launch.vbs','supervisor.ps1','clawd-with-bridge.ps1','monitor.ps1') {
      [IO.File]::WriteAllText("$work\$name\$item",'')
    }
    $script:runEntry=$value
    $script:task=$null
    $script:failSet=$script:failDelete=$script:failCreate=$false
}
Reset-Install 'normal folder' 'original'
$null=& $install
$observed.installed=@{minutes=$task.minutes;login=$runEntry;command=$task.Actions.Arguments}
$null=& $install
$null=& $uninstall
$null=& $uninstall
$observed.restored=@{task=[bool]$task;login=$runEntry}
$runEntry='updated'
$null=& $install
$null=& $uninstall
$observed.updated=$runEntry
Reset-Install 'empty' $null
$null=& $install
$null=& $uninstall
$observed.emptyLogin=$runEntry
Reset-Install 'failed' 'original'
$failCreate=$true
try { $null=& $install } catch { $observed.failed=@{task=[bool]$task;login=$runEntry;message=$_.Exception.Message} }
$failCreate=$false
$failSet=$true
try { $null=& $install } catch { $observed.rollback=(!$task -and $runEntry -eq 'original' -and $_.Exception.Message -eq 'registry failure') }
$failSet=$false
$null=& $install
$failDelete=$true
try { $null=& $uninstall } catch { $observed.deleteFail=($null -ne $task -and $runEntry -like '*wscript*' -and $_.Exception.Message -eq 'delete failure') }
$failDelete=$false
$runEntry='changed by user'
$null=& $uninstall -WarningAction SilentlyContinue
$observed.external=$runEntry
Reset-Install 'foreign' 'original'
$null=& $install
$task.Actions.Arguments='other'
try { $null=& $uninstall } catch { $observed.conflict=($task.Actions.Arguments -eq 'other' -and $_.Exception.Message -like 'Task belongs*') }
[IO.File]::WriteAllText("$work\lifecycle.json",($observed | ConvertTo-Json -Compress -Depth 6))
