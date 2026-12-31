# Installs the Rust edition from the home page like a new user, in a folder outside pcl-trio (so nothing is found by itself):
# cancel, continue, repair missing game files, start the game, then update an older client.
#   rust-install-test.ps1 -Folder <empty test folder> -OutDir <pictures> [-Package <zip>] [-Assets <.minecraft to copy from>]
# -Package puts the archive in place instead of downloading it (before a release exists). Needs the Debug build: only that
# one accepts PCL_TRIO_TEST_NO_ACCOUNT, because no test account exists.
param([Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$OutDir, [string]$Package = '', [string]$Assets = '')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
if ((Test-Path $Folder) -and -not (Test-Path "$Folder\trio-test-folder")) { throw "$Folder exists and is not a test folder" }
New-Item -ItemType Directory -Force $OutDir, $Folder | Out-Null; [IO.File]::WriteAllText("$Folder\trio-test-folder", '')
$app = $null; $script:fail = 0
function Assert-That([string]$name, [bool]$ok, [string]$note = '', [switch]$Need) { if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++; if ($Need) { Save-Picture 'failed'; throw "cannot go on after: $name" } } }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace Win -Name Ins -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
public struct RECT { public int L, T, R, B; }
'@
[void][Win.Ins]::SetProcessDPIAware()
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
function Find-Element([string]$property, [string]$value) {
    $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -eq 0) { return }
    try { $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::"${property}Property"), $value)) } catch { }
}
function Wait-Element([string]$property, [string]$value, [int]$seconds = 12) {
    foreach ($i in 1..($seconds * 5)) { $e = Find-Element $property $value; if ($e -and -not $e.Current.IsOffscreen) { return $e }; Start-Sleep -Milliseconds 200 }
}
function Invoke-Element($e) { if (-not $e) { return $false }; try { $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); return $true } catch { return $false } }
function Invoke-Named([string]$name, [int]$seconds = 8) {
    # A dialog button may be a text inside a button without a name: go up until something can be pressed.
    $e = Wait-Element Name $name $seconds
    foreach ($i in 1..4) { if (-not $e) { return $false }; if (Invoke-Element $e) { return $true }; $e = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($e) }
    return $false
}
function Get-Label([string]$id) { $e = Find-Element AutomationId $id; if ($e) { $e.Current.Name } }
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Ins+RECT; [void][Win.Ins]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $b = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T)); $g = [Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
    [void][Win.Ins]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $b.Save("$OutDir\install-$name.png"); $b.Dispose()
}
function Get-Game { Get-CimInstance Win32_Process -Filter "Name='horizon-client.exe'" | Where-Object { $_.ExecutablePath -like "$Folder*" } | Select-Object -First 1 }
function Wait-Game([int]$seconds) {
    foreach ($i in 1..($seconds * 2)) { $g = Get-Game; if ($g -and (Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue).MainWindowHandle -ne 0) { return $true }; if ($app.HasExited -or ($i % 10 -eq 0 -and (Get-Label LaunchButtonText) -eq '安装 Rust 版' -and (Find-Element AutomationId LaunchButton).Current.IsEnabled -and -not (Get-Process horizon-prepare -ErrorAction SilentlyContinue) -and $i -gt 20 -and -not (Test-Path "$Folder\app\rust\.files"))) { return $false }; Start-Sleep -Milliseconds 500 }
    return $false
}
function Stop-Game { $g = Get-Game; if ($g) { $p = Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue; if ($p) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(8000)) { Stop-Process -Id $p.Id -Force } } } }

$build = "$root\launcher\Plain Craft Launcher 2\bin\Debug\net10.0-windows"
robocopy $build "$Folder\app" /MIR /XD PCLTrio RustGame .minecraft rust /NFL /NDL /NJH /NJS /NP | Out-Null
foreach ($n in 'app\PCLTrio', 'shared', 'local', 'app\rust', 'app\RustGame', 'temp') { if (Test-Path "$Folder\$n") { Remove-Item -LiteralPath "$Folder\$n" -Recurse -Force } }
foreach ($n in 'app\PCLTrio', 'shared', 'local', 'temp', 'app\.minecraft\versions') { New-Item -ItemType Directory -Force "$Folder\$n" | Out-Null }
$utf8 = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText("$Folder\shared\config.v1.json", '{"SystemEula": true, "SeVersionNoticeDisabled": true}', $utf8)
[IO.File]::WriteAllText("$Folder\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`n", $utf8)
[IO.File]::WriteAllText("$Folder\app\PCLTrio\rust.json", '{"Selected": true, "Width": 960, "Height": 540}', $utf8)
if ($Assets) { foreach ($n in 'assets', 'libraries') { robocopy "$Assets\$n" "$Folder\app\.minecraft\$n" /E /MT:16 /NFL /NDL /NJH /NJS /NP | Out-Null } }
if ($Package) { Copy-Item -LiteralPath $Package "$Folder\temp" }
# Damage the copy: files that are gone and one with wrong contents of the right size.
# Only files 26.3 uses: the copied folder may hold other versions' files, which nobody repairs.
$index = "$Folder\app\.minecraft\assets\indexes\34.json"; $needed = New-Object 'Collections.Generic.HashSet[string]'
if (Test-Path $index) { (Get-Content $index -Raw -Encoding UTF8 | ConvertFrom-Json).objects.PSObject.Properties | ForEach-Object { [void]$needed.Add($_.Value.hash) } }
$objects = @(Get-ChildItem "$Folder\app\.minecraft\assets\objects" -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $needed.Contains($_.Name) } | Select-Object -First 400)
if ($objects.Count -eq 400) { $objects[0..39] | Remove-Item; $bytes = New-Object byte[] $objects[300].Length; [IO.File]::WriteAllBytes($objects[300].FullName, $bytes) }

