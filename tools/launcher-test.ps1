# Runs a copy of the launcher's Debug build with all of its data inside run\launcher-test, presses buttons through
# UI Automation (no mouse or keyboard input), takes pictures of its own window, and checks that nothing of the paid PCL2
# (or of any other PCL) was touched.
#   launcher-test.ps1 -OutDir <dir> [-Launch] starts the Rust game too (single player) and closes it again.
param([Parameter(Mandatory)][string]$OutDir, [switch]$Launch, [int]$Dock = 3)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$build = Join-Path $root 'launcher\Plain Craft Launcher 2\bin\Debug\net10.0-windows'
$test = Join-Path $root 'run\launcher-test'
New-Item -ItemType Directory -Force $OutDir, $test | Out-Null
$script:fail = 0
function Assert-That([string]$name, [bool]$ok, [string]$note = '') {
    if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++ }
}

# Everything that belongs to another PCL: names, sizes and times must be the same afterwards.
$foreign = 'D:\game\pcl2\PCL', 'D:\game\pcl2\.minecraft\PCL.ini', "$env:APPDATA\PCL", "$env:APPDATA\PCLSE", "$env:APPDATA\.pclse", "$env:LOCALAPPDATA\PCLSE", 'C:\ProgramData\PCL'
function Get-Snapshot {
    $lines = foreach ($path in $foreign) {
        if (-not (Test-Path -LiteralPath $path)) { "$path none"; continue }
        Get-Item -LiteralPath $path -Force | ForEach-Object { if ($_.PSIsContainer) { Get-ChildItem -LiteralPath $_.FullName -Recurse -Force -File } else { $_ } } |
            ForEach-Object { '{0} {1} {2}' -f $_.FullName, $_.Length, $_.LastWriteTimeUtc.Ticks }
    }
    $lines += Get-ChildItem 'D:\game\pcl2\.minecraft\versions' -Directory | ForEach-Object { $_.FullName; Get-ChildItem -LiteralPath $_.FullName -Force | ForEach-Object { '{0} {1}' -f $_.FullName, $_.LastWriteTimeUtc.Ticks } }
    $lines
}
$paidRunning = [bool](Get-Process 'Plain Craft Launcher 2' -ErrorAction SilentlyContinue)
$before = Get-Snapshot

