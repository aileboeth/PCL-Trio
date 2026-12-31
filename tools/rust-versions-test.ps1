# Installs a second Minecraft version of the Rust edition from the version list, next to the first one: own folders, the
# old settings come along, the game starts, it can be deleted, and nothing of the first version is touched.
#   rust-versions-test.ps1 -Folder <test folder> -OutDir <pictures> -Id 26.4.1 -Build 26.4.1-1 -Package <zip> -Manifest <sha1> [-Assets <.minecraft to copy from>] [-KeepInstalled]
# The list comes from a test copy with a higher revision; the archive is put in place instead of downloading it.
param([Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$OutDir, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Build,
    [Parameter(Mandatory)][string]$Package, [Parameter(Mandatory)][string]$Manifest, [string]$Assets = '', [switch]$KeepInstalled)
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
    [void][Win.Ins]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $b.Save("$OutDir\versions-$name.png"); $b.Dispose()
}
function Get-Game { Get-CimInstance Win32_Process -Filter "Name='horizon-client.exe'" | Where-Object { $_.ExecutablePath -like "$Folder*" } | Select-Object -First 1 }
function Wait-Game([int]$seconds) {
    foreach ($i in 1..($seconds * 2)) { $g = Get-Game; if ($g -and (Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue).MainWindowHandle -ne 0) { return $true }; if ($app.HasExited) { return $false }; Start-Sleep -Milliseconds 500 }
    return $false
}
function Stop-Game { $g = Get-Game; if ($g) { $p = Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue; if ($p) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(8000)) { Stop-Process -Id $p.Id -Force } } } }

$source = "$root\launcher\Plain Craft Launcher 2"
robocopy "$source\bin\Debug\net10.0-windows" "$Folder\app" /MIR /XD PCLTrio RustGame "RustGame-$Id" .minecraft rust /NFL /NDL /NJH /NJS /NP | Out-Null
foreach ($n in 'app\PCLTrio', 'shared', 'local', 'app\rust', 'app\RustGame', "app\RustGame-$Id", 'temp') { if (Test-Path "$Folder\$n") { Remove-Item -LiteralPath "$Folder\$n" -Recurse -Force } }
foreach ($n in 'app\PCLTrio', 'shared', 'local', 'temp', 'app\.minecraft\versions', 'app\RustGame', 'app\rust') { New-Item -ItemType Directory -Force "$Folder\$n" | Out-Null }
$utf8 = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText("$Folder\shared\config.v1.json", '{"SystemEula": true, "SeVersionNoticeDisabled": true}', $utf8)
[IO.File]::WriteAllText("$Folder\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`n", $utf8)
[IO.File]::WriteAllText("$Folder\app\PCLTrio\rust.json", '{"Selected": true, "Width": 960, "Height": 540}', $utf8)
[IO.File]::WriteAllText("$Folder\app\RustGame\options.txt", "version:5023`nrenderDistance:9`nkey_key.drop:key.keyboard.g`n", $utf8)
$list = Get-Content "$source\rust-versions.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$list.revision = 1000
$entry = [pscustomobject]@{ id = $Id; build = $Build; sha256 = (Get-FileHash $Package).Hash.ToLower(); size = (Get-Item $Package).Length; manifest = $Manifest; java = 25; launcher = 0; description = 'test' }
$bad = $entry.PSObject.Copy(); $bad.id = 'bad\name'
$list.versions = @($list.versions | Where-Object { $_.id -ne $Id }) + $entry + $bad
[IO.File]::WriteAllText("$Folder\app\PCLTrio\rust-versions.json", ($list | ConvertTo-Json -Depth 5), $utf8)
if ($Assets) { foreach ($n in 'assets', 'libraries') { robocopy "$Assets\$n" "$Folder\app\.minecraft\$n" /E /MT:16 /NFL /NDL /NJH /NJS /NP | Out-Null } }
Copy-Item -LiteralPath $Package "$Folder\temp"
$own = "$Folder\app\rust\versions\$Id"; $data = "$Folder\app\RustGame-$Id"
# Presses the button of a question, not the one with the same text on a version's card.
function Invoke-Answer([string]$name) {
    Start-Sleep 1
    $condition = New-Object Windows.Automation.PropertyCondition ($A::NameProperty), $name
    foreach ($e in $A::FromHandle($app.MainWindowHandle).FindAll($S::Descendants, $condition)) {
        $x = $e
        foreach ($i in 1..4) {
            if (-not $x -or $x.Current.AutomationId -like 'Rust*') { break }
            if (Invoke-Element $x) { return $true }
            $x = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($x)
        }
    }
    return $false
}