$env:PCL_PATH_SHARED = "$Folder\shared"; $env:PCL_PATH_LOCAL = "$Folder\local"; $env:PCL_PATH_TEMP = "$Folder\temp"
$env:PCL_DISABLE_DEBUG_HINT = '1'; $env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'; $env:PCL_TRIO_TEST_NO_ACCOUNT = '1'
$watch = [Diagnostics.Stopwatch]::StartNew()
$app = Start-Process "$Folder\app\Plain Craft Launcher 2.exe" -PassThru
try {
    Assert-That 'starts' ([bool](Wait-Element AutomationId LaunchButton 25))
    Assert-That 'offers to install' ((Get-Label LaunchButtonText) -eq '安装 Rust 版') "$(Get-Label LaunchButtonText) / $(Get-Label InstanceDescriptionText)"
    [void](Invoke-Element (Wait-Element AutomationId LaunchButton)); Start-Sleep 1; Save-Picture '1-question'
    Assert-That 'asks first' (Invoke-Named '安装') -Need
    foreach ($i in 1..500) { if (Test-Path "$Folder\app\rust\version.txt") { break }; Start-Sleep -Milliseconds 300 }
    Assert-That 'the client is unpacked' (Test-Path "$Folder\app\rust\version.txt") "$([int]$watch.Elapsed.TotalSeconds) s" -Need
    Start-Sleep 1; Save-Picture '2-progress'
    # Cancel while the resources are half made: they look usable by then.
    foreach ($i in 1..1200) { if ((Test-Path "$Folder\app\rust\resources\asset-index.json") -and (Test-Path "$Folder\app\rust\resources\assets")) { break }; Start-Sleep -Milliseconds 200 }
    Save-Picture '3-preparing'
    Assert-That 'can be cancelled' (Invoke-Element (Wait-Element AutomationId LaunchButton)); Start-Sleep 3
    Assert-That 'half made resources do not count' ((Get-Label LaunchButtonText) -eq '安装 Rust 版') (Get-Label LaunchButtonText) -Need
    Assert-That 'nothing keeps running' (-not (Get-Game) -and -not (Get-Process horizon-prepare -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Folder*" }))
    [void](Invoke-Element (Wait-Element AutomationId LaunchButton)); [void](Invoke-Named '安装')
    Assert-That 'continues, then the game opens' (Wait-Game 240) "$([int]$watch.Elapsed.TotalSeconds) s" -Need
    Start-Sleep 4; Save-Picture '4-running'
    Assert-That 'files needed only for preparing are gone' (-not (Test-Path "$Folder\app\rust\.files") -and -not (Test-Path "$Folder\app\rust\.local"))
    Assert-That 'the damaged copy was repaired' ($objects.Count -ne 400 -or (Get-FileHash $objects[300].FullName -Algorithm SHA1).Hash -eq $objects[300].Name)
    Stop-Game; Start-Sleep 2

    # An older client: updated on the next start without questions, the resources stay.
    [IO.File]::WriteAllText("$Folder\app\rust\version.txt", '26.3-0'); $made = (Get-Item "$Folder\app\rust\resources").CreationTimeUtc
    if ($Package) { Copy-Item -LiteralPath $Package "$Folder\temp" -Force }
    [void](Invoke-Element (Wait-Element AutomationId LaunchButton))
    Assert-That 'an older client is updated and started' ((Wait-Game 90) -and [IO.File]::ReadAllText("$Folder\app\rust\version.txt") -ne '26.3-0')
    Assert-That 'without making the resources again' ((Get-Item "$Folder\app\rust\resources").CreationTimeUtc -eq $made)
    Stop-Game
} finally {
    Stop-Game
    if (-not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(8000)) { Stop-Process -Id $app.Id -Force } }
}
Get-ChildItem "$Folder\app\PCLTrio\Log" -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { Get-Content $_.FullName -Encoding UTF8 } |
    Select-String '\[Rust\]|\[Update\]|安装 Rust' | Select-Object -Last 25 | ForEach-Object { $l = $_.Line; '      | ' + $l.Substring(0, [Math]::Min(200, $l.Length)) }
"failed checks: $script:fail, $([int]$watch.Elapsed.TotalSeconds) s"
exit $script:fail
