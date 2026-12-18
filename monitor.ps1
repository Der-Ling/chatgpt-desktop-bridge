[CmdletBinding()]
param(
  [int]$PollMilliseconds = 0,
  [string]$ConfigPath = ""
)

$ErrorActionPreference = "Continue"
$scriptRoot = $PSScriptRoot
if (-not $ConfigPath) { $ConfigPath = Join-Path $scriptRoot "config.json" }

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$script:Config = Get-Content -Raw -Encoding UTF8 -LiteralPath $ConfigPath | ConvertFrom-Json
$script:AgentId = [string]$script:Config.agentId
$script:CatalogDb = [string]$script:Config.catalogDb
$script:PollMilliseconds = if ($PollMilliseconds -gt 0) { $PollMilliseconds } else { [int]$script:Config.pollMilliseconds }
if ($script:PollMilliseconds -lt 200) { $script:PollMilliseconds = 200 }
$script:BackgroundPollSeconds = [double]$script:Config.backgroundPollSeconds
if ($script:BackgroundPollSeconds -lt 0.5) { $script:BackgroundPollSeconds = 2 }
$script:MonitorVersion = if ($script:Config.monitorVersion) { [string]$script:Config.monitorVersion } else { "2.0.0" }
$script:IdlePollMs = if ($script:Config.idlePollMilliseconds) { [int]$script:Config.idlePollMilliseconds } else { 3000 }
if ($script:IdlePollMs -lt 500) { $script:IdlePollMs = 500 }
$script:WaitPollMs = if ($script:Config.waitPollMilliseconds) { [int]$script:Config.waitPollMilliseconds } else { 5000 }
if ($script:WaitPollMs -lt 1000) { $script:WaitPollMs = 1000 }
$script:CurrentPollMs = $script:PollMilliseconds
$script:LogMaxBytes = if ($script:Config.logMaxBytes) { [long]$script:Config.logMaxBytes } else { 5242880 }
$script:HeartbeatSeconds = if ($script:Config.heartbeatSeconds) { [double]$script:Config.heartbeatSeconds } else { 1.0 }
if ($script:HeartbeatSeconds -lt 0.5) { $script:HeartbeatSeconds = 0.5 }
$script:WatchdogConfig = if ($script:Config.watchdog) { $script:Config.watchdog } else { $null }

function Get-RecognitionList {
  param($Recognition, [string]$Category, [string]$Key)
  if (-not $Recognition) { return @() }
  $node = $Recognition.$Category
  if (-not $node) { return @() }
  $arr = $node.$Key
  if (-not $arr) { return @() }
  $out = @()
  foreach ($item in @($arr)) { if ($item -and [string]$item) { $out += [string]$item } }
  return @($out)
}

$script:Recognition = if ($script:Config.recognition) { $script:Config.recognition } else { $null }
$script:ModeRegexVerified = @(Get-RecognitionList $script:Recognition "modeRegex" "verified")
$script:ModeRegexCandidates = @(Get-RecognitionList $script:Recognition "modeRegex" "candidates")
$script:StopNamesVerified = @(Get-RecognitionList $script:Recognition "stopNames" "verified")
$script:StopNamesCandidates = @(Get-RecognitionList $script:Recognition "stopNames" "candidates")
$script:ThinkingNamesVerified = @(Get-RecognitionList $script:Recognition "thinkingNames" "verified")
$script:ThinkingNamesCandidates = @(Get-RecognitionList $script:Recognition "thinkingNames" "candidates")
$script:RunningNamesVerified = @(Get-RecognitionList $script:Recognition "runningStatusNames" "verified")
$script:RunningNamesCandidates = @(Get-RecognitionList $script:Recognition "runningStatusNames" "candidates")
$script:StopNamesAll = @($script:StopNamesVerified + $script:StopNamesCandidates | Select-Object -Unique)
$script:ThinkingNamesAll = @($script:ThinkingNamesVerified + $script:ThinkingNamesCandidates | Select-Object -Unique)

$script:LogDir = Join-Path $scriptRoot "logs"
$script:LogPath = Join-Path $script:LogDir "monitor.log"
$script:PidPath = Join-Path $script:LogDir "monitor.pid"
$script:StatusPath = Join-Path $script:LogDir "status.json"
$script:StopPath = Join-Path $script:LogDir "monitor.stop"
$script:QueryPath = Join-Path $script:LogDir "catalog-query.json"
$script:ResultPath = Join-Path $script:LogDir "catalog-result.json"
$script:CatalogHelper = Join-Path $scriptRoot "scripts\catalog-query.cjs"
$script:HeartbeatPath = Join-Path $script:LogDir "heartbeat"
$script:DiagnosticPath = Join-Path $script:LogDir "diagnostic.json"

New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null
if ((Test-Path -LiteralPath $script:LogPath) -and ((Get-Item -LiteralPath $script:LogPath).Length -gt 5MB)) {
  try {
    $rotated = "$($script:LogPath).1"
    if (Test-Path -LiteralPath $rotated) { Remove-Item -LiteralPath $rotated -Force }
    Move-Item -LiteralPath $script:LogPath -Destination $rotated -Force
  } catch {}
}

$script:NodePath = $null
try {
  $nodeCommand = Get-Command node.exe -ErrorAction SilentlyContinue
  if (-not $nodeCommand) { $nodeCommand = Get-Command node -ErrorAction SilentlyContinue }
  if ($nodeCommand) { $script:NodePath = $nodeCommand.Source }
} catch {}
$script:CatalogEnabled = [bool]($script:NodePath -and (Test-Path -LiteralPath $script:CatalogDb) -and (Test-Path -LiteralPath $script:CatalogHelper))

$script:Sessions = @{}
$script:VisibleSessionId = $null
$script:IgnoredTitle = $null
$script:Mode = $null
$script:ClawdDown = $false
$script:ClawdOwnerPid = $null
$script:LastBackgroundPoll = 0.0
$script:LastThreadLookupAt = 0.0
$script:LastStatusWrite = 0.0
$script:LastHealthCheckAt = 0.0
$script:WindowHandle = [IntPtr]::Zero
$script:UiaRoot = $null
$script:UiaBoundAt = 0.0
$script:NextEmptyRetry = 0.0
$script:RootBindCount = 0
$script:TitleKindCache = @{}
$script:TitleKindOrder = [Collections.Generic.Queue[string]]::new()
$script:StatusBarCondition = $null
$script:StartTime = Get-Date
$script:LastScanAt = $null
$script:LastSuccessfulScanAt = $null
$script:LastReportAt = $null
$script:LastError = $null
$script:ChatGptPid = $null
$script:ConsecutiveErrors = 0
$script:RecoveryCount = 0
$script:LastRecoveryReason = $null
$script:ActiveDetectionStrategy = "initializing"
$script:UiaAvailable = $false
$script:ClawdAvailable = $false
$script:ChatGptVersion = $null
$script:ClawdVersion = $null
$script:LastVersionCheckAt = 0.0
$script:LastHeartbeatWrite = 0.0
$script:LastLogRotateAt = 0.0

function Write-MonitorLog {
  param([string]$Message)
  $line = "[{0}] {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.fff"), $Message
  try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 } catch {}
}

