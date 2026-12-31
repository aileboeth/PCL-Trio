# trio_rules, second part, with bots: /xpTransfer, the golden apple recipe and TPS Keeper's switches.
# Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25591, [Parameter(Mandatory)][string]$OutDir)
$Name = 'rules2'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false"
$early = Split-Path $PSScriptRoot -Parent
$Prepare = {
    param($dir)
    New-Item -ItemType Directory -Force "$dir\horizon-mods", "$dir\config" | Out-Null
    Copy-Item "$early\mods\trio_rules\target\horizon-mod\trio_rules.hmod" "$dir\horizon-mods"
    [IO.File]::WriteAllText("$dir\horizon-mods.txt", "mod.trio_rules:true`n")
    [IO.File]::WriteAllText("$dir\config\trio_rules.conf", "commandXpTransfer true`ntpsKeeperWitherSkulls true`n")
}
. "$PSScriptRoot\bot-lib.ps1"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Get-Need([int]$l) { if ($l -ge 30) { 112 + ($l - 30) * 9 } elseif ($l -ge 15) { 37 + ($l - 15) * 5 } else { 7 + $l * 2 } }
function Get-Points([string]$who) { # by level and bar
    $l = [int](Get-Number "data get entity $who XpLevel"); $p = [double](Get-Number "data get entity $who XpP")
    $sum = 0; for ($i = 0; $i -lt $l; $i++) { $sum += Get-Need $i }; $sum + [int][math]::Round($p * (Get-Need $l))
}
function Set-Points([int]$a, [int]$b) { Run 'experience set Rule1 0 levels', 'experience set Rule1 0 points', 'experience set Rule2 0 levels', 'experience set Rule2 0 points', "experience add Rule1 $a points", "experience add Rule2 $b points" }
function Move-Xp([string]$what) { Send-Line "execute as Rule1 run xpTransfer $what" '转移|经验|数字|Enum|Incorrect|玩家' 4 }
function Wait-Count([string]$selector, [scriptblock]$ok, [int]$seconds) { $end = (Get-Date).AddSeconds($seconds); do { $n = Get-Count $selector; if (& $ok $n) { return $n }; Start-Sleep -Milliseconds 400 } while ((Get-Date) -lt $end); $n }

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'gamerule max_entity_cramming 0', 'time set midnight', 'gamerule advance_time false'
    foreach ($n in 1, 2) { Send-Line "player Rule$n spawn at $(($n - 1) * 3) -60 0" 'joined the game' 30 | Out-Null }
    Start-Sleep 2

    Set-Points 1000 50
    Move-Xp 'Rule1 Rule2 points 300' | Out-Null
    Test-Step 'points' ((Get-Points Rule1) -eq 700 -and (Get-Points Rule2) -eq 350) "$(Get-Points Rule1) $(Get-Points Rule2)"
    Move-Xp 'Rule1 Rule2 half' | Out-Null
    Test-Step 'half' ((Get-Points Rule1) -eq 350 -and (Get-Points Rule2) -eq 700) "$(Get-Points Rule1) $(Get-Points Rule2)"
    Move-Xp 'Rule2 Rule1 all' | Out-Null
    Test-Step 'all, from a bot' ((Get-Points Rule1) -eq 1050 -and (Get-Points Rule2) -eq 0) "$(Get-Points Rule1) $(Get-Points Rule2)"
    Move-Xp 'Rule1 Rule2 level 10' | Out-Null
    Test-Step 'a level''s worth' ((Get-Points Rule2) -eq 160 -and (Get-Points Rule1) -eq 890) "$(Get-Points Rule1) $(Get-Points Rule2)"
    Move-Xp 'Rule1 Rule2 upgrade 2' | Out-Null
    Test-Step 'two levels up' ((Get-Number 'data get entity Rule2 XpLevel') -eq 12 -and (Get-Points Rule1) -eq 890 - 56) "$(Get-Points Rule1) $(Get-Points Rule2)"
    Move-Xp 'Rule1 Rule2 upgradeto 15' | Out-Null
    Test-Step 'up to a level' ((Get-Number 'data get entity Rule2 XpLevel') -eq 15 -and (Get-Points Rule1) + (Get-Points Rule2) -eq 1050) "$(Get-Points Rule1) $(Get-Points Rule2)"
    $a = Get-Points Rule1; $said = @()
    foreach ($bad in 'Rule1 Rule2 points 99999', 'Rule1 Rule2 upgradeto 3', 'Rule1 Rule2 points', 'Rule1 Rule2 points -5', 'Rule1 Rule1 all', 'Rule1 Rule2 sideways', 'Rule1 Rule2 upgrade 2000000000') { $said += (Move-Xp $bad) -replace '^.*(chat|INFO\]): ', '' }
    Test-Step 'refuses what cannot be' ((Get-Points Rule1) -eq $a -and @($said | Where-Object { $_ }).Count -eq 7) ($said -join ' | ')
    Set-Points 200000 0; Move-Xp 'Rule1 Rule2 all' | Out-Null
    Test-Step 'a lot of it' ((Get-Points Rule1) -eq 0 -and [math]::Abs((Get-Points Rule2) - 200000) -le 1) "$(Get-Points Rule1) $(Get-Points Rule2)"

    # The recipe, in a crafter.
    $gold = (0, 1, 2, 3, 5, 6, 7, 8 | ForEach-Object { "{Slot:${_}b,id:`"minecraft:gold_block`",count:1}" }) -join ','
    Run "setblock 6 -59 6 minecraft:crafter[orientation=up_north]{Items:[$gold,{Slot:4b,id:`"minecraft:apple`",count:1}]}", 'setblock 7 -59 6 minecraft:redstone_block'
    Test-Step 'crafts an enchanted golden apple' (Wait-Command 'execute if items entity @e[type=item] contents minecraft:enchanted_golden_apple' 4)
    Run 'kill @e[type=item]'

    # Wither skulls: up to 100 may be.
    $skull = 'minecraft:wither_skull ~ ~ ~ {acceleration_power:0.0d}'
    Run 'execute positioned 8 -40 8 run summon ' + $skull | Out-Null
    Run "execute positioned 8 -40 8 run summon $skull"
    foreach ($i in 1..6) { Run "execute as @e[type=wither_skull] at @s run summon $skull" }
    Start-Sleep 3
    $few = Get-Count '@e[type=wither_skull]'
    Run "execute as @e[type=wither_skull] at @s run summon $skull"
    $left = Wait-Count '@e[type=wither_skull]' { $args[0] -eq 0 } 5
    Test-Step '100 wither skulls go, fewer stay' ($few -eq 64 -and $left -eq 0) "$few stayed, then $left"
    Run 'trio tpsKeeperWitherSkulls false', "execute positioned 8 -40 8 run summon $skull"
    foreach ($i in 1..7) { Run "execute as @e[type=wither_skull] at @s run summon $skull" }
    Start-Sleep 3
    Test-Step 'switched off, all stay' ((Get-Count '@e[type=wither_skull]') -eq 128)
    Run 'kill @e[type=wither_skull]'

    # Hostile mobs in one chunk.
    $zombie = 'minecraft:zombie ~ ~ ~ {NoAI:1b,Silent:1b,equipment:{mainhand:{id:"minecraft:iron_sword",count:1}},drop_chances:{mainhand:2.0f}}'
    Run "execute positioned 40.5 -60 40.5 run summon $zombie"
    foreach ($i in 1..8) { Run "execute as @e[type=zombie] at @s run summon $zombie" }
    Run "execute positioned 72.5 -60 40.5 run summon $zombie"
    foreach ($i in 1..6) { Run "execute as @e[type=zombie,x=72,dx=1,y=-60,dy=1,z=40,dz=1] at @s run summon $zombie" }
    Run 'execute as @e[type=zombie,x=40,dx=1,y=-60,dy=1,z=40,dz=1,limit=5,sort=arbitrary] run data merge entity @s {CustomName:"Keep",PersistenceRequired:0b}'
    $before = Get-Count '@e[type=zombie,x=32,dx=15,y=-64,dy=20,z=32,dz=15]'
    Run 'trio tpsKeeperHostileMobs true'
    $after = Wait-Count '@e[type=zombie,x=32,dx=15,y=-64,dy=20,z=32,dz=15]' { $args[0] -le 133 } 20
    Start-Sleep 2
    $after = Get-Count '@e[type=zombie,x=32,dx=15,y=-64,dy=20,z=32,dz=15]'
    Test-Step 'a crowded chunk goes down to about 128' ($before -eq 256 -and $after -ge 128 -and $after -le 133) "$before -> $after"
    Test-Step 'named ones stay, another chunk too' ((Get-Count '@e[type=zombie,name=Keep]') -eq 5 -and (Get-Count '@e[type=zombie,x=64,dx=15,y=-64,dy=20,z=32,dz=15]') -eq 64)
    Test-Step 'no loot, no experience' ((Get-Count '@e[type=item]') -eq 0 -and (Get-Count '@e[type=experience_orb]') -eq 0) "items $(Get-Count '@e[type=item]')"
    Run 'trio tpsKeeperHostileMobs false', 'kill @e[type=zombie]', 'kill @e[type=item]'; Start-Sleep 2; Run 'kill @e[type=item]'

    # Stuck in a portal: the nether is closed to them.
    $shut = Send-Line 'gamerule allow_entering_nether_using_portals false' 'Game rule|Incorrect|Unknown'
    Run 'fill 20 -60 20 23 -56 20 minecraft:obsidian', 'fill 21 -59 20 22 -57 20 minecraft:nether_portal[axis=x]'
    Run 'summon minecraft:zombie 21.5 -59 20.5 {NoAI:1b,Tags:["in"]}', 'summon minecraft:zombie 22.5 -59 20.5 {NoAI:1b,Tags:["kept"],CustomName:"Kept"}', 'summon minecraft:zombie 26.5 -60 20.5 {NoAI:1b,Tags:["out"]}'
    Start-Sleep 3
    $there = Get-Count '@e[tag=in]'
    Run 'trio tpsKeeperStuckPortalMobs true'; Start-Sleep 4
    $still = Get-Count '@e[tag=in]'
    Run 'execute as @e[type=zombie,tag=trio_stuck] run scoreboard players set @s trio_keeper 28' # as if half a minute had passed
    $gone = Wait-Count '@e[tag=in]' { $args[0] -eq 0 } 8
    Start-Sleep 2
    Test-Step 'a mob stuck in a portal goes' ($there -eq 1 -and $still -eq 1 -and $gone -eq 0) "$there, after 4 s $still, after 30 s $gone"
    Test-Step 'a named one and one outside stay' ((Get-Count '@e[tag=kept]') -eq 1 -and (Get-Count '@e[tag=out]') -eq 1)
    Run 'gamerule allow_entering_nether_using_portals true', 'summon minecraft:zombie 21.5 -59 20.5 {NoAI:1b,Tags:["goes"]}'
    Test-Step 'one that can pass passes' (Wait-Command 'execute in minecraft:the_nether if entity @e[tag=goes,distance=0..]' 8)

    # After a restart the timer runs on.
    Run 'trio tpsKeeperStuckPortalMobs false', 'trio tpsKeeperWitherSkulls true'
    Stop-Server | Out-Null; Start-Again
    Run 'forceload add 0 0', "execute positioned 8 -40 8 run summon $skull"; Start-Sleep 1
    foreach ($i in 1..7) { Run "execute as @e[type=wither_skull] at @s run summon $skull" }
    Test-Step 'and after a restart' ((Wait-Count '@e[type=wither_skull]' { $args[0] -eq 0 } 6) -eq 0)
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally { Complete-Test }
exit $script:failed