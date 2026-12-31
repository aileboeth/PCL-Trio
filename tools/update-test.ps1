# Checks the automatic update against the real GitHub releases: an older release build has to find the newest version,
# download it, and be replaced by it, both on closing and with the restart button.
#   update-test.ps1 -OldExe <older PCL Trio.exe> -Folder <empty test folder> -OutDir <pictures>
# A release build uses the real shared settings (%APPDATA%\PCLTrio, %LOCALAPPDATA%\PCLTrio): they are copied before and put back.
param([Parameter(Mandatory)][string]$OldExe, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (Get-Process 'PCL Trio' -ErrorAction SilentlyContinue) { throw 'PCL Trio is running: close it first' }
if ((Test-Path $Folder) -and -not (Test-Path "$Folder\trio-test-folder")) { throw "$Folder exists and is not a test folder" }
New-Item -ItemType Directory -Force $OutDir, $Folder | Out-Null; [IO.File]::WriteAllText("$Folder\trio-test-folder", '')
$script:fail = 0
function Assert-That([string]$name, [bool]$ok, [string]$note = '') { if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++ } }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace Win -Name Upd -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
public struct RECT { public int L, T, R, B; }
'@
[void][Win.Upd]::SetProcessDPIAware()
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
function Find-Element([string]$property, [string]$value) {
    $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -eq 0) { return }
    try { $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::"${property}Property"), $value)) } catch { }
}
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Upd+RECT; [void][Win.Upd]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $b = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T)); $g = [Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
    [void][Win.Upd]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $b.Save("$OutDir\update-$name.png"); $b.Dispose()
}
function Get-Launcher { Get-Process 'PCL Trio' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Select-Object -First 1 }
function Get-ExeVersion { (Get-Item -LiteralPath $exe).VersionInfo.FileVersion }
$exe = "$Folder\PCL Trio.exe"; $new = "$Folder\PCLTrio\PCL Trio Update.exe"
function Start-Old {
    if (Test-Path "$Folder\PCLTrio") { Remove-Item "$Folder\PCLTrio" -Recurse -Force }
    New-Item -ItemType Directory -Force "$Folder\PCLTrio" | Out-Null
    [IO.File]::WriteAllText("$Folder\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`n")
    Copy-Item -LiteralPath $OldExe $exe -Force
    $script:app = Start-Process $exe -PassThru
    # Downloaded when the file is complete and no longer written to.
    foreach ($i in 1..180) { if ($app.HasExited) { break }; if ((Test-Path $new) -and (Get-Item $new).Length -gt 50MB) { try { [IO.File]::Open($new, 'Open', 'Read', 'None').Close(); break } catch { } }; Start-Sleep -Milliseconds 500 }
    Start-Sleep 3
}
$shared = "$env:APPDATA\PCLTrio", "$env:LOCALAPPDATA\PCLTrio"; $backup = "$Folder\backup"
$n = 0; foreach ($d in $shared) { $n++; if (Test-Path $d) { robocopy $d "$backup\$n" /MIR /NFL /NDL /NJH /NJS /NP | Out-Null } }
$old = (Get-Item -LiteralPath $OldExe).VersionInfo.FileVersion
try {
    Start-Old; Save-Picture '1-downloaded'
    Assert-That 'the new version is downloaded by itself' (Test-Path $new) "$(if (Test-Path $new) { (Get-Item $new).VersionInfo.FileVersion })"
    $wanted = (Get-Item $new).VersionInfo.FileVersion
    [void]$app.CloseMainWindow(); [void]$app.WaitForExit(15000)
    foreach ($i in 1..60) { try { if ((Get-ExeVersion) -eq $wanted) { break } } catch { }; Start-Sleep -Milliseconds 500 }
    Assert-That 'closing puts it in place' ((Get-ExeVersion) -eq $wanted) "$old -> $(Get-ExeVersion)"
    Start-Sleep 3

    Start-Old
    $b = Find-Element AutomationId BtnExtraUpdateRestart
    Assert-That 'a restart button is shown' ($b -and -not $b.Current.IsOffscreen)
    if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() } else { [void]$app.CloseMainWindow() }
    [void]$app.WaitForExit(15000); $app = $null
    foreach ($i in 1..80) { $app = Get-Launcher; if ($app -and $app.MainWindowHandle -ne 0) { break }; Start-Sleep -Milliseconds 500 }
    Assert-That 'the new version starts by itself' ([bool]$app -and (Get-ExeVersion) -eq $wanted) (Get-ExeVersion)
    if ($app) { Start-Sleep 6; Save-Picture '2-after'; Assert-That 'the downloaded file is gone' (-not (Test-Path $new)) }
} finally {
    Get-Launcher | ForEach-Object { [void]$_.CloseMainWindow(); if (-not $_.WaitForExit(8000)) { Stop-Process -Id $_.Id -Force } }
    $n = 0; foreach ($d in $shared) { $n++; if (Test-Path "$backup\$n") { robocopy "$backup\$n" $d /MIR /NFL /NDL /NJH /NJS /NP | Out-Null } }
}
Get-ChildItem "$Folder\PCLTrio\Log" -Filter *.log -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName -Encoding UTF8 } | Select-String '\[Update\]|更新' | Select-Object -Last 15 | ForEach-Object { '      | ' + $_.Line }
"failed checks: $script:fail"
exit $script:fail
