# Run only in the child environment prepared by run.cjs.
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$work = (Get-Location).ProviderPath
if ($env:BRIDGE_FIXTURE -ne $work -or $env:USERPROFILE -ne $work -or
    (Split-Path $work -Leaf) -notmatch '^_run-[A-Za-z0-9]+$') { throw 'Missing isolated workspace' }
Add-Type -Path (Join-Path $PSScriptRoot 'ui.cs')
$source = [IO.File]::ReadAllText("$work\monitor.ps1")
# Keep the baseline loop, branch order, try/finally, persistence and event mapping.
# Replace the external boundaries in memory only. The runner pins the source hash.
$source = $source -replace '(?s)Add-Type -AssemblyName UIAutomationClient.*?(?=\$script:Config =)', ''
$source = $source.Replace('System.Windows.Automation.', 'Fixture.').
    Replace('ChatGPTDesktopBridgeNative', 'Fixture.AutomationElement').
    Replace('$scriptRoot = $PSScriptRoot', '$scriptRoot = $work').
    Replace('while ($true)', 'while (Move-Frame)').
    Replace('Get-Process ', 'Get-FakeProcess ').
    Replace('Get-AppxPackage ', 'Get-FakePackage ').
    Replace('Invoke-WebRequest ', 'Invoke-FakeHttp ').
    Replace('Start-Sleep ', 'Wait-Fake ').
    Replace('return [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0)', 'return $script:clock')
if ($source -match 'Add-Type|user32|System.Windows.Automation|Invoke-WebRequest|Get-Process |Get-AppxPackage |while \(\$true\)|Start-Sleep|DateTimeOffset') {
    throw 'Unexpected monitor dependency'
}
$monitor = [scriptblock]::Create($source)
$utf8 = New-Object Text.UTF8Encoding($false)
$fixtureRuntime = "$work\.clawd\runtime.json"
$null = [IO.Directory]::CreateDirectory("$work\.clawd")
$null = [IO.Directory]::CreateDirectory("$work\logs")

function Get-FakePackage { param($Name,$ErrorAction) }
function Get-FakeProcess {
    param($Name,$Id,$ErrorAction)
    if ($Name -eq 'ChatGPT' -and !$script:frame.absent) {
        [pscustomobject]@{ Id=[int]$script:frame.process; MainWindowHandle=[IntPtr][int]$script:frame.handle }
    }
}
function Wait-Fake { param($Milliseconds); $script:waits.Add($Milliseconds) }
function Invoke-FakeHttp {
    param($Uri,$Method,$ContentType,$Body,[switch]$UseBasicParsing,$TimeoutSec)
    $code = if ($script:codes.Count) { $script:codes.Dequeue() } else { 200 }
    $data = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json }
    $script:requests.Add(@{uri=$Uri;method=$Method;timeout=$TimeoutSec;type=$ContentType;body=$data;code=$code})
    if (!$code) { throw 'Synthetic timeout' }
    $headers = @{}
    if ($script:frame.header) { $headers['x-clawd-server'] = $script:frame.header }
    [pscustomobject]@{StatusCode=$code;Headers=$headers}
}
function Read-FixtureJson($path) {
    if ([IO.File]::Exists($path)) { [IO.File]::ReadAllText($path) | ConvertFrom-Json }
}
function Move-Frame {
    if ($script:index -ge 0) {
        $script:trace.Add(@{
            sessions=@($script:Sessions.Values | ForEach-Object { $_.PSObject.Copy() })
            visible=$script:VisibleSessionId; mode=$script:Mode; down=$script:ClawdDown
            cache=$script:TitleKindCache.Count; poll=$script:CurrentPollMs
            order=$script:TitleKindOrder.Count; binds=[Fixture.AutomationElement]::BindCount
            root=$null -ne $script:UiaRoot
            status=(Read-FixtureJson $script:StatusPath)
            statusWritten=[IO.File]::Exists($script:StatusPath)
            diagnostic=(Read-FixtureJson $script:DiagnosticPath)
            requests=$script:requests.ToArray(); waits=$script:waits.ToArray()
            heartbeat=([IO.File]::Exists($script:HeartbeatPath))
        })
    }
    $script:index++
    $script:requests.Clear()
    $script:waits.Clear()
    if ($script:index -ge $case.frames.Count) { return $false }
    $script:frame = $case.frames[$script:index]
    $f = $script:frame
    $script:clock = 10000.0 + $f.at
    $script:codes = New-Object Collections.Queue
    foreach ($code in $f.codes) { $script:codes.Enqueue($code) }
    if ($f.offline) { [IO.File]::Delete($fixtureRuntime) }
    else { [IO.File]::WriteAllText($fixtureRuntime, ($f.runtime | ConvertTo-Json -Compress), $utf8) }
    $w = New-Object Fixture.AutomationElement
    [Fixture.AutomationElement]::Window = $w
    [Fixture.AutomationElement]::Generation = [int]$f.generation
    [Fixture.AutomationElement]::FailAt = $f.failAt
    [Fixture.AutomationElement]::FailSearches = [int]$f.failSearches
    [Fixture.AutomationElement]::FailBinds = [int]$f.failBinds
    $w.Owner = if ($f.owner) { $f.owner } else { $f.process }
    $w.Minimized = $f.minimized
    if ($f.mode) { $null=$w.Add([Fixture.ControlType]::Button,$f.mode,$true,0,$null) }
    if ($f.stop) { $null=$w.Add([Fixture.ControlType]::Button,$f.stop,(!$f.disabled),0,$null) }
    if ($f.think) { $null=$w.Add([Fixture.ControlType]::Text,$f.think,$true,0,$null) }
    if ($f.doc) { $null=$w.Add([Fixture.ControlType]::Document,$f.doc,$true,0,$null) }
    foreach ($item in $f.sidebar) {
        $parent=$w.Add([Fixture.ControlType]::ListItem,$item.name,$true,$item.id,$null)
        $parent.Selected=$item.selected
        for ($level=1; $level -lt $item.depth; $level++) {
            $parent=$w.Add([Fixture.ControlType]::Text,'',$true,0,$parent)
        }
        $null=$w.Add([Fixture.ControlType]::StatusBar,$item.label,$true,0,$parent)
    }
    return $true
}