function Write-Utf8NoBom {
  param([string]$Path, [string]$Text)
  $encoding = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Get-EpochNow {
  return [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0)
}

function Normalize-Title {
  param([string]$Text)
  if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
  return (($Text -replace "[\u200B-\u200D\uFEFF]", "" -replace "\s+", " ").Trim())
}

function Format-SafeTitle {
  param([string]$Text, [bool]$Active)
  $title = Normalize-Title $Text
  if (-not $title -or $title -eq "ChatGPT" -or $title -eq "New chat" -or $title -eq "新聊天") {
    return "ChatGPT Desktop · New chat"
  }
  if ($Active -and $title.Length -gt 60) { return "ChatGPT Desktop" }
  if ($title.Length -gt 120) { $title = $title.Substring(0, 117) + "..." }
  return "ChatGPT · $title"
}

function Get-ClawdRuntime {
  try {
    $runtimePath = Join-Path $env:USERPROFILE ".clawd\runtime.json"
    if (-not (Test-Path -LiteralPath $runtimePath)) { return $null }
    $runtime = Get-Content -Raw -Encoding UTF8 -LiteralPath $runtimePath | ConvertFrom-Json
    if (-not $runtime -or $runtime.app -ne "clawd-on-desk") { return $null }
    $port = [int]$runtime.port
    if ($port -lt 1 -or $port -gt 65535) { return $null }
    $ownerPid = $null
    try { if ($runtime.ownerPid) { $ownerPid = [int]$runtime.ownerPid } } catch {}
    return [pscustomobject]@{ Port = $port; OwnerPid = $ownerPid; Path = $runtimePath }
  } catch {
    return $null
  }
}

function Test-ClawdHealth {
  $runtime = Get-ClawdRuntime
  if (-not $runtime) { return $false }
  try {
    $response = Invoke-WebRequest -Uri ("http://127.0.0.1:{0}/state" -f $runtime.Port) -Method Get -UseBasicParsing -TimeoutSec 2
    if ([int]$response.StatusCode -ne 200) { return $false }
    $header = $response.Headers["x-clawd-server"]
    if ($null -eq $header) { return $true }
    return (([string]$header) -match "clawd-on-desk")
  } catch {
    return $false
  }
}

function Send-ClawdPayload {
  param($Payload)
  $runtime = Get-ClawdRuntime
  if (-not $runtime) {
    $script:ClawdDown = $true
    return 0
  }
  for ($attempt = 0; $attempt -lt 2; $attempt++) {
    try {
      $json = $Payload | ConvertTo-Json -Compress -Depth 5
      $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
      $response = Invoke-WebRequest -Uri ("http://127.0.0.1:{0}/state" -f $runtime.Port) -Method Post -ContentType "application/json" -Body $bytes -UseBasicParsing -TimeoutSec 3
      $status = [int]$response.StatusCode
      if ($status -ge 200 -and $status -lt 300) {
        $script:ClawdDown = $false
        $script:LastReportAt = Get-Date
        return $status
      }
      $script:ClawdDown = $true
      if ($attempt -eq 0) { Start-Sleep -Milliseconds 400 }
      continue
    } catch {
      $status = 0
      try {
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode.value__ }
      } catch {}
      $script:ClawdDown = $true
      if ($attempt -eq 0) { Start-Sleep -Milliseconds 400 }
      continue
    }
  }
  return $status
}

function Send-SessionEvent {
  param($Session, [string]$EventName, [string]$NewState)
  if (-not $Session) { return 0 }
  if ($NewState -eq "attention") {
    $currentTitle = Normalize-Title $Session.Title
    $stillUnsafe = [bool]($Session.GenericTitle -and (Normalize-Title $Session.UnsafeTitle) -eq $currentTitle)
    if (-not $stillUnsafe -and $currentTitle -and $currentTitle -ne "ChatGPT" -and $currentTitle.Length -le 80) {
      $Session.ReportedTitle = Format-SafeTitle $currentTitle $false
    }
  }
  $payload = [ordered]@{
    agent_id = $script:AgentId
    session_id = $Session.SessionId
    state = $NewState
    event = $EventName
    session_title = $Session.ReportedTitle
    platform = "desktop"
  }
  $status = Send-ClawdPayload $payload
  $Session.LastHttpStatus = $status
  if ($status -ge 200 -and $status -lt 300) { $Session.NeedsAnnounce = $false } else { $Session.NeedsAnnounce = $true }
  Write-MonitorLog ("send id={0} state={1} event={2} status={3} titleLen={4}" -f $Session.SessionId, $NewState, $EventName, $status, ([string]$Session.ReportedTitle).Length)
  return $status
}

function Send-SessionEnd {
  param($Session)
  $payload = [ordered]@{
    agent_id = $script:AgentId
    session_id = $Session.SessionId
    state = "idle"
    event = "SessionEnd"
    session_title = $Session.ReportedTitle
    platform = "desktop"
  }
  $status = Send-ClawdPayload $payload
  $Session.LastHttpStatus = $status
  Write-MonitorLog ("send id={0} state=idle event=SessionEnd status={1}" -f $Session.SessionId, $status)
}

function Get-VisibleSession {
  if ($script:VisibleSessionId -and $script:Sessions.ContainsKey($script:VisibleSessionId)) {
    return $script:Sessions[$script:VisibleSessionId]
  }
  return $null
}

function Find-SessionByThreadId {
  param([string]$ThreadId)
  if ([string]::IsNullOrWhiteSpace($ThreadId)) { return $null }
  foreach ($session in @($script:Sessions.Values)) {
    if ($session.ThreadId -eq $ThreadId) { return $session }
  }
  return $null
}

function Find-SessionByTitle {
  param([string]$Title)
  $normalized = Normalize-Title $Title
  if (-not $normalized -or $normalized -eq "ChatGPT") { return $null }
  foreach ($session in @($script:Sessions.Values)) {
    if ((Normalize-Title $session.Title) -ieq $normalized) { return $session }
  }
  return $null
}

function Find-SessionByRuntimeId {
  param([string]$RuntimeId)
  if ([string]::IsNullOrWhiteSpace($RuntimeId)) { return $null }
  foreach ($session in @($script:Sessions.Values)) {
    if ($session.SidebarRuntimeId -and $session.SidebarRuntimeId -eq $RuntimeId) { return $session }
  }
  return $null
}

function Send-SessionIdleUnknown {
  param($Session)
  $payload = [ordered]@{
    agent_id = $script:AgentId
    session_id = $Session.SessionId
    state = "idle"
    event = "AfterAgent"
    session_title = $Session.ReportedTitle
    platform = "desktop"
  }
  $status = Send-ClawdPayload $payload
  $Session.LastHttpStatus = $status
  Write-MonitorLog ("send id={0} state=idle event=AfterAgent reason=unknown-turn-end status={1}" -f $Session.SessionId, $status)
}

function Clear-TitleKindCache {
  $script:TitleKindCache.Clear()
  $script:TitleKindOrder.Clear()
}

function Remove-ExpiredTitleKinds {
  param([double]$Now)
  # Fixed TTL, never extended on hits. The queue is in insertion order.
  while ($script:TitleKindOrder.Count) {
    $oldest = $script:TitleKindOrder.Peek()
    $age = $Now - $script:TitleKindCache[$oldest].at
    if ($age -ge 0 -and $age -lt 30) { break }
    $script:TitleKindCache.Remove($script:TitleKindOrder.Dequeue())
  }
}