robocopy $build "$test\app" /MIR /XD PCLTrio RustGame /NFL /NDL /NJH /NJS /NP | Out-Null
foreach ($name in 'app\PCLTrio', 'shared', 'local', 'temp') { New-Item -ItemType Directory -Force "$test\$name" | Out-Null }
$utf8 = New-Object Text.UTF8Encoding($false)
# A test profile that has already answered the first-run questions.
[IO.File]::WriteAllText("$test\shared\config.v1.json", '{"SystemEula": true, "SeVersionNoticeDisabled": true}', $utf8)
[IO.File]::WriteAllText("$test\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`nUiDockPlacement: $Dock`n", $utf8)
[IO.File]::WriteAllText("$test\app\PCLTrio\rust.json", "{`"GameDir`": `"$(("$test\game") -replace '\\','\\')`", `"Width`": 960, `"Height`": 540}", $utf8)
# A copy of one real version's settings: they have to be taken over from "PCL" without changing that folder.
$name = 'server-recovered'; $real = "D:\game\pcl2\.minecraft\versions\$name"; $copy = "$test\app\.minecraft\versions\$name"
if (Test-Path $copy) { Remove-Item -LiteralPath $copy -Recurse -Force }
New-Item -ItemType Directory -Force "$copy\PCL" | Out-Null
Copy-Item -LiteralPath "$real\$name.json" $copy; Copy-Item "$real\PCL\*" "$copy\PCL"; [IO.File]::WriteAllBytes("$copy\$name.jar", [byte[]]@())
$env:PCL_PATH_SHARED = "$test\shared"; $env:PCL_PATH_LOCAL = "$test\local"; $env:PCL_PATH_TEMP = "$test\temp"
$env:PCL_DISABLE_DEBUG_HINT = '1'
$env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
if (-not ('Win.Shot' -as [type])) {
    Add-Type -Namespace Win -Name Shot -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint flags);
[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint p, out RECT r, uint f);
public struct RECT { public int L, T, R, B; }
'@
}
[void][Win.Shot]::SetProcessDPIAware()
function Get-Rect { $app.Refresh(); $r = New-Object Win.Shot+RECT; [void][Win.Shot]::GetWindowRect($app.MainWindowHandle, [ref]$r); $r }
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Shot+RECT
    [void][Win.Shot]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $bitmap = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T))
    $g = [Drawing.Graphics]::FromImage($bitmap); $dc = $g.GetHdc()
    [void][Win.Shot]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose()
    $bitmap.Save("$OutDir\$name.png"); $bitmap.Dispose()
}
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
function Find-Element([string]$property, [string]$value) {
    $app.Refresh()
    $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::"${property}Property"), $value))
}
function Wait-Element([string]$property, [string]$value, [int]$seconds = 10) {
    foreach ($i in 1..($seconds * 4)) { $e = Find-Element $property $value; if ($e -and -not $e.Current.IsOffscreen) { return $e }; Start-Sleep -Milliseconds 250 }
}
function Invoke-Button([string]$id) {
    $e = Wait-Element AutomationId $id
    if (-not $e) { return $false }
    $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); return $true
}
function Get-Label([string]$id) { $e = Find-Element AutomationId $id; if ($e) { $e.Current.Name } }

$game = $null
$app = Start-Process "$test\app\Plain Craft Launcher 2.exe" -PassThru
try {
    foreach ($i in 1..80) { $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -ne 0) { break }; Start-Sleep -Milliseconds 250 }
    Assert-That 'the launcher starts' (-not $app.HasExited -and $app.MainWindowHandle -ne 0)
    if (-not (Wait-Element AutomationId RustButton 20)) { Save-Picture 'no-shell'; throw 'the home page did not appear' }
    Start-Sleep 2; Save-Picture '1-java'
    Assert-That 'title' ((Get-Label BrandText) -eq 'PCL Trio') (Get-Label BrandText)
    Assert-That 'a version of PCL2 is listed' ((Get-Label InstanceNameText) -eq $name) (Get-Label InstanceNameText)
    $scale = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero).DpiX / 96
    $work = New-Object Win.Shot+RECT; [void][Win.Shot]::SystemParametersInfo(0x30, 0, [ref]$work, 0)
    $r = Get-Rect; $size = '{0:N0}x{1:N0}' -f (($r.R - $r.L) / $scale), (($r.B - $r.T) / $scale)
    Assert-That 'the window opens at 1240 x 800' ([Math]::Abs(($r.R - $r.L) / $scale - 1240) -lt 2 -and [Math]::Abs(($r.B - $r.T) / $scale - 800) -lt 2) $size
    $close = (Find-Element AutomationId CloseButton).Current.BoundingRectangle; $nav = (Find-Element AutomationId DockTools).Current.BoundingRectangle
    if ($Dock -eq 3) { Assert-That 'the navigation is in the title bar, with labels' ([Math]::Abs(($nav.Top + $nav.Bottom) - ($close.Top + $close.Bottom)) -lt 6 * $scale -and $nav.Width -gt 60 * $scale) "$([int]($nav.Width / $scale)) wide" } else { Assert-That "navigation place $Dock" ($nav.Top -gt $close.Bottom -and $nav.Width -lt 60 * $scale) }
    [void](Invoke-Button MaximizeButton); Start-Sleep 1; $r = Get-Rect; Save-Picture '6-maximized'
    Assert-That 'maximized: the work area, the taskbar stays visible' ([Win.Shot]::IsZoomed($app.MainWindowHandle) -and $r.L -eq $work.L -and $r.T -eq $work.T -and $r.R -eq $work.R -and $r.B -eq $work.B) "$($r.L),$($r.T) $($r.R),$($r.B)"
    [void](Invoke-Button MaximizeButton); Start-Sleep 1; $r = Get-Rect
    Assert-That 'restored to the old size' (-not [Win.Shot]::IsZoomed($app.MainWindowHandle) -and [Math]::Abs(($r.R - $r.L) / $scale - 1240) -lt 2)
    foreach ($page in 'DockDownload', 'DockLan', 'DockSkinLibrary', 'DockSetup', 'DockTools') { [void](Invoke-Button $page); Start-Sleep -Milliseconds 1500; Save-Picture "7-$page" }
    [void](Invoke-Button DockLaunch); Start-Sleep 1
    [void][Win.Shot]::SetWindowPos($app.MainWindowHandle, [IntPtr]::Zero, 0, 0, [int](810 * $scale), [int](470 * $scale), 0x16); Start-Sleep 1; Save-Picture '8-smallest'
    $nav = (Find-Element AutomationId DockTools).Current.BoundingRectangle; $account = (Find-Element AutomationId AccountChip).Current.BoundingRectangle
    Assert-That 'smallest window: nothing overlaps in the title bar' ($nav.Right -le $account.Left -or $nav.Top -gt $account.Bottom)
    [void][Win.Shot]::SetWindowPos($app.MainWindowHandle, [IntPtr]::Zero, 0, 0, [int](1240 * $scale), [int](800 * $scale), 0x16); Start-Sleep 1
    [void](Invoke-Button RustButton); Start-Sleep 2; Save-Picture '2-rust'
    Assert-That 'the Rust edition is shown' ((Get-Label InstanceNameText) -eq 'Minecraft 26.3 (Rust)') (Get-Label InstanceNameText)
    Assert-That 'client and resources are found by themselves' ((Get-Label InstanceDescriptionText) -eq 'Horizon') (Get-Label InstanceDescriptionText)
    [void](Invoke-Button InstanceSettingsButton); Start-Sleep 3; Save-Picture '3-settings'
    Assert-That 'the settings page opens' ([bool](Find-Element AutomationId TextServer))
    [void](Invoke-Button BackButton); Start-Sleep 1
    [void](Invoke-Button BedrockButton); Start-Sleep 2
    Assert-That 'Bedrock still works' ((Get-Label LaunchButtonText) -eq '启动基岩版') (Get-Label LaunchButtonText)
    [void](Invoke-Button JavaButton); Start-Sleep 1
    Assert-That 'Java still works' ((Get-Label InstanceNameText) -eq $name) (Get-Label InstanceNameText)
    [void](Invoke-Button RustButton); Start-Sleep 1
    Assert-That 'the choice is remembered' ((Get-Content "$test\app\PCLTrio\rust.json" -Raw | ConvertFrom-Json).Selected)
    if ($Launch) {
        [void](Invoke-Button LaunchButton); Start-Sleep -Milliseconds 600; Save-Picture '4-starting'
        foreach ($i in 1..240) {
            $game = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($app.Id) AND Name='horizon-client.exe'" | Select-Object -First 1
            if ($game -and (Get-Process -Id $game.ProcessId -ErrorAction SilentlyContinue).MainWindowHandle -ne 0) { break }; Start-Sleep -Milliseconds 250
        }
        Assert-That 'the game opens its window' ([bool]$game -and (Get-Process -Id $game.ProcessId).MainWindowHandle -ne 0)
        Assert-That 'single player without an account' ($game.CommandLine -match '--developer-single-player' -and $game.CommandLine -notmatch 'session')
        Start-Sleep 5; Save-Picture '5-running'
        Assert-That 'the button says it is running' ((Get-Label LaunchButtonText) -eq '正在运行') (Get-Label LaunchButtonText)
        Assert-That 'the game writes its log' (Test-Path "$test\game\logs\latest.log")
        # The launcher goes first: the game must survive it.
        [void]$app.CloseMainWindow(); [void]$app.WaitForExit(15000)
        Assert-That 'the launcher closes' $app.HasExited
        Start-Sleep 8
        Assert-That 'the game keeps running without the launcher' ([bool](Get-Process -Id $game.ProcessId -ErrorAction SilentlyContinue))
    }
} finally {
    if (-not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(8000)) { Stop-Process -Id $app.Id -Force } }
    if ($game) { $p = Get-Process -Id $game.ProcessId -ErrorAction SilentlyContinue; if ($p) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(10000)) { Stop-Process -Id $p.Id -Force } } }
}
$old = Get-Content -LiteralPath "$real\PCL\Setup.ini" -Encoding UTF8 | Where-Object { $_ -match '^VersionArgumentIndieV2:' } | ForEach-Object { ($_ -split ':', 2)[1].Trim() }
$new = if (Test-Path "$copy\PCLTrio\config.v1.yml") { Get-Content "$copy\PCLTrio\config.v1.yml" -Encoding UTF8 | Where-Object { $_ -match '^VersionArgumentIndieV2:' } | ForEach-Object { ($_ -split ':', 2)[1].Trim(" '`"") } }
Assert-That 'its settings are taken over' ($old -and $old -eq $new) "VersionArgumentIndieV2: PCL2 '$old', PCL Trio '$new'"
$same = @(Compare-Object (Get-ChildItem "$real\PCL" | Get-FileHash | ForEach-Object Hash) (Get-ChildItem "$copy\PCL" | Get-FileHash | ForEach-Object Hash)).Count -eq 0
Assert-That 'the PCL folder it read them from is unchanged' $same
$different = @(Compare-Object $before (Get-Snapshot))
if ($paidRunning) { 'note: a PCL was already running, its own files may change by themselves' }
Assert-That 'nothing of the other PCLs was touched' ($different.Count -eq 0) (($different | Select-Object -First 5 | ForEach-Object { $_.InputObject }) -join '; ')
Get-ChildItem "$test\app\PCLTrio\Log" -Filter *.log -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 |
    ForEach-Object { Get-Content $_.FullName -Encoding UTF8 } | Select-String 'Exception|\[Rust\]|\[Update\]|崩溃' | Select-Object -First 25 | ForEach-Object { '      | ' + $_.Line }
"failed checks: $script:fail"
exit $script:fail