$env:PCL_PATH_SHARED = "$Folder\shared"; $env:PCL_PATH_LOCAL = "$Folder\local"; $env:PCL_PATH_TEMP = "$Folder\temp"
$env:PCL_DISABLE_DEBUG_HINT = '1'; $env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'; $env:PCL_TRIO_TEST_NO_ACCOUNT = '1'
$watch = [Diagnostics.Stopwatch]::StartNew()
$app = Start-Process "$Folder\app\Plain Craft Launcher 2.exe" -PassThru
try {
    Assert-That 'starts' ([bool](Wait-Element AutomationId LaunchButton 25)) -Need
    [void](Invoke-Element (Wait-Element AutomationId InstanceSettingsButton))
    Assert-That 'the new version is offered' ([bool](Wait-Element AutomationId "Rust${Id}安装")) -Need
    Assert-That 'a wrong entry is not' (-not (Find-Element AutomationId 'Rustbad\name安装'))
    Start-Sleep 1; Save-Picture '1-list'
    [void](Invoke-Element (Wait-Element AutomationId "Rust${Id}安装")); Start-Sleep 1; Save-Picture '2-question'
    Assert-That 'asks first' (Invoke-Answer '安装') -Need
    foreach ($i in 1..100) { if (Test-Path "$own\version.txt") { break }; Start-Sleep -Milliseconds 300 }
    Assert-That 'unpacked into its own folder' (Test-Path "$own\version.txt") "$([int]$watch.Elapsed.TotalSeconds) s" -Need
    Start-Sleep 2; Save-Picture '3-installing'
    foreach ($i in 1..800) { if (Test-Path "$own\resources-complete.txt") { break }; Start-Sleep -Milliseconds 300 }
    Assert-That 'the resources are made' (Test-Path "$own\resources-complete.txt") "$([int]$watch.Elapsed.TotalSeconds) s" -Need
    Start-Sleep 1; Save-Picture '4-installed'
    Assert-That 'it is the selected one' ((Get-Content "$Folder\app\PCLTrio\rust.json" -Raw | ConvertFrom-Json).Version -eq $Id)
    Assert-That 'the first version is untouched' (-not (Test-Path "$Folder\app\rust\horizon-client.exe"))
    [void](Invoke-Element (Wait-Element AutomationId BackButton)); Start-Sleep 1
    Assert-That 'the home page names it' ((Get-Label InstanceNameText) -eq "Minecraft $Id (Rust)") (Get-Label InstanceNameText)
    [void](Invoke-Element (Wait-Element AutomationId LaunchButton))
    Assert-That 'the game opens' (Wait-Game 90) "$([int]$watch.Elapsed.TotalSeconds) s"
    Start-Sleep 6; Save-Picture '5-running'
    Stop-Game; Start-Sleep 2
    $options = if (Test-Path "$data\options.txt") { Get-Content "$data\options.txt" }
    Assert-That 'keys and settings came along' ($options -contains 'key_key.drop:key.keyboard.g' -and $options -contains 'renderDistance:9')
    $log = if (Test-Path "$data\logs\latest.log") { Get-Content "$data\logs\latest.log" -Encoding UTF8 }
    $log | Select-String 'mod|ERROR|panick' | Select-Object -First 30 | ForEach-Object { $l = $_.Line; '      | ' + $l.Substring(0, [Math]::Min(210, $l.Length)) }
    if ($KeepInstalled) { return }
    [void](Invoke-Element (Wait-Element AutomationId InstanceSettingsButton)); [void](Invoke-Element (Wait-Element AutomationId "Rust${Id}删除"))
    Start-Sleep 1; Save-Picture '6-delete'
    Assert-That 'asks before deleting' (Invoke-Answer '删除'); Start-Sleep 3
    Assert-That 'deleted, the worlds and settings stay' (-not (Test-Path $own) -and (Test-Path "$data\options.txt"))
    Save-Picture '7-deleted'
} finally {
    Stop-Game
    if (-not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(8000)) { Stop-Process -Id $app.Id -Force } }
    Get-ChildItem "$Folder\app\PCLTrio\Log" -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { Get-Content $_.FullName -Encoding UTF8 } |
        Select-String '\[Rust\]|安装 Rust' | Select-Object -Last 20 | ForEach-Object { $l = $_.Line; '      | ' + $l.Substring(0, [Math]::Min(220, $l.Length)) }
    "failed checks: $script:fail, $([int]$watch.Elapsed.TotalSeconds) s"
}
exit $script:fail
