# Unusual situations in the launcher, one group per run so several can run side by side:
#   launcher-edge-test.ps1 -Group files|window|rust|pages|settings -OutDir <dir>
# Uses a copy of the Debug build with all data inside run\launcher-edge-<group>, driven through UI Automation only.
param([Parameter(Mandatory)][ValidateSet('files', 'window', 'rust', 'pages', 'settings')][string]$Group, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
$test = "$root\run\launcher-edge-$Group"
New-Item -ItemType Directory -Force $OutDir, $test | Out-Null
$script:fail = 0
function Assert-That([string]$name, [bool]$ok, [string]$note = '') { if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++ } }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace Win -Name Lib -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int cmd);
public struct RECT { public int L, T, R, B; }
'@
[void][Win.Lib]::SetProcessDPIAware()
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
$utf8 = New-Object Text.UTF8Encoding($false)
$game = "$test\game" -replace '\\', '\\'

robocopy "$root\launcher\Plain Craft Launcher 2\bin\Debug\net10.0-windows" "$test\app" /MIR /XD PCLTrio RustGame .minecraft /NFL /NDL /NJH /NJS /NP | Out-Null
function New-Profile([string]$yaml = '', [string]$rust = '', [string]$shared = '') {
    foreach ($n in 'app\PCLTrio', 'shared', 'local') { if (Test-Path "$test\$n") { Remove-Item -LiteralPath "$test\$n" -Recurse -Force } }
    foreach ($n in 'app\PCLTrio', 'shared', 'local', 'temp') { New-Item -ItemType Directory -Force "$test\$n" | Out-Null }
    [IO.File]::WriteAllText("$test\shared\config.v1.json", ('{"SystemEula": true, "SeVersionNoticeDisabled": true' + $shared + '}'), $utf8)
    [IO.File]::WriteAllText("$test\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`n$yaml", $utf8)
    if ($rust) { [IO.File]::WriteAllText("$test\app\PCLTrio\rust.json", $rust, $utf8) }
}
$env:PCL_PATH_SHARED = "$test\shared"; $env:PCL_PATH_LOCAL = "$test\local"; $env:PCL_PATH_TEMP = "$test\temp"
$env:PCL_DISABLE_DEBUG_HINT = '1'; $env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'
function Start-Launcher {
    $script:app = Start-Process "$test\app\Plain Craft Launcher 2.exe" -PassThru
    foreach ($i in 1..100) { $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -ne 0) { break }; Start-Sleep -Milliseconds 250 }
}
function Stop-Launcher { if ($app -and -not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(8000)) { Stop-Process -Id $app.Id -Force; $script:forced = $true } } }
function Find-Element([string]$property, [string]$value) {
    $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -eq 0) { return }
    try { $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::"${property}Property"), $value)) } catch { }
}
function Wait-Element([string]$property, [string]$value, [int]$seconds = 12) {
    foreach ($i in 1..($seconds * 4)) { $e = Find-Element $property $value; if ($e -and -not $e.Current.IsOffscreen) { return $e }; Start-Sleep -Milliseconds 250 }
}
function Invoke-Button([string]$id, [string]$by = 'AutomationId') {
    $e = Wait-Element $by $id 6; if (-not $e) { return $false }
    try { $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); return $true } catch { return $false }
}
function Get-Label([string]$id) { $e = Find-Element AutomationId $id; if ($e) { $e.Current.Name } }
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Lib+RECT; [void][Win.Lib]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $b = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T)); $g = [Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
    [void][Win.Lib]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $b.Save("$OutDir\$Group-$name.png"); $b.Dispose()
}
function Get-Game { Get-CimInstance Win32_Process -Filter "Name='horizon-client.exe'" | Where-Object { $_.CommandLine -like "*launcher-edge-$Group*" } }
function Stop-Game { foreach ($g in Get-Game) { $p = Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue; if ($p) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(6000)) { Stop-Process -Id $p.Id -Force } } } }
function Test-Home([string]$name) { Assert-That $name ([bool](Wait-Element AutomationId LaunchButton 25)) }

