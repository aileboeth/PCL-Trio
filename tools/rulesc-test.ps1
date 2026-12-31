# The engine's own rules, with a real client (offscreen) and a bot: long chat lines, Carpet's no-clip, fast
# dust, the collision cap and the enderman rule of trio_rules. -Off runs the same server with all of them
# off: then nothing of it may work. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25588, [Parameter(Mandatory)][string]$OutDir, [switch]$Off)
if (-not $Engine) { $Engine = (Split-Path $PSScriptRoot -Parent) + '\bin\horizon-client.exe' }
if ($Off) { $Port++ }
$on = if ($Off) { 'false' } else { 'true' }
$Name = if ($Off) { 'rulescoff' } else { 'rulesc' }
$ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false`nonline-mode=false`nwhite-list=false`nenforce-whitelist=false`ntrio-fast-redstone=$on`ntrio-long-chat=$on`ntrio-creative-no-clip=$on"
$early = Split-Path $PSScriptRoot -Parent
Copy-Item "$early\deploy\horizon-wasm-std.wasm" (Split-Path $Engine) -Force
$Prepare = {
    param($dir)
    New-Item -ItemType Directory -Force "$dir\horizon-mods", "$dir\config" | Out-Null
    Copy-Item "$early\mods\trio_rules\target\horizon-mod\trio_rules.hmod" "$dir\horizon-mods"
    [IO.File]::WriteAllText("$dir\horizon-mods.txt", "mod.trio_rules:true`n")
    [IO.File]::WriteAllText("$dir\config\trio_rules.conf", "EndermanOnlyCarryMelonAndPumpkin $on`n")
}
. "$PSScriptRoot\bot-lib.ps1"
$ctl = "$root\bin\horizon-ctl.exe"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Invoke-Ctl([string]$who) {
    $ErrorActionPreference = 'Continue'; [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $text = (& $ctl --socket "$dir\$who.json" @args 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { "ERROR $text" } else { $text }
}
function Join-Client([string]$who, [string]$game) {
    Invoke-Ctl $who launch --game $game --offscreen --resources "$root\horizon\.local\horizon-client\26.3" --game-dir "$dir\client-$who" --server "127.0.0.1:$Port" --name $who --render-distance 4 | Out-Null
    $in = Wait-Line "$who joined the game" 60; Invoke-Ctl $who wait-ready 60 | Out-Null; $in
}
function Get-At { [regex]::Matches((Send-Line 'data get entity Viewer Pos' 'has the following'), '-?\d+\.\d+') | ForEach-Object { [double]$_.Value } }
function Start-Flight { # two presses of space within 7 ticks
    foreach ($try in 1..6) {
        if ((Send-Line 'data get entity Viewer abilities.flying' 'has the following') -match ': 1b') { return $true }
        Invoke-Ctl Viewer hold space 0.06 | Out-Null; Invoke-Ctl Viewer hold space 0.06 | Out-Null; Start-Sleep -Milliseconds 400
    }
    $false
}
# $yes: what it does with the rule on. With the rule off the opposite has to be true.
function Test-Rule([string]$name, $yes, [string]$detail = '') { if ($Off) { Test-Step "off: not: $name" (-not $yes) $detail } else { Test-Step $name $yes $detail } }

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'time set noon'
    Test-Step 'a client joins' (Join-Client Viewer "$root\bin\horizon-client.exe")
    # The old engine's client knows nothing of these rules, as a client without Carpet.
    Test-Step 'an older client joins' (Join-Client Plain "$root\bin\horizon-client.old.exe")
    Run 'tp Plain 60 -60 60'

    # A long line. 600 characters, with a mark at its end.
    $long = ('abcdefghij ' * 54) + 'THEEND'
    Invoke-Ctl Viewer chat $long | Out-Null; Start-Sleep 2
    $own = Invoke-Ctl Viewer messages 3; $other = Invoke-Ctl Plain messages 3
    Test-Rule 'a long line arrives whole' ($own -match 'THEEND') "$($long.Length) characters"
    Test-Rule 'also at a client without the rule' ($other -match 'THEEND')
    Invoke-Ctl Viewer chat 'short one' | Out-Null; Start-Sleep 1
    Test-Step 'short lines as ever, nobody was kicked' ((Invoke-Ctl Plain messages 2) -match 'short one' -and (Get-Count '@a') -eq 2)

    # Through a wall: creative, flying, a thick stone block ahead.
    Run 'gamemode creative Viewer', 'fill 0 -60 6 10 -50 9 minecraft:stone', 'tp Viewer 5.5 -56 3.5 0 0'
    Start-Sleep 1
    Test-Step 'it flies' (Start-Flight)
    Run 'tp Viewer 5.5 -56 3.5 0 0'
    Invoke-Ctl Viewer hold w 0.6 | Out-Null; Start-Sleep 1
    Invoke-Ctl Viewer screenshot "$dir\wall.png" | Out-Null
    $mid = Get-At
    Invoke-Ctl Viewer hold w 1.5 | Out-Null; Start-Sleep 1
    $at = Get-At
    Test-Rule 'a flying creative player goes through a wall' ($at[2] -gt 10.3) "z 3.5 -> $($mid[2]) -> $($at[2])"
    # Never in survival.
    Run 'gamemode survival Viewer', 'tp Viewer 5.5 -60 3.5 0 0'; Start-Sleep 1
    Invoke-Ctl Viewer hold w 1.5 | Out-Null; Start-Sleep 1
    $at = Get-At
    Test-Step 'a survival player does not' ($at[2] -lt 6) "z $($at[2])"
    # A block put where one flies.
    Run 'gamemode creative Viewer', 'fill 0 -60 6 10 -50 9 minecraft:air', 'fill 5 -57 5 5 -57 5 minecraft:stone', 'item replace entity Viewer hotbar.0 with minecraft:gold_block', 'tp Viewer 5.5 -56 4.6 0 60'
    Start-Sleep 1; Invoke-Ctl Viewer select 1 | Out-Null
    Start-Flight | Out-Null
    Run 'tp Viewer 5.5 -56 5.1 0 80'; Start-Sleep 1
    Invoke-Ctl Viewer mouse right click | Out-Null; Start-Sleep 1
    Test-Rule 'and may build where it flies' (Test-Command 'execute if block 5 -56 5 minecraft:gold_block') ((Get-At) -join ' ')

    # Dust: 15 far, up a step and back to nothing.
    Run 'fill 20 -61 0 40 -61 0 minecraft:stone', 'fill 28 -60 0 36 -60 0 minecraft:stone', 'fill 21 -60 0 27 -60 0 minecraft:redstone_wire', 'fill 28 -59 0 35 -59 0 minecraft:redstone_wire', 'setblock 36 -59 0 minecraft:redstone_lamp'
    Run 'fill 21 -60 0 27 -60 0 minecraft:redstone_wire[east=side,west=side] replace minecraft:redstone_wire', 'setblock 20 -60 0 minecraft:redstone_block'; Start-Sleep 1
    $far = Send-Line 'execute if block 35 -59 0 minecraft:redstone_wire[power=1]' 'Test (passed|failed)'
    Test-Step 'dust carries 15 far and up a step' ($far -match 'passed' -and (Test-Command 'execute if block 21 -60 0 minecraft:redstone_wire[power=15]'))
    Test-Step 'and lights the lamp' (Test-Command 'execute if block 36 -59 0 minecraft:redstone_lamp[lit=true]')
    Run 'setblock 20 -60 0 minecraft:air'; Start-Sleep 1
    Test-Step 'and goes out' ((Test-Command 'execute if block 35 -59 0 minecraft:redstone_wire[power=0]') -and (Test-Command 'execute if block 21 -60 0 minecraft:redstone_wire[power=0]') -and (Test-Command 'execute if block 36 -59 0 minecraft:redstone_lamp[lit=false]'))

    # Endermen, shut in with one kind of block each; time runs fast.
    Run 'gamerule mob_griefing true', 'time set midnight', 'gamerule advance_time false', 'gamerule random_tick_speed 0', 'tp Viewer 8 -40 -30', 'difficulty normal'
    foreach ($x in 0, 20) { Run "fill $x -61 -40 $($x + 6) -56 -34 minecraft:glass", "fill $($x + 1) -60 -39 $($x + 5) -57 -35 minecraft:air" }
    # They take blocks from their feet up: a ring of them around the middle.
    foreach ($p in @(1, 'dirt'), @(21, 'melon')) { Run "fill $($p[0]) -60 -39 $($p[0] + 4) -58 -35 minecraft:$($p[1])", "fill $($p[0] + 1) -60 -38 $($p[0] + 3) -58 -36 minecraft:air" }
    foreach ($x in 0, 20) { foreach ($i in 1..4) { Run "summon minecraft:enderman $($x + 3) -60 -37 {PersistenceRequired:1b}" } }
    Send-Line 'tick sprint 3000' 'Sprint completed' 120 | Out-Null
    $dirt = Get-Count '@e[type=enderman,x=0,dx=6,y=-61,dy=6,z=-40,dz=6,nbt={carriedBlockState:"minecraft:dirt"}]'
    $melon = Get-Count '@e[type=enderman,x=20,dx=6,y=-61,dy=6,z=-40,dz=6,nbt={carriedBlockState:"minecraft:melon"}]'
    Test-Rule 'endermen leave dirt alone' ($dirt -eq 0) "carrying dirt: $dirt of 4"
    Test-Step 'and carry melons' ($melon -gt 0) "carrying melons: $melon of 4"
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally {
    foreach ($who in 'Viewer', 'Plain') { Invoke-Ctl $who quit | Out-Null }
    Complete-Test
}
exit $script:failed