$cases = Read-FixtureJson "$work\frames.json"
$results = @{}
foreach ($case in $cases) {
    foreach ($name in 'status.json','diagnostic.json','monitor.log','heartbeat','monitor.pid','catalog-result.json','catalog-query.json') {
        [IO.File]::Delete("$work\logs\$name")
    }
    $script:index = -1
    [Fixture.AutomationElement]::BindCount = 0
    $script:trace = New-Object 'Collections.Generic.List[object]'
    $script:requests = New-Object 'Collections.Generic.List[object]'
    $script:waits = New-Object 'Collections.Generic.List[object]'
    $script:clock = 10000.0
    $script:frame = $null
    $script:codes = New-Object Collections.Queue
    $config = Read-FixtureJson "$work\config.example.json"
    $config.agentId = 'synthetic-agent'
    $config.catalogDb = "$work\fixture.db"
    if ($case.freshCatalog) { $config.catalogDb = "$work\fresh.db" }
    foreach ($prop in $case.config.PSObject.Properties) { $config.($prop.Name) = $prop.Value }
    $encoding = if ($case.bom) { [Text.Encoding]::UTF8 } else { $utf8 }
    [IO.File]::WriteAllText("$work\config.json", ($config | ConvertTo-Json -Depth 8), $encoding)
    & { . $monitor }
    $log = [IO.File]::ReadAllText("$work\logs\monitor.log")
    if ([regex]::Matches($log,'loop-error').Count -ne [int]$case.expectedErrors -or $log -match 'catalog-query-failed' -or $trace.Count -ne $case.frames.Count) {
        throw "Fixture $($case.name) failed: $log"
    }
    $results[$case.name] = @{
        frames=$trace.ToArray(); final=$requests.ToArray(); pidLeft=[IO.File]::Exists($PidPath)
        rootLeft=$null -ne $script:UiaRoot; cacheLeft=$script:TitleKindOrder.Count
        sessionsLeft=$Sessions.Count; log=$log; configBom=([IO.File]::ReadAllBytes("$work\config.json")[0] -eq 239)
    }
}
[IO.File]::WriteAllText("$work\traces.json", ($results | ConvertTo-Json -Compress -Depth 12), $utf8)
