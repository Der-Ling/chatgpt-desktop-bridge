[CmdletBinding()]
param([switch]$Uninstall)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$name = 'com.clawd.on-desk'
$taskName = "ChatGPT Desktop Bridge Supervisor"
$login = 'wscript.exe "' + (Join-Path $root 'clawd-with-bridge-launch.vbs') + '"'
$argument = '"' + (Join-Path $root 'supervisor-launch.vbs') + '"'
$dir = Join-Path $root 'backup'
$backup = Join-Path $dir 'clawd-run-original.json'

# Distinguish a missing value from a read failure. Do not expand or coerce other types.
$key = Get-Item -LiteralPath $runKey
$original = $null
if ($key.GetValueNames() -contains $name) {
  if ($key.GetValueKind($name) -ne 'String') { throw "Unsupported Run value type" }
  $original = $key.GetValue($name)
}
$task = Get-ScheduledTask -TaskPath '\' | Where-Object { $_.TaskName -eq $taskName }
if ($task -and (@($task.Actions).Count -ne 1 -or $task.Actions.Execute -ne 'wscript.exe' -or
    $task.Actions.Arguments -ne $argument)) { throw "Task belongs to a different installation" }

$hasBackup = Test-Path -LiteralPath $backup
if ($hasBackup) {
  $saved = Get-Content -LiteralPath $backup -Raw -Encoding UTF8 | ConvertFrom-Json
  if ($saved -isnot [pscustomobject] -or $saved.PSObject.Properties.Name -notcontains 'value' -or
      ($null -ne $saved.value -and $saved.value -isnot [string]) -or
      $saved.value -eq $login -or ($saved.owner -and $saved.owner -ne $login)) {
    throw "Invalid or foreign Run backup"
  }
}
if ($original -eq $login -and !$hasBackup) { throw "Cannot recover original Run entry without a backup" }

if ($Uninstall) {
  if ($task) { Unregister-ScheduledTask -TaskPath '\' -TaskName $taskName -Confirm:$false }
  if ($original -eq $login) {
    if ($null -eq $saved.value) { Remove-ItemProperty -Path $runKey -Name $name }
    else { Set-ItemProperty -Path $runKey -Name $name -Value $saved.value }
  } elseif ($hasBackup) { Write-Warning "Login value changed independently; preserved." }
  if ($hasBackup) {
    Rename-Item -LiteralPath $backup -NewName ("clawd-run-restored-" + [Guid]::NewGuid() + ".json")
  }
  Write-Output "Bridge startup removed. Files and preferences retained."
  return
}

& node.exe (Join-Path $PSScriptRoot 'configure.cjs') --check
if ($LASTEXITCODE -ne 0) { throw "Configuration check failed" }
foreach ($file in 'clawd-with-bridge-launch.vbs','supervisor-launch.vbs','supervisor.ps1','clawd-with-bridge.ps1','monitor.ps1') {
  if (!(Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf)) { throw "Missing $file" }
}
if ($original -ne $login -and ($original -match 'clawd-with-bridge-launch\.vbs' -or
    ($hasBackup -and $saved.value -ne $original))) { throw "Run value changed or belongs to another installation" }
if (!$hasBackup) {
  $null = [IO.Directory]::CreateDirectory($dir)
  $json = @{value=$original; owner=$login; savedAt=(Get-Date).ToString("o")} | ConvertTo-Json
  $stream = [IO.File]::Open($backup, 'CreateNew', 'Write', 'None')
  try {
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $stream.Write($bytes,0,$bytes.Length)
  } finally { $stream.Dispose() }
}

$created = $false
try {
  if (!$task) {
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument $argument
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $null = Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings
    $created = $true
  } elseif ($task.State -eq 'Disabled') { throw "Existing supervisor task disabled" }
  if ($original -ne $login) { Set-ItemProperty -Path $runKey -Name $name -Value $login }
} catch {
  if ($created) { Unregister-ScheduledTask -TaskPath '\' -TaskName $taskName -Confirm:$false }
  throw
}
Write-Output "Bridge startup configured (login and one-minute supervisor)."
