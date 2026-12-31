# Several accounts, with made-up ones (tools\test-profiles):
#   account-test.ps1 -Group switch     one click changes the account; two Rust games at once, one per account
#   account-test.ps1 -Group signin     a valid token is used without signing in again, an old one is renewed quietly
# Uses a copy of the Debug build with all data inside run\account-test-<group>, driven through UI Automation only.
param([Parameter(Mandatory)][ValidateSet('switch', 'signin')][string]$Group, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
$test = "$root\run\account-test-$Group"
New-Item -ItemType Directory -Force $OutDir, $test | Out-Null
$script:fail = 0
function Assert-That([string]$name, [bool]$ok, [string]$note = '') { if ($ok) { "PASS  $name  $note" } else { "FAIL  $name  $note"; $script:fail++ } }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace Win -Name Acc -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
public struct RECT { public int L, T, R, B; }
'@
[void][Win.Acc]::SetProcessDPIAware()
$A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]
function Find-Element([string]$id) {
    $app.Refresh(); if ($app.HasExited -or $app.MainWindowHandle -eq 0) { return }
    try { $A::FromHandle($app.MainWindowHandle).FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition ($A::AutomationIdProperty), $id)) } catch { }
}
function Test-Shown([string]$id) { $e = Find-Element $id; [bool]($e -and -not $e.Current.IsOffscreen) }
function Get-Label([string]$id) { $e = Find-Element $id; if ($e) { $e.Current.Name } }
function Wait-Label([string]$id, [string]$value, [int]$seconds = 15) { foreach ($i in 1..($seconds * 5)) { if ((Get-Label $id) -eq $value) { return $true }; Start-Sleep -Milliseconds 200 }; return $false }
function Press([string]$id) { foreach ($i in 1..40) { $e = Find-Element $id; if ($e -and $e.Current.IsEnabled -and -not $e.Current.IsOffscreen) { $e.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); return }; Start-Sleep -Milliseconds 200 }; throw "cannot press $id" }
function Save-Picture([string]$name) {
    $app.Refresh(); $r = New-Object Win.Acc+RECT; [void][Win.Acc]::GetWindowRect($app.MainWindowHandle, [ref]$r)
    $b = New-Object Drawing.Bitmap ([Math]::Max(1, $r.R - $r.L)), ([Math]::Max(1, $r.B - $r.T)); $g = [Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
    [void][Win.Acc]::PrintWindow($app.MainWindowHandle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose(); $b.Save("$OutDir\account-$Group-$name.png"); $b.Dispose()
}
function Get-Games { @(Get-CimInstance Win32_Process -Filter "Name='horizon-client.exe'" | Where-Object { $_.CommandLine -like "*account-test-$Group*" }) }
function Stop-Games { foreach ($g in Get-Games) { $p = Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue; if ($p) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(8000)) { Stop-Process -Id $p.Id -Force } } } }
function Read-Log { Get-ChildItem "$test\app\PCLTrio\Log" -Filter *.log -ErrorAction SilentlyContinue | ForEach-Object { $f = [IO.File]::Open($_.FullName, 'Open', 'Read', 'ReadWrite'); $r = New-Object IO.StreamReader $f; $r.ReadToEnd() -split "`n"; $r.Close() } }

robocopy "$root\launcher\Plain Craft Launcher 2\bin\Debug\net10.0-windows" "$test\app" /MIR /XD PCLTrio RustGame .minecraft /NFL /NDL /NJH /NJS /NP | Out-Null
$env:PCL_PATH_SHARED = "$test\shared"; $env:PCL_PATH_LOCAL = "$test\local"; $env:PCL_PATH_TEMP = "$test\temp"
$env:PCL_DISABLE_DEBUG_HINT = '1'; $env:DOTNET_ROOT = 'D:\agent\Claude\tools\dotnet-10'
$utf8 = New-Object Text.UTF8Encoding($false)
function Start-With([string[]]$accounts) {
    foreach ($n in 'app\PCLTrio', 'shared', 'local') { if (Test-Path "$test\$n") { Remove-Item -LiteralPath "$test\$n" -Recurse -Force } }
    foreach ($n in 'app\PCLTrio', 'shared', 'local', 'temp') { New-Item -ItemType Directory -Force "$test\$n" | Out-Null }
    [IO.File]::WriteAllText("$test\shared\config.v1.json", '{"SystemEula": true, "SeVersionNoticeDisabled": true}', $utf8)
    [IO.File]::WriteAllText("$test\app\PCLTrio\config.v1.yml", "UiSymbioGuideCompleted: true`nPclseTelemetryConsentAnswered: true`nSystemSystemUpdate: 3`n", $utf8)
    [IO.File]::WriteAllText("$test\app\PCLTrio\rust.json", ('{"Selected": true, "Width": 640, "Height": 360, "GameDir": "' + ("$test\game" -replace '\\', '\\') + '"}'), $utf8)
    & "$root\run\test-profiles\test-profiles.exe" "$test\shared\legacy-shared\profiles.json" $accounts | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'test-profiles failed' }
    $script:app = Start-Process "$test\app\Plain Craft Launcher 2.exe" -PassThru
    foreach ($i in 1..150) { if ($app.HasExited -or (Test-Shown LaunchButton)) { break }; Start-Sleep -Milliseconds 200 }
    if (-not (Test-Shown LaunchButton)) { throw 'the home page did not appear' }
}
function Stop-Launcher { if ($app -and -not $app.HasExited) { [void]$app.CloseMainWindow(); if (-not $app.WaitForExit(8000)) { Stop-Process -Id $app.Id -Force } } }