function Get-TitleKindCached {
  param([string]$Title)
  $key = Normalize-Title $Title
  if (-not $key -or $key -eq "ChatGPT") { return @{ chatgpt = $null; local = $null } }
  $now = Get-EpochNow
  Remove-ExpiredTitleKinds $now
  if ($script:TitleKindCache.ContainsKey($key)) {
    $cached = $script:TitleKindCache[$key]
    if ($now -ge $cached.at) { return $cached }
    Clear-TitleKindCache # Wall clock moved backwards.
  }
  $info = Get-CatalogTitleInfo $key
  # Only sidebar classification needs this cache. Do not retain catalog rows.
  $chat = if ($info.chatgpt) { @{ id = $info.chatgpt.id; created = $info.chatgpt.created } }
  $entry = @{ chatgpt = $chat; local = [bool]$info.local; at = (Get-EpochNow) }
  if ($script:TitleKindOrder.Count -ge 256) {
    $script:TitleKindCache.Remove($script:TitleKindOrder.Dequeue())
  }
  $script:TitleKindCache[$key] = $entry
  $script:TitleKindOrder.Enqueue($key)
  return $entry
}

# Exactly one root, owned by the PID/HWND pair selected by the monitor loop.
# Refresh occasionally even if an old provider silently returns a frozen tree.
function Get-UiaRoot {
  param([double]$Now)
  if ($null -eq $script:UiaRoot -or $Now -lt $script:UiaBoundAt -or ($Now - $script:UiaBoundAt) -ge 300) {
    $script:UiaRoot = [System.Windows.Automation.AutomationElement]::FromHandle($script:WindowHandle)
    $script:UiaBoundAt = $Now
    $script:RootBindCount++
  }
  if ($null -eq $script:UiaRoot -or $script:UiaRoot.Current.ProcessId -ne $script:ChatGptPid) {
    throw "UIA root unavailable or owner changed"
  }
  return $script:UiaRoot
}

# Read all live controls before changing session state. A retry never replays HTTP.
function Read-UiaFrame {
  param([double]$Now)
  $ErrorActionPreference = 'Stop'
  for ($attempt = 0; $attempt -lt 2; $attempt++) {
    try {
      $window = Get-UiaRoot $Now
      $buttons = $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $buttonCondition)
      if ($buttons.Count -eq 0) {
        # Missing UI is not evidence of completion. Throttle persistent empty trees.
        if ($attempt -eq 0 -and $Now -ge $script:NextEmptyRetry) {
          $script:NextEmptyRetry = $Now + 30
          $script:UiaRoot = $null
          continue
        }
        if ($script:Mode -eq "ChatGPT") {
          # Minimized providers may expose just the sidebar. Preserve the
          # foreground phase without dropping verified parallel activity.
          $items = @(Get-SidebarRunningItems -Window $window)
          if ($items.Count) { return @{ SidebarOnly = $true; Items = $items } }
        }
        return $null
      }
      $script:NextEmptyRetry = 0.0
      $parsedMode = $null
      $stopVisible = $false
      foreach ($button in $buttons) {
        $buttonName = $button.Current.Name
        if (-not $parsedMode) {
          foreach ($modeRegex in @($script:ModeRegexVerified + $script:ModeRegexCandidates)) {
            try {
              if ($buttonName -match $modeRegex) { $parsedMode = $Matches[1].Trim(); break }
            } catch {}
          }
        }
        if ($stopNames -contains $buttonName -and $button.Current.IsEnabled) { $stopVisible = $true }
      }
      $frame = @{
        Mode = if ($parsedMode) { $parsedMode } else { $script:Mode }
        Parsed = [bool]$parsedMode
        StopVisible = $stopVisible
        ThinkingVisible = $false
      }
      if ($frame.Mode -ne "ChatGPT") { return $frame }
      $frame.Candidates = @(Get-SidebarCandidateStatuses -Window $window)
      $document = $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $documentCondition)
      $frame.Title = if ($document) { Normalize-Title $document.Current.Name } else { "" }
      if ($stopVisible) {
        foreach ($thinkingName in $thinkingNames) {
          $nameCondition = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::NameProperty,
            $thinkingName
          )
          $typeCondition = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::Text
          )
          $andCondition = New-Object System.Windows.Automation.AndCondition($typeCondition, $nameCondition)
          $textElement = $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $andCondition)
          if ($textElement -and $textElement.Current.IsEnabled -ne $false) { $frame.ThinkingVisible = $true; break }
        }
      }
      $frame.Items = @(Get-SidebarRunningItems -Window $window)
      return $frame
    } catch {
      $script:UiaRoot = $null
      if ($attempt -gt 0) { throw }
    }
  }
}

function Get-UiaRuntimeKey {
  param($Element)
  try { return ([string]::Join(",", $Element.GetRuntimeId())) } catch { return "" }
}

function Get-SidebarCandidateStatuses {
  param($Window)
  $found = @()
  $statusBars = $Window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $script:StatusBarCondition)
  foreach ($statusBar in $statusBars) {
    try {
      $name = $statusBar.Current.Name
      if ($name -and $name -in $script:RunningNamesCandidates -and $name -notin $script:RunningNamesVerified) {
        $found += $name
      }
    } catch [System.Windows.Automation.ElementNotAvailableException] {
      # An incomplete sidebar must never be mistaken for a completed task.
      throw
    } catch {}
  }
  return @($found | Select-Object -Unique)
}

function Get-CachedVersions {
  $now = Get-EpochNow
  if (($now - $script:LastVersionCheckAt) -lt 60) { return }
  $script:LastVersionCheckAt = $now
  try {
    $appx = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction Stop
    if ($appx) { $script:ChatGptVersion = [string]$appx.Version }
  } catch { $script:ChatGptVersion = $null }
  try {
    $clawdProc = Get-Process -Name 'Clawd on Desk' -ErrorAction Stop | Select-Object -First 1
    if ($clawdProc -and $clawdProc.Path) {
      $script:ClawdVersion = [string]((Get-Item -LiteralPath $clawdProc.Path -ErrorAction Stop).VersionInfo.FileVersion)
    } else { $script:ClawdVersion = $null }
  } catch { $script:ClawdVersion = $null }
}

function Write-Heartbeat {
  $now = Get-EpochNow
  if (($now - $script:LastHeartbeatWrite) -lt $script:HeartbeatSeconds) { return }
  $script:LastHeartbeatWrite = $now
  try { Write-Utf8NoBom $script:HeartbeatPath ([string][long]$now) } catch {}
}

function Rotate-LogIfNeeded {
  $now = Get-EpochNow
  if (($now - $script:LastLogRotateAt) -lt 30) { return }
  $script:LastLogRotateAt = $now
  try {
    if ((Test-Path -LiteralPath $script:LogPath) -and ((Get-Item -LiteralPath $script:LogPath).Length -gt $script:LogMaxBytes)) {
      $rotated = "$($script:LogPath).1"
      if (Test-Path -LiteralPath $rotated) { Remove-Item -LiteralPath $rotated -Force }
      Move-Item -LiteralPath $script:LogPath -Destination $rotated -Force
    }
  } catch {}
}

