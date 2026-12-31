# Smoke test of the self-built Horizon client: offscreen (no window), throwaway data folder.
# Creates a world, places and breaks a block, takes a screenshot, measures frames, then
# reopens the world and checks that the placed block was saved. Exit code 0 = all checks passed.
param([Parameter(Mandatory)][string]$OutDir, [int]$RenderDistance = 12, [int]$BenchSeconds = 10)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$bin = Join-Path $root 'bin'
$ctl = Join-Path $bin 'horizon-ctl.exe'
$scratch = Join-Path $OutDir ('smoke-' + (Get-Date -Format 'HHmmss'))
$gameDir = Join-Path $scratch 'home'
New-Item -ItemType Directory -Force $gameDir | Out-Null

$env:HORIZON_HOME = $gameDir
$env:HORIZON_LAUNCHER_HOME = Join-Path $scratch 'launcher'
$env:HORIZON_LAUNCHER_LOCATION_FILE = Join-Path $scratch 'launcher-location.json'
$env:HORIZON_LAUNCHER_NO_SELF_UPDATE = '1'
$env:HORIZON_TELEMETRY_URL = 'off'
$env:HORIZON_NO_DISCORD = '1'
$env:HORIZON_NO_AUDIO = '1'
$env:HORIZON_SESSION_FILE = ''
$socket = Join-Path $scratch 'control.json'
$resources = Join-Path $root 'horizon\.local\horizon-client\26.3'
$script:failed = 0

function Invoke-Ctl {
    $text = (& $ctl --socket $socket @args | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "horizon-ctl $($args -join ' ') -> exit ${LASTEXITCODE}: $text" }
    $text
}
function Test-Step([string]$name, [bool]$ok, [string]$detail) {
    if ($ok) { "PASS  $name  $detail" } else { $script:failed++; "FAIL  $name  $detail" }
}
function Start-Game {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Invoke-Ctl launch --game (Join-Path $bin 'horizon-client.exe') --world Smoke --seed 5 --creative --offscreen --wait `
        --developer-single-player --resources $resources --game-dir $gameDir --render-distance $RenderDistance | Out-Null
    [math]::Round($watch.Elapsed.TotalSeconds, 1)
}

try {
    "start -> world ready: $(Start-Game) s"
    $state = Invoke-Ctl state
    Set-Content (Join-Path $scratch 'state.json') $state -Encoding utf8
    $pos = ($state | ConvertFrom-Json).player.position
    if ($pos -is [array]) { $x, $y, $z = $pos } else { $x = $pos.x; $y = $pos.y; $z = $pos.z }
    $x = [int][math]::Floor($x); $y = [int][math]::Floor($y); $z = [int][math]::Floor($z)
    Test-Step 'player spawned' ($null -ne $pos) "at $x $y $z"

    # Setting blocks goes through the server; the break is a real player action.
    $by = $y + 1
    Invoke-Ctl command "setblock $($x + 2) $by $z minecraft:gold_block" | Out-Null
    Invoke-Ctl command "setblock $($x - 2) $by $z minecraft:dirt" | Out-Null
    Invoke-Ctl wait 10 | Out-Null
    $gold = Invoke-Ctl block ($x + 2) $by $z
    Test-Step 'block placed' ($gold -match 'gold_block') $gold
    Invoke-Ctl break ($x - 2) $by $z | Out-Null
    $gone = Invoke-Ctl block ($x - 2) $by $z
    Test-Step 'block broken by player' ($gone -match 'air') $gone

    Invoke-Ctl look 45 10 | Out-Null
    $bench = Invoke-Ctl bench $BenchSeconds
    Set-Content (Join-Path $scratch 'bench.json') $bench -Encoding utf8
    "bench: $bench"
    Invoke-Ctl memory | Set-Content (Join-Path $scratch 'memory.json') -Encoding utf8
    Get-Process horizon-client -ErrorAction SilentlyContinue |
        ForEach-Object { "process memory: $([int]($_.WorkingSet64 / 1MB)) MB" }
    $shot = Join-Path $scratch 'view.png'
    Invoke-Ctl screenshot $shot | Out-Null
    Test-Step 'screenshot' ((Test-Path $shot) -and (Get-Item $shot).Length -gt 20000) $shot
    Invoke-Ctl quit | Out-Null
    Get-Process horizon-client -ErrorAction SilentlyContinue | Wait-Process -Timeout 20

    "second start -> world ready: $(Start-Game) s"
    $gold = Invoke-Ctl block ($x + 2) $by $z
    Test-Step 'block kept after reopening' ($gold -match 'gold_block') $gold
    Invoke-Ctl quit | Out-Null
} catch {
    $script:failed++
    "FAIL  $($_.Exception.Message)"
    Get-ChildItem $scratch -Recurse -Include *.log, crash-*.txt -File -ErrorAction SilentlyContinue |
        ForEach-Object { "--- $($_.FullName)"; Get-Content $_.FullName -Tail 25 }
    try { Invoke-Ctl quit | Out-Null } catch {}
}
"output: $scratch"
"failed checks: $script:failed"
exit $script:failed