$app = $null
try {
    if ($Group -eq 'switch') {
        Start-With 'offline:Only'; Assert-That 'one account: no switch button' (-not (Test-Shown SwitchAccountButton)) (Get-Label AccountNameText); Stop-Launcher
        Start-With 'offline:First', 'offline:Second'
        Assert-That 'two accounts: a switch button that names the other one' ((Get-Label SwitchAccountButton) -eq '切换到 Second') (Get-Label SwitchAccountButton)
        Save-Picture '1-two'
        Press SwitchAccountButton; Assert-That 'one click changes the account' (Wait-Label AccountNameText 'Second')
        Assert-That 'and offers the way back' (Wait-Label SwitchAccountButton '切换到 First')
        Assert-That 'the choice is saved' ((Get-Content "$test\shared\legacy-shared\profiles.json" -Raw -Encoding UTF8 | ConvertFrom-Json).lastUsed -eq 1)
        Press LaunchButton; Assert-That 'the game of the second account runs' (Wait-Label LaunchButtonText '正在运行' 40)
        Press SwitchAccountButton; Assert-That 'the first account can start its own' (Wait-Label LaunchButtonText '启动 Rust 版')
        Press LaunchButton; Assert-That 'and does' (Wait-Label LaunchButtonText '正在运行' 40)
        $games = Get-Games; Assert-That 'two games at once' ($games.Count -eq 2) "$($games.Count)"
        Save-Picture '2-both'
        # Close the game of the second account, which was started first: only that one is free again.
        $first = $games | Sort-Object CreationDate | Select-Object -First 1; $p = Get-Process -Id $first.ProcessId; [void]$p.CloseMainWindow(); [void]$p.WaitForExit(10000); Start-Sleep 1
        Assert-That 'the other game goes on' ((Get-Label LaunchButtonText) -eq '正在运行' -and @(Get-Games).Count -eq 1)
        Press SwitchAccountButton; Assert-That 'the closed one can start again' (Wait-Label LaunchButtonText '启动 Rust 版')
        Stop-Games; Stop-Launcher
        Assert-That 'no errors' (-not (Read-Log | Select-String 'Rust 版启动失败|游戏意外退出|返回值 [1-9]'))
    } else {
        # A token good for 20 hours: used as it is, right after a start and for each account.
        Start-With 'microsoft:FreshA:20', 'microsoft:FreshB:20'
        Assert-That 'online with a Microsoft account' ((Get-Label AccountDetailText) -eq 'Rust 版 · 正版') (Get-Label AccountDetailText)
        Press LaunchButton; Assert-That 'the first account starts' (Wait-Label LaunchButtonText '正在运行' 40)
        Press SwitchAccountButton; [void](Wait-Label LaunchButtonText '启动 Rust 版'); Press LaunchButton
        Assert-That 'so does the second' ((Wait-Label LaunchButtonText '正在运行' 40) -and @(Get-Games).Count -eq 2)
        Assert-That 'both get a session' (@(Get-Games | Where-Object { $_.CommandLine -match '--session-stdin' }).Count -eq 2)
        Start-Sleep 6
        $log = Read-Log; Assert-That 'without signing in again' (-not ($log | Select-String 'Step 1/6')) "$(@($log | Select-String '正版验证完成').Count) checks done"
        Stop-Games; Stop-Launcher
        # Tokens near their end: renewed in the background. These are not real, so Microsoft refuses them.
        Start-With 'microsoft:OldA:3', 'microsoft:OldB:-5', 'microsoft:FreshC:20'
        foreach ($i in 1..60) { if (@(Read-Log | Select-String '登录已失效|后台续期失败').Count -ge 2) { break }; Start-Sleep -Milliseconds 500 }
        $log = Read-Log; $asked = @($log | Select-String 'Step 1/6（刷新登录）').Count
        Assert-That 'only the two old ones are renewed' ($asked -eq 2) "$asked"
        Assert-That 'no sign-in window opens by itself' (-not ($log | Select-String '网页登录地址|Step 1/6（原始登录）'))
        Save-Picture '1-renewed'
        Assert-That 'the accounts are still there' (@((Get-Content "$test\shared\legacy-shared\profiles.json" -Raw -Encoding UTF8 | ConvertFrom-Json).profiles).Count -eq 3)
        $log | Select-String '后台续期|已失效' | Select-Object -First 4 | ForEach-Object { '      | ' + $_.Line.Trim() }
        Stop-Launcher
    }
} finally { Stop-Games; Stop-Launcher }
"failed checks: $script:fail"
exit $script:fail