function Write-DiagnosticSnapshot {
  param($Window, [string]$Reason)
  try {
    $typeCounts = @{}
    $statusLabels = @()
    $stateLabels = @()
    if ($Window) {
      $all = $Window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
      foreach ($el in $all) {
        try {
          $ct = $el.Current.ControlType.ProgrammaticName.Replace("ControlType.", "")
          if ($ct) { if ($typeCounts.ContainsKey($ct)) { $typeCounts[$ct]++ } else { $typeCounts[$ct] = 1 } }
          $name = $el.Current.Name
          if ($name) {
            if ($ct -eq "StatusBar") { $statusLabels += $name }
            elseif ($ct -eq "Button" -and ($name -in $script:StopNamesAll -or $name -in $script:ThinkingNamesAll -or $name -in $script:RunningNamesVerified -or $name -in $script:RunningNamesCandidates -or $name -match "切换模式")) { $stateLabels += $name }
          }
        } catch {}
      }
    }
    $snapshot = [ordered]@{
      ts = (Get-Date).ToString("o")
      reason = $Reason
      controlTypeCounts = $typeCounts
      statusBarLabels = @($statusLabels | Select-Object -Unique)
      stateLabels = @($stateLabels | Select-Object -Unique)
      mode = $script:Mode
      activeDetectionStrategy = $script:ActiveDetectionStrategy
    }
    Write-Utf8NoBom $script:DiagnosticPath ($snapshot | ConvertTo-Json -Compress -Depth 5)
  } catch {}
}

function Get-CurrentPollMs {
  param([bool]$ChatGptPresent, [bool]$HasActivity)
  if (-not $ChatGptPresent) { return $script:WaitPollMs }
  if ($HasActivity) { return $script:PollMilliseconds }
  return $script:IdlePollMs
}

function Get-SidebarRunningItems {
  param($Window)
  $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
  $map = @{}
  $statusBars = $Window.FindAll([System.Windows.Automation.TreeScope]::Descendants, $script:StatusBarCondition)
  foreach ($statusBar in $statusBars) {
    try {
      if ($statusBar.Current.Name -notin $script:RunningNamesVerified) { continue }
      $parent = $statusBar
      for ($i = 0; $i -lt 6; $i++) {
        $parent = $walker.GetParent($parent)
        if (-not $parent) { break }
        if ($parent.Current.ControlType -eq [System.Windows.Automation.ControlType]::ListItem) {
          $title = Normalize-Title $parent.Current.Name
          if ($title) {
            $runtimeId = Get-UiaRuntimeKey $parent
            # Some UIA providers expose no SelectionItem pattern. Never
            # coerce AutomationElement.NotSupported to true.
            $selected = $false
            try {
              $value = $parent.GetCurrentPropertyValue([System.Windows.Automation.SelectionItemPattern]::IsSelectedProperty, $true)
              $selected = $value -is [bool] -and $value
            } catch {}
            if (-not $map.ContainsKey($title)) {
              $map[$title] = [pscustomobject]@{ Title = $title; RuntimeId = $runtimeId; Selected = $selected }
            } elseif ($selected) {
              $map[$title].Selected = $true
              $map[$title].RuntimeId = $runtimeId
            } elseif (-not $map[$title].RuntimeId -and $runtimeId) {
              $map[$title].RuntimeId = $runtimeId
            }
          }
          break
        }
      }
    } catch [System.Windows.Automation.ElementNotAvailableException] {
      # An incomplete sidebar must never be mistaken for a completed task.
      throw
    } catch {}
  }
  return @($map.Values)
}

function Test-NewChatTitle {
  param([string]$Title)
  return $Title -in @("ChatGPT", "New chat", "新聊天")
}

function Sync-SidebarRunningSessions {
  param($RunningItems)
  # Only the session actually matched to each row is still running. A recycled
  # UIA RuntimeId must not keep a previous owner active as well.
  $seen = @{}
  $visible = Get-VisibleSession
  $visibleTitle = if ($visible) { (Normalize-Title $visible.Title) } else { "" }
  $newChat = $visible -and (Test-NewChatTitle $visibleTitle)
  $hasSelection = @($runningItems | Where-Object { $_.Selected }).Count -eq 1
  $now = Get-EpochNow
  $pending = @{}
  if ($visible) {
    # Reconcile even if UIA replaced the ListItem or the row already vanished.
    foreach ($peer in @($script:Sessions.Values)) {
      if ($peer.Visible) { continue }
      if (($visible.ThreadId -and $peer.ThreadId -eq $visible.ThreadId) -or
          ($peer.CandidateFor -eq $visible.SessionId -and -not $peer.ThreadId -and
           -not $newChat -and $peer.Title -eq $visibleTitle)) {
        End-BridgeSession $peer
      }
    }
  }

  foreach ($item in $runningItems) {
    $title = Normalize-Title $item.Title
    if (-not $title -or $title -eq "ChatGPT") { continue }
    $session = $null
    if ($item.RuntimeId) { $session = Find-SessionByRuntimeId $item.RuntimeId }
    if (-not $session) { $session = Find-SessionByTitle $title }

    # Only consult the catalog for new or renamed rows. A literal title
    # beginning with the accessibility prefix can be a separate GPT thread.
    $kind = $null
    if (-not $session -or $session.Title -ne $title) {
      $kind = Get-TitleKindCached $title
    }
    $threadId = if ($kind.chatgpt) { [string]$kind.chatgpt.id }
                elseif ($session -and $session.Title -eq $title) { $session.ThreadId }
                else { $null }
    $localOnly = $kind.local -and -not $kind.chatgpt
    if ($session -and $session.ThreadId -and $threadId -and $session.ThreadId -ne $threadId) {
      $session.SidebarRuntimeId = $null
      $session = Find-SessionByThreadId $threadId
    }
    $sameTitle = $visibleTitle -and $title -eq $visibleTitle
    if ($visibleTitle -and -not $threadId -and -not $localOnly -and $title.StartsWith("未读")) {
      $sameTitle = $sameTitle -or (Normalize-Title $title.Substring(2)) -eq $visibleTitle
    }
    $sameThread = $visible -and $visible.ThreadId -and $threadId -eq $visible.ThreadId
    $sameRow = $visible -and $item.RuntimeId -and $item.RuntimeId -eq $visible.SidebarRuntimeId
    $conflict = $visible -and $threadId -and $visible.ThreadId -and $threadId -ne $visible.ThreadId
    $selectedCurrent = $visible -and $hasSelection -and $item.Selected -and -not $localOnly -and
      ($newChat -or -not $threadId)
    if ($visible -and -not $conflict -and ($sameTitle -or $sameThread -or $sameRow -or $selectedCurrent)) {
      # A row which outlived the short wait may already have been announced.
      # Never retire a pre-existing parallel task on a title guess alone.
      if ($session -and -not $session.Visible) {
        $wasCandidate = $session.CandidateFor -eq $visible.SessionId -and -not $session.ThreadId
        if ($wasCandidate -and ($sameTitle -or $sameThread -or $selectedCurrent)) {
          End-BridgeSession $session
        }
      }
      if ($item.RuntimeId) { $visible.SidebarRuntimeId = $item.RuntimeId }
      continue
    }
    if (-not $session -and $threadId) { $session = Find-SessionByThreadId $threadId }
    if ($session) {
      if ($session.Visible) {
        if (-not $session.SidebarRuntimeId) { $session.SidebarRuntimeId = $item.RuntimeId }
        continue
      }
      $seen[$session.SessionId] = $true
      if ((Normalize-Title $session.Title) -ne $title) {
        $session.Title = $title
        $session.GenericTitle = $true
        $session.ReportedTitle = "ChatGPT Desktop"
        Write-MonitorLog ("sidebar-rename id={0} titleLen={1}" -f $session.SessionId, $title.Length)
        if ($kind.chatgpt) {
          $session.ThreadId = [string]$kind.chatgpt.id
          $session.ReportedTitle = Format-SafeTitle $title $false
        }
      }
      if (-not $session.SidebarRuntimeId -or $session.SidebarRuntimeId -ne $item.RuntimeId) {
        $session.SidebarRuntimeId = $item.RuntimeId
      }
      if ($session.State -ne "working" -and $session.State -ne "thinking") {
        $session.State = "working"
        $null = Send-SessionEvent $session "PreToolUse" "working"
        $session.LastActiveAt = Get-EpochNow
      }
    } else {
      if ($localOnly) {
        Write-MonitorLog ("ignore-local-codex-running titleLen={0}" -f $title.Length)
        continue
      }
      # A fresh chat's sidebar can update before its Document (even before
      # the Stop button). Hold only ambiguous new rows, never a known peer.
      $key = if ($item.RuntimeId) { "row:$($item.RuntimeId)" } else { "title:$title" }
      $waiting = $visible -and $visible.PendingSidebar.ContainsKey($key)
      $ambiguous = -not $hasSelection -and ($newChat -or $waiting) -and
        (-not $threadId -or (-not $visible.ThreadId -and [double]$kind.chatgpt.created -ge ($visible.CreatedAt - 15)))
      if ($ambiguous) {
        $since = if ($waiting) { $visible.PendingSidebar[$key] } else { $now }
        if (($now - $since) -lt 3) {
          $pending[$key] = $since
          continue
        }
      }
      $newSession = New-BridgeSession -Title $title -ThreadId $threadId -Visible $false -Active $true -GenericTitle $true
      $seen[$newSession.SessionId] = $true
      if ($ambiguous) { $newSession.CandidateFor = $visible.SessionId }
      $newSession.SidebarRuntimeId = $item.RuntimeId
      if ($threadId) { $newSession.ReportedTitle = Format-SafeTitle $title $false }
      $newSession.State = "working"
      $null = Send-SessionEvent $newSession "PreToolUse" "working"
      Write-MonitorLog ("sidebar-running-new id={0} thread={1} titleLen={2}" -f $newSession.SessionId, $newSession.ThreadId, $title.Length)
    }
  }

  if ($visible) { $visible.PendingSidebar = $pending }
  foreach ($session in @($script:Sessions.Values)) {
    if ($session.Visible) { continue }
    if ($session.State -notin @("thinking", "working", "unknown")) { continue }
    if (-not $seen.ContainsKey($session.SessionId)) {
      if ($session.State -eq "working" -or $session.State -eq "thinking") {
        $session.State = "unknown"
        $session.LastActiveAt = Get-EpochNow
        $null = Send-SessionIdleUnknown $session
      } elseif ($session.State -eq "unknown") {
        if ((Get-EpochNow) - [double]$session.LastActiveAt -gt 600) { End-BridgeSession $session }
      }
    }
  }
}