try {
    switch ($Group) {
        'files' {
            foreach ($case in @(
                    @('empty rust.json', ' '), @('broken rust.json', '{"Client": "'), @('null values', '{"Client": null, "Resources": null, "GameDir": null, "Server": null, "Selected": true}'),
                    @('impossible size', ('{"Selected": true, "Width": 0, "Height": -5, "GameDir": "' + $game + '"}')), @('a client that is gone', '{"Selected": true, "Client": "Z:\\none\\horizon-client.exe"}'),
                    @('invalid folder', '{"Selected": true, "GameDir": "D:\\a|b<>\\x"}'))) {
                New-Profile '' $case[1]; Start-Launcher; Test-Home "starts with $($case[0])"
                if ($case[0] -eq 'a client that is gone') { Assert-That 'says that the client is missing' ((Get-Label InstanceDescriptionText) -eq '没有找到客户端') (Get-Label InstanceDescriptionText); [void](Invoke-Button LaunchButton); Assert-That 'start opens the settings instead' ([bool](Wait-Element AutomationId TextServer 6)) }
                if ($case[0] -eq 'impossible size') { [void](Invoke-Button InstanceSettingsButton); $w = Wait-Element AutomationId TextWidth 6; $v = if ($w) { $w.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value }; Assert-That 'the impossible size is replaced' ([int]$v -ge 320) "width $v" }
                Stop-Launcher
            }
        }
        'window' {
            New-Profile; Start-Launcher; Test-Home 'starts'
            [void](Invoke-Button MaximizeButton); Start-Sleep 1
            [void][Win.Lib]::ShowWindowAsync($app.MainWindowHandle, 6); Start-Sleep 1; Assert-That 'minimized' ([Win.Lib]::IsIconic($app.MainWindowHandle))
            [void][Win.Lib]::ShowWindowAsync($app.MainWindowHandle, 9); Start-Sleep 1; Assert-That 'restored as maximized' ([Win.Lib]::IsZoomed($app.MainWindowHandle))
            $handle = $app.MainWindowHandle
            $second = Start-Process "$test\app\Plain Craft Launcher 2.exe" -PassThru; $ended = $second.WaitForExit(15000)
            Assert-That 'a second start only shows the first window' ($ended -and [Win.Lib]::IsZoomed($handle))
            if (-not $ended) { Stop-Process -Id $second.Id -Force }
            Stop-Launcher; Start-Launcher; Test-Home 'starts again'; Start-Sleep 2; Save-Picture 'reopened'
            Assert-That 'maximized is remembered' ([Win.Lib]::IsZoomed($app.MainWindowHandle))
            [void](Invoke-Button MaximizeButton); Start-Sleep 1; $r = New-Object Win.Lib+RECT; [void][Win.Lib]::GetWindowRect($app.MainWindowHandle, [ref]$r); $scale = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero).DpiX / 96
            Assert-That 'and goes back to the normal size' ([Math]::Abs(($r.R - $r.L) / $scale - 1240) -lt 3) "$([int](($r.R - $r.L) / $scale)) wide"
            Stop-Launcher
            New-Profile "WindowWidth: 900`nWindowHeight: 550`n"; Start-Launcher; Test-Home 'starts with the old size saved'; [void][Win.Lib]::GetWindowRect($app.MainWindowHandle, [ref]$r)
            Assert-That 'the old default becomes the new one' ([Math]::Abs(($r.R - $r.L) / $scale - 1240) -lt 3); Stop-Launcher
            New-Profile "WindowWidth: 9000`nWindowHeight: 9000`n"; Start-Launcher; Test-Home 'starts with a huge size saved'; [void][Win.Lib]::GetWindowRect($app.MainWindowHandle, [ref]$r)
            Assert-That 'never larger than the screen' (($r.R - $r.L) / $scale -le 1710 -and ($r.B - $r.T) / $scale -le 1022); Stop-Launcher
            # The classic UI, from a maximized window
            New-Profile "WindowMaximized: true`nUiShellLegacy: true`n"
            Copy-Item "$root\launcher\LegacyLauncher\bin\Debug\net10.0-windows\PCL-Symbio-Legacy.dll" "$test\app" -Force
            Start-Launcher; Start-Sleep 6; $app.Refresh(); Save-Picture 'classic'
            Assert-That 'the classic UI starts' (-not $app.HasExited -and -not (Find-Element AutomationId DockTools)); Stop-Launcher
        }
        'rust' {
            New-Profile '' ('{"Selected": true, "GameDir": "' + $game + '", "Width": 640, "Height": 360}'); Start-Launcher; Test-Home 'starts in the Rust edition'
            Assert-That 'the last edition is remembered' ((Get-Label InstanceNameText) -eq 'Minecraft 26.3 (Rust)') (Get-Label InstanceNameText)
            # The real game opens its window in under a second, so a stand-in that never opens one is cancelled here.
            Stop-Launcher; New-Item -ItemType Directory -Force "$test\slow" | Out-Null
            if (-not (Test-Path "$test\slow\horizon-client.exe")) { powershell -NoProfile -Command "Add-Type -OutputType WindowsApplication -OutputAssembly '$test\slow\horizon-client.exe' -TypeDefinition 'class P { static void Main() { System.Threading.Thread.Sleep(60000); } }'" }
            $resources = "$root\horizon\.local\horizon-client\26.3" -replace '\\', '\\'; $slow = "$test\slow\horizon-client.exe" -replace '\\', '\\'
            New-Profile '' ('{"Selected": true, "GameDir": "' + $game + '", "Client": "' + $slow + '", "Resources": "' + $resources + '"}'); Start-Launcher; Test-Home 'starts with the stand-in'
            [void](Invoke-Button LaunchButton); Start-Sleep 2; $seen = Get-Label LaunchButtonText; $ran = [bool](Get-Game); Save-Picture 'starting'
            Assert-That 'a start can be cancelled' ($ran -and $seen -eq '取消启动') $seen
            [void](Invoke-Button LaunchButton); Start-Sleep 2
            Assert-That 'cancelling ends the game' (-not (Get-Game)); Assert-That 'and it can be started again' ((Get-Label LaunchButtonText) -eq '启动 Rust 版') (Get-Label LaunchButtonText)
            Assert-That 'cancelling is no crash' (-not (Find-Element Name 'Rust 版异常退出'))
            Stop-Launcher; Stop-Game
            New-Profile '' ('{"Selected": true, "GameDir": "' + $game + '", "Width": 640, "Height": 360}'); Start-Launcher; Test-Home 'starts with the real game again'
            [void](Invoke-Button LaunchButton); foreach ($i in 1..80) { if ((Get-Label LaunchButtonText) -eq '正在运行') { break }; Start-Sleep -Milliseconds 250 }
            Assert-That 'second start works' ((Get-Label LaunchButtonText) -eq '正在运行') (Get-Label LaunchButtonText)
            [void](Invoke-Button JavaButton); Start-Sleep 1; Assert-That 'Java stays usable while the Rust game runs' ((Get-Label LaunchButtonText) -ne '正在运行') (Get-Label LaunchButtonText)
            [void](Invoke-Button RustButton); Start-Sleep 1
            $g = Get-Game | Select-Object -First 1; Stop-Process -Id $g.ProcessId -Force; Start-Sleep 2; Save-Picture 'killed'
            Assert-That 'a crash is reported' ([bool](Find-Element Name 'Rust 版异常退出'))
            # A notification may be open too, and its button has the same name: press the one that is directly in the window.
            foreach ($e in $A::FromHandle($app.MainWindowHandle).FindAll($S::Children, (New-Object Windows.Automation.PropertyCondition ($A::NameProperty), '关闭'))) { $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
            Start-Sleep 1; Assert-That 'the crash message can be closed' (-not (Find-Element Name 'Rust 版异常退出'))
            Assert-That 'after a crash it can be started again' ((Get-Label LaunchButtonText) -eq '启动 Rust 版') (Get-Label LaunchButtonText)
            [void](Invoke-Button LaunchButton); foreach ($i in 1..80) { if ((Get-Label LaunchButtonText) -eq '正在运行') { break }; Start-Sleep -Milliseconds 250 }
            Start-Sleep 2; $p = Get-Process -Id (Get-Game | Select-Object -First 1).ProcessId; [void]$p.CloseMainWindow(); [void]$p.WaitForExit(10000); Start-Sleep 1
            Assert-That 'closing the game normally shows no error' (-not (Find-Element Name 'Rust 版异常退出')) (Get-Label LaunchButtonText)
            Stop-Launcher
            Assert-That 'the play time is counted' ((Get-Content "$test\app\PCLTrio\config.v1.yml" -Raw) -match 'rust:Minecraft 26\.3')
        }
        'settings' {
            function Set-Field([string]$id, [string]$text) { (Wait-Element AutomationId $id 6).GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($text) }
            function Switch-Toggle([string]$id) { (Wait-Element AutomationId $id 6).GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle() }
            function Get-Rust { Get-Content "$test\app\PCLTrio\rust.json" -Raw | ConvertFrom-Json }
            New-Profile '' ('{"Selected": true, "GameDir": "' + $game + '"}'); Start-Launcher; Test-Home 'starts'
            [void](Invoke-Button InstanceSettingsButton); Start-Sleep 2
            Set-Field TextServer ' example.test:25565 '; Set-Field TextWidth '1600'; Set-Field TextHeight 'abc'; Switch-Toggle CheckSinglePlayer; Switch-Toggle CheckFullscreen; Start-Sleep 1; Save-Picture 'rust-page'
            [void](Invoke-Button BackButton); Start-Sleep 1; $r = Get-Rust
            Assert-That 'the Rust settings are saved on leaving the page' ($r.Server -eq 'example.test:25565' -and $r.Width -eq 1600 -and $r.Height -eq 720 -and $r.SinglePlayerOnly -and $r.Fullscreen) ($r | ConvertTo-Json -Compress)
            [void](Invoke-Button InstanceSettingsButton); Start-Sleep 2; Set-Field TextServer 'other.test'; [void](Invoke-Button DockDownload); Start-Sleep 2
            Assert-That 'and when another page is opened directly' ((Get-Rust).Server -eq 'other.test') (Get-Rust).Server
            [void](Invoke-Button DockLaunch); Start-Sleep 1; [void](Invoke-Button InstanceSettingsButton); Start-Sleep 2; Set-Field TextServer 'last.test'; Stop-Launcher
            Assert-That 'and when the launcher is closed on that page' ((Get-Rust).Server -eq 'last.test') (Get-Rust).Server
            New-Profile '' '' ', "UiLockWindowSize": true'; Start-Launcher; Test-Home 'starts with a locked window'; Start-Sleep 1
            Assert-That 'a locked window has no maximize button' (-not (Wait-Element AutomationId MaximizeButton 1)); Stop-Launcher
            New-Profile '' '{"Selected": true}' ', "UiDarkMode": 1'; Start-Launcher; Test-Home 'starts in dark mode'; Start-Sleep 2; Save-Picture 'dark-home'
            [void](Invoke-Button InstanceSettingsButton); Start-Sleep 2; Save-Picture 'dark-rust'; Stop-Launcher
            New-Profile "UiLanguage: en-US`n"; Start-Launcher; Test-Home 'starts in English'; Start-Sleep 2; [void](Invoke-Button DockSetup); Start-Sleep 2; Assert-That 'and speaks it' ([bool](Find-Element Name 'Personalization') -or [bool](Find-Element Name 'Settings')) (Get-Label PageTitleText); Save-Picture 'english'; Stop-Launcher
        }
        'pages' {
            # A copy of a real PCL2 version: every settings page must open with the settings taken over from it.
            $name = 'server-recovered'; $copy = "$test\app\.minecraft\versions\$name"
            if (Test-Path $copy) { Remove-Item -LiteralPath $copy -Recurse -Force }
            New-Item -ItemType Directory -Force "$copy\PCL" | Out-Null
            Copy-Item -LiteralPath "D:\game\pcl2\.minecraft\versions\$name\$name.json" $copy; Copy-Item "D:\game\pcl2\.minecraft\versions\$name\PCL\*" "$copy\PCL"; [IO.File]::WriteAllBytes("$copy\$name.jar", [byte[]]@())
            foreach ($dock in 3, 0, 1, 2) {
                New-Profile "UiDockPlacement: $dock`n"; Start-Launcher; Test-Home "starts with the navigation at $dock"; Start-Sleep 1; Save-Picture "home-$dock"
                foreach ($page in 'DockDownload', 'DockLan', 'DockSkinLibrary', 'DockSetup', 'DockTools', 'DockLaunch') { if (-not (Invoke-Button $page)) { Assert-That "$page opens at $dock" $false }; Start-Sleep -Milliseconds 700 }
                if ($dock -eq 3) {
                    [void](Invoke-Button InstanceSettingsButton); Start-Sleep 3; Save-Picture 'java-settings'
                    Assert-That 'the Java version settings open' ([bool](Find-Element AutomationId BackButton))
                    [void](Invoke-Button BackButton); Start-Sleep 1
                    [void](Invoke-Button AddWidget); Start-Sleep 2; Save-Picture 'edit-home'; Assert-That 'the home page can be edited' ([bool](Find-Element AutomationId FinishEditing)); [void](Invoke-Button FinishEditing); Start-Sleep 1
                    [void](Invoke-Button AccountChip); Start-Sleep 2; Save-Picture 'account'; [void](Invoke-Button BackButton); Start-Sleep 1
                }
                Assert-That "back on the home page at $dock" ([bool](Wait-Element AutomationId LaunchButton 5)); Stop-Launcher
            }
        }
    }
} catch { "FAIL  the script stopped: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"; $script:fail++ }
finally { Stop-Launcher; Stop-Game }
if ($script:forced) { 'note: the launcher had to be stopped at least once' }
Get-ChildItem "$test\app\PCLTrio\Log" -Filter *.log -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName -Encoding UTF8 } |
    Select-String '\[(WARN|ERR|ERROR|FATAL)\]|^\S*Exception|Exception:' | ForEach-Object { $_.Line.Substring(0, [Math]::Min(240, $_.Line.Length)) } | Group-Object { $_ -replace '^\[[^\]]*\] ', '' } | Select-Object -First 14 | ForEach-Object { "      | $($_.Count)x $($_.Name)" }
"failed checks: $script:fail"
exit $script:fail
