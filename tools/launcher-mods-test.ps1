# The launcher's mods page for the Rust edition, in a copy of the Debug build with its own data (as launcher-test.ps1):
# buttons through UI Automation, pictures of its own window only, no mouse or keyboard input.
#   launcher-mods-test.ps1 -OutDir <dir> -Client <client folder> -Hmods <folder with .hmod files> [-Exe <release .exe>]
param([Parameter(Mandatory)][string]$OutDir, [Parameter(Mandatory)][string]$Client, [Parameter(Mandatory)][string]$Hmods, [string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent; $test = Join-Path $root 'run\launcher-mods-test'; $game = "$test\game"; $list = "$game\horizon-mods.txt"
$Client = (Resolve-Path $Client).Path
if (Test-Path $test) { Remove-Item -LiteralPath $test -Recurse -Force }
New-Item -ItemType Directory -Force $OutDir, "$test\app\PCLTrio", "$test\shared", "$test\local", "$test\temp", "$game\horizon-mods" | Out-Null; $OutDir = (Resolve-Path $OutDir).Path
if ($Exe) { Copy-Item -LiteralPath $Exe "$test\app\Plain Craft Launcher 2.exe" } else { robocopy (Join-Path $root 'launcher\Plain Craft Launcher 2\bin\Debug\net10.0-windows') "$test\app" /E /MT:16 /XD PCLTrio RustGame /NFL /NDL /NJH /NJS /NP | Out-Null }
$utf8 = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText("$test\shared\config.v1.json", '{"SystemEula": true, "SeVersionNoticeDisabled": true}', $utf8)
[IO.File]::WriteAllText("$test\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`nUiDockPlacement: 3`n", $utf8)
@{ Version = '26.4.1'; Selected = $true; Client = "$Client\horizon-client.exe"; GameDir = $game } | ConvertTo-Json | ForEach-Object { [IO.File]::WriteAllText("$test\app\PCLTrio\rust.json", $_, $utf8) }
[IO.File]::WriteAllText($list, "mod.minihud:false`nkey.a.b:key.keyboard.n`n", $utf8)
Copy-Item "$Hmods\*.hmod" "$game\horizon-mods"; [IO.File]::WriteAllText("$game\horizon-mods\broken.hmod", 'x')
$env:PCL_PATH_SHARED = "$test\shared"; $env:PCL_PATH_LOCAL = "$test\local"; $env:PCL_PATH_TEMP = "$test\temp"; $env:PCL_DISABLE_DEBUG_HINT = '1'; $env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace Win -Name Shot2 -MemberDefinition '[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags); [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); public struct RECT { public int L, T, R, B; }'
[void][Win.Shot2]::SetProcessDPIAware()
$script:fail = 0; function Assert-That([string]$name, [bool]$ok, [string]$note = '') { if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++ } }
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Shot2+RECT; [void][Win.Shot2]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $bitmap = New-Object Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T); $g = [Drawing.Graphics]::FromImage($bitmap); $dc = $g.GetHdc()
    [void][Win.Shot2]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $bitmap.Save("$OutDir\$name.png"); $bitmap.Dispose()
}
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
function Find-Element([string]$id) { $app.Refresh(); $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::AutomationIdProperty), $id)) }
function Wait-Element([string]$id, [int]$seconds = 12) { foreach ($i in 1..($seconds * 4)) { $e = Find-Element $id; if ($e) { return $e }; Start-Sleep -Milliseconds 250 } }
function Invoke-Button([string]$id) { $e = Wait-Element $id; if (-not $e) { throw "no $id" }; $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); Start-Sleep -Milliseconds 900 }
function Get-Switch([string]$id) { (Wait-Element "Switch$id").GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState }
function Set-Switch([string]$id) { (Wait-Element "Switch$id").GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle(); Start-Sleep -Milliseconds 900 }
function Get-List { [IO.File]::ReadAllText($list) }
$app = Start-Process "$test\app\Plain Craft Launcher 2.exe" -PassThru
try {
    foreach ($i in 1..100) { $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -ne 0) { break }; Start-Sleep -Milliseconds 250 }
    if (-not (Wait-Element InstanceSettingsButton 25)) { throw 'the home page did not appear' }
    Start-Sleep 1; Invoke-Button InstanceSettingsButton; Start-Sleep 1; Save-Picture '1-settings'
    Invoke-Button ButtonMods; Start-Sleep 2; Save-Picture '2-mods'
    Assert-That 'the built-in mods are listed' ([bool](Wait-Element Switchlitematica) -and [bool](Find-Element Switchjade_port) -and -not (Find-Element Switchtrio_video_memory))
    Assert-That 'the added mods are listed' ([bool](Find-Element Switchworldeditcui) -and [bool](Find-Element Removeappleskin_plus))
    Assert-That 'a switch shows what the file says' ((Get-Switch minihud) -eq 'Off' -and (Get-Switch jade_port) -eq 'On')
    Set-Switch litematica; Save-Picture '3-litematica-off'
    Assert-That 'Litematica off takes its printer along' ((Get-List) -match 'mod.litematica:false' -and (Get-List) -match 'mod.litematica_printer:false' -and (Get-Switch litematica_printer) -eq 'Off')
    Set-Switch litematica_printer
    Assert-That 'the printer on brings Litematica back' ((Get-List) -match 'mod.litematica:true' -and (Get-Switch litematica) -eq 'On')
    Set-Switch worldeditcui; Assert-That 'an added mod goes off' ((Get-List) -match 'mod.worldeditcui:false')
    Assert-That 'the other lines are kept' ((Get-List).StartsWith("mod.minihud:false`nkey.a.b:key.keyboard.n`n"))
    $scroll = (Find-Element Scroll).GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern); $scroll.SetScrollPercent(-1, 100); Start-Sleep 1; Save-Picture '4-bottom'
    Invoke-Button BackButton; Start-Sleep 1; Assert-That 'back leads to the settings page' ([bool](Find-Element ButtonMods))
    Assert-That 'the launcher still runs' (-not $app.HasExited)
} catch { Assert-That 'no problem on the way' $false "$_"; try { Save-Picture 'failed' } catch { } }
finally { if (-not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(6000)) { Stop-Process -Id $app.Id } } }
"failed: $script:fail"; exit $script:fail