function Invoke-CatalogQuery {
  param([string]$Title = "", [string[]]$Ids = @(), [int]$RecentLimit = 0)
  if (-not $script:CatalogEnabled) { return $null }
  try {
    $query = [ordered]@{
      dbPath = $script:CatalogDb
      title = $Title
      ids = @($Ids)
      recentLimit = $RecentLimit
    }
    Write-Utf8NoBom $script:QueryPath ($query | ConvertTo-Json -Compress -Depth 4)
    & $script:NodePath --no-warnings $script:CatalogHelper $script:QueryPath $script:ResultPath 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "catalog helper exit $LASTEXITCODE" }
    return (Get-Content -Raw -Encoding UTF8 -LiteralPath $script:ResultPath | ConvertFrom-Json)
  } catch {
    Write-MonitorLog ("catalog-query-failed {0}" -f $_.Exception.Message)
    return $null
  }
}

function Find-CatalogByTitle {
  param([string]$Title)
  if ([string]::IsNullOrWhiteSpace($Title) -or $Title -eq "ChatGPT") { return $null }
  $result = Invoke-CatalogQuery -Title $Title
  if (-not $result) { return $null }
  $rows = @($result.byTitle)
  if ($rows.Count -eq 0) { return $null }
  return $rows[0]
}

function Get-CatalogTitleInfo {
  param([string]$Title)
  $info = @{ chatgpt = $null; local = $null }
  if ([string]::IsNullOrWhiteSpace($Title) -or $Title -eq "ChatGPT") { return $info }
  $result = Invoke-CatalogQuery -Title $Title
  if (-not $result) { return $info }
  $chatgptRows = @($result.byTitle)
  if ($chatgptRows.Count -gt 0) { $info.chatgpt = $chatgptRows[0] }
  $localRows = @($result.localByTitle)
  if ($localRows.Count -gt 0) { $info.local = $localRows[0] }
  return $info
}

function Get-CatalogRowsByIds {
  param([string[]]$Ids)
  if (-not $Ids -or $Ids.Count -eq 0) { return @{} }
  $result = Invoke-CatalogQuery -Ids $Ids
  if (-not $result -or -not $result.byIds) { return @{} }
  $map = @{}
  foreach ($property in $result.byIds.PSObject.Properties) { $map[$property.Name] = $property.Value }
  return $map
}

function Try-AssignThreadId {
  param($Session, [string]$Title)
  if (-not $Session -or $Session.ThreadId) { return $true }
  # Creation time cannot identify a new chat while other tasks run.
  if (Test-NewChatTitle $Title) { return $false }
  $now = Get-EpochNow
  if (($now - $script:LastThreadLookupAt) -lt 0.8) { return $false }
  $script:LastThreadLookupAt = $now
  $candidate = Find-CatalogByTitle $Title
  if ($candidate) {
    $Session.ThreadId = [string]$candidate.id
    $Session.BaselineUpdated = [double]$candidate.updated
    Write-MonitorLog ("thread-assigned id={0} thread={1} titleLen={2}" -f $Session.SessionId, $Session.ThreadId, ([string]$candidate.title).Length)
    return $true
  }
  return $false
}

function New-BridgeSession {
  param([string]$Title, [string]$ThreadId, [bool]$Visible, [bool]$Active, [bool]$GenericTitle = $false)
  $now = Get-EpochNow
  $sessionId = "chatgpt-desktop:" + [guid]::NewGuid().ToString("N")
  $normalizedTitle = Normalize-Title $Title
  $reportedTitle = if ($GenericTitle) { "ChatGPT Desktop" } else { Format-SafeTitle $Title $Active }
  $session = [pscustomobject]@{
    SessionId = $sessionId
    ThreadId = if ([string]::IsNullOrWhiteSpace($ThreadId)) { $null } else { $ThreadId }
    Title = $normalizedTitle
    ReportedTitle = $reportedTitle
    GenericTitle = $GenericTitle
    UnsafeTitle = if ($GenericTitle) { $normalizedTitle } else { $null }
    State = "idle"
    Visible = $Visible
    CreatedAt = $now
    BackgroundSince = $null
    BaselineUpdated = $null
    StopAbsentSince = $null
    LastActiveAt = $now
    LastHttpStatus = 0
    NeedsAnnounce = $true
    SidebarRuntimeId = $null
    PendingSidebar = @{}
    CandidateFor = $null
  }
  $script:Sessions[$sessionId] = $session
  if ($Visible) { $script:VisibleSessionId = $sessionId }
  $null = Send-SessionEvent $session "SessionStart" "idle"
  Write-MonitorLog ("session-create id={0} thread={1} titleLen={2} active={3} visible={4}" -f $sessionId, $session.ThreadId, $session.Title.Length, $Active, $Visible)
  return $session
}

