# Shared by the bot tests: a throwaway dedicated server on this PC, driven through its console.
# Dot-source with $Name, $Port, $OutDir, $Engine and $ExtraProperties set.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Engine) { $Engine = Join-Path $root 'bin\dev\horizon-client.exe' }
$dir = Join-Path $OutDir ("$Name-" + (Get-Date -Format 'HHmmss'))
New-Item -ItemType Directory -Force $dir | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllText("$dir\eula.txt", "eula=true`n", $utf8)
[IO.File]::WriteAllText("$dir\server.properties", @"
server-ip=127.0.0.1
server-port=$Port
online-mode=true
white-list=true
enforce-whitelist=true
gamemode=creative
difficulty=normal
level-seed=12345
view-distance=8
simulation-distance=6
max-players=5
pause-when-empty-seconds=10
trio-bots=true
$ExtraProperties
"@, $utf8)
if ($Prepare) { & $Prepare $dir } # what has to be there before the first start
$env:HORIZON_HOME = "$dir\home"; $env:HORIZON_TELEMETRY_URL = 'off'; $env:HORIZON_NO_DISCORD = '1'
$log = "$dir\logs\latest.log"
$info = New-Object Diagnostics.ProcessStartInfo $Engine, "--resources `"$root\horizon\.local\horizon-client\26.3`" --dedicated --nogui"
$info.WorkingDirectory = $dir; $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.CreateNoWindow = $true
[Console]::InputEncoding = $utf8 # no byte order mark on the console's first line
$script:server = [Diagnostics.Process]::Start($info)
$script:failed = 0; $script:mark = 0

function Get-Lines { # the log lines since the last command
    if (-not (Test-Path $log)) { return @() }
    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader $fs, $utf8
    $all = $sr.ReadToEnd() -split "`n"; $sr.Close()
    if ($all.Count -gt $script:mark) { $all[$script:mark..($all.Count - 1)] } else { @() }
}
function Wait-Line([string]$pattern, [int]$seconds = 15) {
    $end = (Get-Date).AddSeconds($seconds)
    do {
        $hit = Get-Lines | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($hit) { return $hit.Trim() }
        if ($server.HasExited) { throw "the server ended with code $($server.ExitCode)" }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $end)
    return $null
}
function Send-Line([string]$line, [string]$pattern = '', [int]$seconds = 15) {
    $script:mark = @([IO.File]::Open($log, 'Open', 'Read', 'ReadWrite') | ForEach-Object { $r = New-Object IO.StreamReader $_, $utf8; $t = $r.ReadToEnd(); $r.Close(); $t -split "`n" }).Count - 1
    $bytes = $utf8.GetBytes("$line`n"); $server.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $server.StandardInput.BaseStream.Flush()
    if ($pattern) { Wait-Line $pattern $seconds } else { Start-Sleep -Milliseconds 400 }
}
function Test-Step([string]$name, $ok, [string]$detail = '') {
    if ($ok) { "PASS  $name  $detail" } else { $script:failed++; "FAIL  $name  $detail"; Get-Lines | Select-Object -Last 6 | ForEach-Object { "      | $_" } }
}
function Stop-Server {
    if (-not $server.HasExited) { $bytes = $utf8.GetBytes("stop`n"); $server.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $server.StandardInput.BaseStream.Flush() }
    if (-not $server.WaitForExit(40000)) { $script:failed++; 'FAIL  the server did not stop in 40 s'; $server.Kill() } elseif ($server.ExitCode -ne 0) { $script:failed++; "FAIL  server exit code $($server.ExitCode)" } else { 'server stopped cleanly' }
}
function Get-Count([string]$selector) {
    $line = Send-Line "execute if entity $selector" 'Test (passed|failed)'
    if ($line -match 'Count: (\d+)') { [int]$matches[1] } else { 0 }
}

function Start-Again { # the same world after a stop
    $script:mark = 0; Remove-Item $log
    $script:server = [Diagnostics.Process]::Start($info)
    $end = (Get-Date).AddSeconds(60)
    while (-not (Test-Path $log) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 200 }
    Wait-Line 'Done \(' 60 | Out-Null
}
function Wait-Started {
    $end = (Get-Date).AddSeconds(90)
    while (-not (Test-Path $log) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 200 }
    Test-Step 'server started' (Wait-Line 'Done \(' 90)
}
function Test-Command([string]$line) { [bool]((Send-Line $line 'Test (passed|failed)') -match 'passed') }
function Wait-Command([string]$line, [int]$seconds) { # whether an "execute if" comes true in time
    $end = (Get-Date).AddSeconds($seconds)
    do { if (Test-Command $line) { return $true }; Start-Sleep -Milliseconds 150 } while ((Get-Date) -lt $end)
    return $false
}
function Get-Number([string]$line) { if ((Send-Line $line 'has the following|No entity|Found no') -match 'data: "?(-?[\d.]+(?:E-?\d+)?)') { [double]$matches[1] } }
function Complete-Test {
    Stop-Server
    Get-ChildItem "$dir\crash-reports" -ErrorAction SilentlyContinue | ForEach-Object { $script:failed++; "CRASH $($_.FullName)" }
    Get-Content $log -Encoding UTF8 | Select-String 'panic|Bot .* left|kicked for|moved (too|wrongly)|can.t be (read|written)' | Select-Object -First 8 | ForEach-Object { "log: $($_.Line)" }
    "folder: $dir"
    "failed checks: $script:failed"
}