function End-BridgeSession {
  param($Session)
  if (-not $Session) { return }
  $null = Send-SessionEnd $Session
  $Session.State = "idle"
  if ($script:Sessions.ContainsKey($Session.SessionId)) { $script:Sessions.Remove($Session.SessionId) }
  if ($script:VisibleSessionId -eq $Session.SessionId) { $script:VisibleSessionId = $null }
  Write-MonitorLog ("session-end id={0} thread={1}" -f $Session.SessionId, $Session.ThreadId)
}

function End-AllSessions {
  foreach ($session in @($script:Sessions.Values)) { End-BridgeSession $session }
  $script:Sessions.Clear()
  $script:VisibleSessionId = $null
  $script:IgnoredTitle = $null
}

function Set-SessionToBackground {
  param($Session)
  if (-not $Session) { return }
  $Session.Visible = $false
  $Session.SidebarRuntimeId = $null
  $Session.PendingSidebar = @{}
  if ($script:VisibleSessionId -eq $Session.SessionId) { $script:VisibleSessionId = $null }
  Write-MonitorLog ("session-background id={0} titleLen={1}" -f $Session.SessionId, $Session.Title.Length)
}

function Set-VisibleConversation {
  param([string]$Title, [string]$ThreadId, [bool]$StopVisible)
  $old = Get-VisibleSession
  if ($old) {
    if ($old.State -eq "thinking" -or $old.State -eq "working") {
      Set-SessionToBackground $old
    } else {
      End-BridgeSession $old
    }
    if ($script:VisibleSessionId -eq $old.SessionId) { $script:VisibleSessionId = $null }
  }
  $target = $null
  if (-not [string]::IsNullOrWhiteSpace($ThreadId)) { $target = Find-SessionByThreadId $ThreadId }
  if (-not $target) { $target = Find-SessionByTitle $Title }
  if ($target) {
    $target.Visible = $true
    $target.Title = Normalize-Title $Title
    $target.BackgroundSince = $null
    $script:VisibleSessionId = $target.SessionId
    Write-MonitorLog ("visible-reuse id={0} thread={1}" -f $target.SessionId, $target.ThreadId)
  } else {
    $generic = [bool](-not $ThreadId -and $Title -ne "ChatGPT" -and $Title -ne "New chat" -and $Title -ne "新聊天")
    $newSession = New-BridgeSession -Title $Title -ThreadId $ThreadId -Visible $true -Active $StopVisible -GenericTitle $generic
    $script:VisibleSessionId = $newSession.SessionId
  }
}

function Update-BackgroundSessions {
  # UI Automation exposes only the currently displayed ChatGPT conversation.
  # The app's local catalog updates on title refresh and is not a lifecycle
  # completion signal, so hidden normal chats are never left in a guessed
  # "working" state.
  return
}

function Reannounce-AllSessions {
  foreach ($session in @($script:Sessions.Values)) {
    $idlePayload = [ordered]@{
      agent_id = $script:AgentId
      session_id = $session.SessionId
      state = "idle"
      event = "SessionStart"
      session_title = $session.ReportedTitle
      platform = "desktop"
    }
    $status = Send-ClawdPayload $idlePayload
    $session.LastHttpStatus = $status
    if ($session.State -ne "idle") {
      $event = switch ($session.State) {
        "thinking" { "UserPromptSubmit" }
        "working" { "PreToolUse" }
        "attention" { "Stop" }
        "unknown" { "AfterAgent" }
        default { "SessionStart" }
      }
      $stateForSend = if ($session.State -eq "unknown") { "idle" } else { $session.State }
      $null = Send-SessionEvent $session $event $stateForSend
    } else {
      $session.NeedsAnnounce = -not ($status -ge 200 -and $status -lt 300)
    }
  }
}

function Write-StatusFile {
  $now = Get-EpochNow
  if (($now - $script:LastStatusWrite) -lt 1.0) { return }
  $script:LastStatusWrite = $now
  $visible = Get-VisibleSession
  $backgroundCount = @($script:Sessions.Values | Where-Object { -not $_.Visible }).Count
  $backgroundRunning = @($script:Sessions.Values | Where-Object { -not $_.Visible -and $_.State -in @("thinking", "working") }).Count
  $unknownSessions = @($script:Sessions.Values | Where-Object { $_.State -eq "unknown" }).Count
  $health = "OK"
  if ($script:ConsecutiveErrors -ge 10) {
    $health = "ERROR"
  } elseif (-not $script:ChatGptPid) {
    $health = "WAITING_FOR_CHATGPT"
  } elseif ($script:ClawdDown) {
    $runtime = Get-ClawdRuntime
    if (-not $runtime) { $health = "WAITING_FOR_CLAWD" } else { $health = "RECONNECTING" }
  } elseif (-not $script:UiaAvailable) {
    $health = "UIA_DEGRADED"
  }
  $status = [ordered]@{
    ts = (Get-Date).ToString("o")
    pid = $PID
    monitorVersion = $script:MonitorVersion
    chatgptVersion = $script:ChatGptVersion
    clawdVersion = $script:ClawdVersion
    mode = $script:Mode
    visibleSessionId = if ($visible) { $visible.SessionId } else { $null }
    state = if ($visible) { $visible.State } else { $null }
    threadId = if ($visible) { $visible.ThreadId } else { $null }
    titleLength = if ($visible -and $visible.Title) { $visible.Title.Length } else { 0 }
    backgroundSessions = $backgroundCount
    backgroundRunning = $backgroundRunning
    unknownSessions = $unknownSessions
    clawdDown = $script:ClawdDown
    lastHttpStatus = if ($visible) { $visible.LastHttpStatus } else { $null }
    health = $health
    lastScanAt = if ($script:LastScanAt) { $script:LastScanAt.ToString("o") } else { $null }
    lastSuccessfulScanAt = if ($script:LastSuccessfulScanAt) { $script:LastSuccessfulScanAt.ToString("o") } else { $null }
    lastReportAt = if ($script:LastReportAt) { $script:LastReportAt.ToString("o") } else { $null }
    lastError = $script:LastError
    consecutiveErrors = $script:ConsecutiveErrors
    recoveryCount = $script:RecoveryCount
    lastRecoveryReason = $script:LastRecoveryReason
    activeDetectionStrategy = $script:ActiveDetectionStrategy
    uiaAvailable = $script:UiaAvailable
    uiaRootBinds = $script:RootBindCount
    titleKindCacheSize = $script:TitleKindOrder.Count
    clawdAvailable = $script:ClawdAvailable
    uptimeSeconds = [int]((Get-Date) - $script:StartTime).TotalSeconds
    chatgptPid = $script:ChatGptPid
    windowHandle = if ($script:WindowHandle -ne [IntPtr]::Zero) { $script:WindowHandle.ToInt64() } else { $null }
  }
  try { Write-Utf8NoBom $script:StatusPath ($status | ConvertTo-Json -Compress -Depth 4) } catch {}
}

try {
  if (Test-Path -LiteralPath $script:PidPath) {
    $existingPidText = (Get-Content -Raw -ErrorAction SilentlyContinue -LiteralPath $script:PidPath).Trim()
    if ($existingPidText) {
      $existingPid = 0
      if ([int]::TryParse($existingPidText, [ref]$existingPid) -and $existingPid -ne $PID) {
        if (Get-Process -Id $existingPid -ErrorAction SilentlyContinue) {
          Write-MonitorLog ("already-running-existing-pid={0} this-pid={1}" -f $existingPid, $PID)
          exit 0
        }
      }
    }
  }
  Write-Utf8NoBom $script:PidPath ([string]$PID)
  if (Test-Path -LiteralPath $script:StopPath) { Remove-Item -LiteralPath $script:StopPath -Force -ErrorAction SilentlyContinue }
  Write-MonitorLog ("monitor-start pid={0} agent={1} pollMs={2} catalog={3}" -f $PID, $script:AgentId, $script:PollMilliseconds, $script:CatalogEnabled)

  $buttonCondition = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Button
  )
  $documentCondition = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Document
  )
  $script:StatusBarCondition = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::StatusBar
  )
  $stopNames = $script:StopNamesAll
  $thinkingNames = $script:ThinkingNamesAll

  while ($true) {
    if (Test-Path -LiteralPath $script:StopPath) {
      Write-MonitorLog "stop-file-detected"
      break
    }
    $iterationStart = Get-EpochNow
    try {
      $now = Get-EpochNow
      Remove-ExpiredTitleKinds $now
      $runtime = Get-ClawdRuntime
      if ($runtime -and $runtime.OwnerPid) {
        if ($script:ClawdOwnerPid -and $runtime.OwnerPid -ne $script:ClawdOwnerPid) {
          Write-MonitorLog ("clawd-owner-changed old={0} new={1}" -f $script:ClawdOwnerPid, $runtime.OwnerPid)
          Reannounce-AllSessions
        }
        $script:ClawdOwnerPid = $runtime.OwnerPid
      }
      if ($script:ClawdDown -and ($now - $script:LastHealthCheckAt) -ge 2.0) {
        $script:LastHealthCheckAt = $now
        if (Test-ClawdHealth) {
          $script:ClawdDown = $false
          $script:RecoveryCount++
          $script:LastRecoveryReason = "clawd-reconnected"
          Write-MonitorLog "clawd-online"
          Reannounce-AllSessions
        }
      }
      $script:ClawdAvailable = [bool](-not $script:ClawdDown -and $runtime)
      Get-CachedVersions
      Write-Heartbeat
      Rotate-LogIfNeeded

      $process = Get-Process -Name "ChatGPT" -ErrorAction SilentlyContinue |
        Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } |
        Select-Object -First 1
      if (-not $process) {
        $script:UiaRoot = $null
        Clear-TitleKindCache
        if ($script:Sessions.Count -gt 0) {
          Write-MonitorLog "chatgpt-not-running"
          End-AllSessions
        }
        $script:Mode = $null
        $script:WindowHandle = [IntPtr]::Zero
        $script:ChatGptPid = $null
        $script:UiaAvailable = $false
        $script:ActiveDetectionStrategy = "waiting-for-chatgpt"
        $script:CurrentPollMs = Get-CurrentPollMs -ChatGptPresent $false -HasActivity $false
        Start-Sleep -Milliseconds $script:CurrentPollMs
        continue
      }

      if ($script:ChatGptPid -ne $process.Id -or $script:WindowHandle -ne $process.MainWindowHandle) {
        $script:UiaRoot = $null
        $script:NextEmptyRetry = 0.0
        Clear-TitleKindCache
        if ($script:Sessions.Count -gt 0) { End-AllSessions }
        $script:Mode = $null
        $script:ChatGptPid = $process.Id
        $script:WindowHandle = $process.MainWindowHandle
        $script:RecoveryCount++
        $script:LastRecoveryReason = "window-reattached"
        Write-MonitorLog ("window-attached hwnd={0}" -f $script:WindowHandle)
      }

      $script:LastScanAt = Get-Date
      $snapshot = Read-UiaFrame $now
      $script:UiaAvailable = $null -ne $snapshot -and -not $snapshot.SidebarOnly
      if (-not $script:UiaAvailable) {
        $script:LastError = "UIA buttons unavailable"
        $script:ActiveDetectionStrategy = "uia-unavailable"
        if ($snapshot.SidebarOnly) {
          Sync-SidebarRunningSessions -RunningItems $snapshot.Items
          $script:ActiveDetectionStrategy = "uia-sidebar-only"
        }
        $script:CurrentPollMs = if ($snapshot.SidebarOnly) { $script:PollMilliseconds } else { $script:IdlePollMs }
        Write-StatusFile
        Start-Sleep -Milliseconds $script:CurrentPollMs
        continue
      }
      $newMode = $snapshot.Mode
      if ($newMode -ne $script:Mode) {
        Write-MonitorLog ("mode-changed old={0} new={1}" -f $script:Mode, $newMode)
        if ($newMode -ne "ChatGPT") {
          End-AllSessions
        }
        $script:Mode = $newMode
      }
      if ($snapshot.Parsed) {
        $script:LastSuccessfulScanAt = Get-Date
        $script:ActiveDetectionStrategy = "uia-mode-parsed"
      }
      $script:LastError = $null
      if ($script:Mode -ne "ChatGPT") {
        if ($script:Mode) { $script:ActiveDetectionStrategy = "mode-not-chatgpt" }
        Update-BackgroundSessions
        Write-StatusFile
        $script:CurrentPollMs = $script:IdlePollMs
        $elapsed = [int](((Get-EpochNow) - $iterationStart) * 1000)
        $sleep = $script:CurrentPollMs - $elapsed
        if ($sleep -lt 50) { $sleep = 50 }
        Start-Sleep -Milliseconds $sleep
        continue
      }
      if ($snapshot.Candidates.Count -gt 0) {
        $script:ActiveDetectionStrategy = "candidate-unverified"
        $script:LastError = "unverified-running-indicator: " + ($snapshot.Candidates -join ",")
        Write-DiagnosticSnapshot -Window $script:UiaRoot -Reason "unverified-running-indicator"
      }
      $documentTitle = $snapshot.Title
      if (-not $documentTitle -and -not (Get-VisibleSession)) {
        $script:CurrentPollMs = $script:IdlePollMs
        Start-Sleep -Milliseconds $script:CurrentPollMs
        continue
      }
      $stopVisible = $snapshot.StopVisible
      $thinkingVisible = $snapshot.ThinkingVisible

      $session = Get-VisibleSession
      if (-not $session -and $script:IgnoredTitle -and $documentTitle -ne $script:IgnoredTitle) {
        $script:IgnoredTitle = $null
      }
      $ignoredCurrent = [bool](-not $session -and $script:IgnoredTitle -and $documentTitle -eq $script:IgnoredTitle)
      if (-not $session -and -not $ignoredCurrent) {
        $candidate = $null
        $titleInfo = Get-CatalogTitleInfo $documentTitle
        if ($titleInfo.chatgpt) { $candidate = $titleInfo.chatgpt }
        $localOnly = $false
        if ($titleInfo.local -and -not $titleInfo.chatgpt) {
          $script:IgnoredTitle = $documentTitle
          Write-MonitorLog ("ignore-local-codex-thread thread={0}" -f $titleInfo.local.id)
          $localOnly = $true
          $session = $null
        }
        if (-not $localOnly) {
        $threadId = if ($candidate) { [string]$candidate.id } else { $null }
        $existing = $null
        if ($threadId) { $existing = Find-SessionByThreadId $threadId }
        if (-not $existing -and $documentTitle) { $existing = Find-SessionByTitle $documentTitle }
        if ($existing) {
          $existing.Visible = $true
          $existing.Title = $documentTitle
          $existing.BackgroundSince = $null
          $script:VisibleSessionId = $existing.SessionId
          $session = $existing
          Write-MonitorLog ("visible-reuse id={0} thread={1}" -f $session.SessionId, $session.ThreadId)
        } else {
          $generic = [bool](-not $candidate -and $documentTitle -ne "ChatGPT" -and $documentTitle -ne "New chat" -and $documentTitle -ne "新聊天")
          $session = New-BridgeSession -Title $documentTitle -ThreadId $threadId -Visible $true -Active $stopVisible -GenericTitle $generic
          if ($candidate) { $session.BaselineUpdated = [double]$candidate.updated }
        }
        }
      } elseif ($session -and $documentTitle -and $documentTitle -ne $session.Title) {
        $wasFreshChat = Test-NewChatTitle $session.Title
        $isNewChat = -not $wasFreshChat -and (Test-NewChatTitle $documentTitle)
        $candidate = $null
        $titleInfo = Get-CatalogTitleInfo $documentTitle
        if ($titleInfo.chatgpt) { $candidate = $titleInfo.chatgpt }
        $isLocalThread = [bool]($titleInfo.local -and -not $titleInfo.chatgpt)
        $isSwitch = $false
        if ($isLocalThread) {
          if ($session.State -eq "thinking" -or $session.State -eq "working") {
            Set-SessionToBackground $session
          } else {
            End-BridgeSession $session
          }
          $script:VisibleSessionId = $null
          $script:IgnoredTitle = $documentTitle
          Write-MonitorLog ("ignore-local-codex-thread thread={0}" -f $titleInfo.local.id)
          $session = $null
        } elseif ($isNewChat) {
          $isSwitch = $true
        } elseif ($candidate) {
          $tracked = Find-SessionByThreadId $candidate.id
          if ($tracked -and -not $tracked.Visible -and $tracked.CandidateFor -ne $session.SessionId) {
            $isSwitch = $true
          } elseif (-not $session.ThreadId) {
            if ([double]$candidate.created -ge ([double]$session.CreatedAt - 15)) {
              $isSwitch = $false
            } else {
              $isSwitch = $true
            }
          } elseif ([string]$candidate.id -ne $session.ThreadId) {
            $isSwitch = $true
          }
        } else {
          if (-not $session.ThreadId -and -not $wasFreshChat -and -not $stopVisible -and $session.State -ne "thinking" -and $session.State -ne "working" -and -not ($session.State -eq "attention" -and ((Get-EpochNow) - $session.LastActiveAt) -lt 15)) {
            $isSwitch = $true
          }
        }
        if ($session -and $isSwitch) {
          $threadId = if ($candidate) { [string]$candidate.id } else { $null }
          Set-VisibleConversation -Title $documentTitle -ThreadId $threadId -StopVisible $stopVisible
          $session = Get-VisibleSession
        } elseif ($session) {
          $session.Title = $documentTitle
          if (-not $session.ThreadId -and $candidate) {
            $session.ThreadId = [string]$candidate.id
            $session.BaselineUpdated = [double]$candidate.updated
          }
        }
      }

      if (-not $session) {
        Sync-SidebarRunningSessions -RunningItems $snapshot.Items
        Update-BackgroundSessions
        Write-StatusFile
        $hasActivity = [bool](@($script:Sessions.Values | Where-Object { $_.State -in @("thinking", "working") }).Count -gt 0)
        $script:CurrentPollMs = Get-CurrentPollMs -ChatGptPresent $true -HasActivity $hasActivity
        $elapsed = [int](((Get-EpochNow) - $iterationStart) * 1000)
        $sleep = $script:CurrentPollMs - $elapsed
        if ($sleep -lt 50) { $sleep = 50 }
        Start-Sleep -Milliseconds $sleep
        continue
      }
      if (-not $session.ThreadId -and $stopVisible) {
        $null = Try-AssignThreadId $session $documentTitle
      }

      $desired = $session.State
      if ($stopVisible) {
        if ($thinkingVisible) { $desired = "thinking" } else { $desired = "working" }
        $session.StopAbsentSince = $null
      } elseif ($session.State -eq "thinking" -or $session.State -eq "working") {
        if (-not $session.StopAbsentSince) { $session.StopAbsentSince = $now }
        if (($now - $session.StopAbsentSince) -ge 0.7) { $desired = "attention" }
      } elseif ($session.State -eq "unknown" -and -not $stopVisible) {
        $desired = "attention"
      }

      if ($desired -ne $session.State) {
        $previousState = $session.State
        $event = switch ($desired) {
          "thinking" { if ($previousState -eq "idle" -or $previousState -eq "attention") { "UserPromptSubmit" } else { "PreToolUse" } }
          "working" { "PreToolUse" }
          "attention" { "Stop" }
          default { "SessionStart" }
        }
        $session.State = $desired
        $null = Send-SessionEvent $session $event $desired
        $session.LastActiveAt = $now
        if ($desired -eq "attention") { $session.StopAbsentSince = $null }
      }

      Sync-SidebarRunningSessions -RunningItems $snapshot.Items
      Update-BackgroundSessions
      Write-StatusFile
    } catch {
      $script:LastError = $_.Exception.Message
      $script:ConsecutiveErrors++
      if ($null -eq $script:UiaRoot) {
        $script:UiaAvailable = $false
        $script:ActiveDetectionStrategy = "uia-unavailable"
        Write-StatusFile
      }
      Write-MonitorLog ("loop-error {0}" -f $_.Exception.Message)
      Start-Sleep -Milliseconds 1000
      continue
    }
    if ($script:ConsecutiveErrors -gt 0) {
      $script:RecoveryCount++
      $script:LastRecoveryReason = "loop-recovered-after-errors"
      $script:ConsecutiveErrors = 0
    }
    $hasActivity = [bool]($stopVisible -or @($script:Sessions.Values | Where-Object { $_.State -in @("thinking", "working") }).Count -gt 0)
    $script:CurrentPollMs = Get-CurrentPollMs -ChatGptPresent $true -HasActivity $hasActivity
    $elapsed = [int](((Get-EpochNow) - $iterationStart) * 1000)
    $sleep = $script:CurrentPollMs - $elapsed
    if ($sleep -lt 50) { $sleep = 50 }
    Start-Sleep -Milliseconds $sleep
  }
} finally {
  $script:UiaRoot = $null
  Clear-TitleKindCache
  try { if ($script:Sessions.Count -gt 0) { End-AllSessions } } catch {}
  try {
    if (Test-Path -LiteralPath $script:PidPath) {
      if ((Get-Content -Raw -ErrorAction SilentlyContinue -LiteralPath $script:PidPath).Trim() -eq [string]$PID) {
        Remove-Item -LiteralPath $script:PidPath -Force -ErrorAction SilentlyContinue
      }
    }
  } catch {}
  Write-MonitorLog ("monitor-stop pid={0}" -f $PID)
}
