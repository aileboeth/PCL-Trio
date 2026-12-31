# Functional test of the trio_rules mod (InventoryMending, /xpbottle) on a throwaway flat server on this PC,
# with bots as the players. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25594, [Parameter(Mandatory)][string]$OutDir)
$Name = 'rules'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false"
$early = Split-Path $PSScriptRoot -Parent
$engineDir = if ($Engine) { Split-Path $Engine } else { "$early\bin\dev" }
Copy-Item "$early\deploy\horizon-wasm-std.wasm" $engineDir -Force
$Prepare = {
    param($dir)
    New-Item -ItemType Directory -Force "$dir\horizon-mods" | Out-Null
    Copy-Item "$early\mods\trio_rules\target\horizon-mod\trio_rules.hmod" "$dir\horizon-mods"
    [IO.File]::WriteAllText("$dir\horizon-mods.txt", "mod.trio_rules:true`n")
}
. "$PSScriptRoot\bot-lib.ps1"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Get-Data([string]$what) { (Send-Line "data get entity Rule1 $what" 'has the following|No entity|Found no') -replace '^.*entity data: ', '' }
function Get-Xp { [int](Get-Number 'data get entity Rule1 XpTotal') }
function Get-Damage([string]$slot) { # a whole tool has no damage to read
    $at = switch ($slot) { 'hotbar.0' { 'Inventory[{Slot:0b}]' } 'inventory.4' { 'Inventory[{Slot:13b}]' } 'weapon.offhand' { 'equipment.offhand' } }
    [int](Get-Number "data get entity Rule1 $at.components.`"minecraft:damage`"")
}
$pick = 'minecraft:iron_pickaxe[enchantments={"minecraft:mending":1},damage=DD]'
function Give([string]$slot, [int]$damage) { Run "item replace entity Rule1 $slot with $($pick.Replace('DD', "$damage"))" }
function Drop-Orb([int]$value, [int]$count = 1) { Run "summon minecraft:experience_orb 0.5 -60 0.5 {Value:$value,Count:$count}"; Start-Sleep -Milliseconds 900 }
function Reset-Bot { Run 'clear Rule1', 'kill @e[type=experience_orb]', 'experience set Rule1 0 levels', 'experience set Rule1 0 points', 'data get entity Rule1 XpTotal' }

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'gamerule random_tick_speed 0'
    foreach ($n in 1, 2) { Send-Line "player Rule$n spawn at $(($n - 1) * 20) -60 0" 'joined the game' 30 | Out-Null }
    Start-Sleep 3
    Run 'tp Rule1 0.5 -60 0.5'

    # Off: vanilla only repairs what is worn or held.
    Give 'inventory.4' 20; Drop-Orb 5
    Test-Step 'off: the bag is not repaired' ((Get-Damage 'inventory.4') -eq 20 -and (Get-Xp) -eq 5) "xp $(Get-Xp)"
    Test-Step 'off: no /xpbottle' ((Send-Line 'execute as Rule1 run xpbottle 100' 'Unknown|Incorrect|error') -ne $null)
    Test-Step 'switches on' ((Send-Line 'trio InventoryMending true' 'InventoryMending = true') -and (Send-Line 'trio ExperienceBottleConversion true' 'Conversion = true'))

    # 5 points repair 10.
    $xp = Get-Xp; Give 'inventory.4' 20; Drop-Orb 5
    Test-Step 'repairs in the bag, two for a point' ((Get-Damage 'inventory.4') -eq 10) "damage $(Get-Damage 'inventory.4')"
    Test-Step 'and the used-up orb gives nothing' ((Get-Xp) -eq $xp) "xp $xp -> $(Get-Xp)"
    # The rest is experience: 10 damage = 5 points, 12 left of 17.
    Drop-Orb 17
    Test-Step 'the rest is experience' ((Get-Damage 'inventory.4') -eq 0 -and (Get-Xp) -eq $xp + 12) "xp $xp -> $(Get-Xp)"

    # In turn, worn, held and in the bag; one point each, and the turn goes on with the next orb.
    Run 'clear Rule1'; $xp = Get-Xp
    Give 'hotbar.0' 20; Give 'inventory.4' 20; Give 'weapon.offhand' 20; Run 'player Rule1 hotbar 1'
    Drop-Orb 4
    $a = Get-Damage 'hotbar.0'; $b = Get-Damage 'inventory.4'; $c = Get-Damage 'weapon.offhand'
    Test-Step 'shares it out in turn' ("$a $b $c" -eq '16 18 18') "$a $b $c"
    Drop-Orb 1
    $a = Get-Damage 'hotbar.0'; $b = Get-Damage 'inventory.4'; $c = Get-Damage 'weapon.offhand'
    Test-Step 'the next orb goes on where it stopped' ("$a $b $c" -eq '16 16 18' -and (Get-Xp) -eq $xp) "$a $b $c, xp $xp -> $(Get-Xp)"
    Drop-Orb 1 3; Start-Sleep 1
    $a = Get-Damage 'hotbar.0'; $b = Get-Damage 'inventory.4'; $c = Get-Damage 'weapon.offhand'
    Test-Step 'an orb worth three pickups' (($a + $b + $c) -eq 44 -and (Get-Xp) -eq $xp) "$a $b $c, xp $(Get-Xp)"

    # Merged orbs keep their worth: 3 x 3 points repair 18, and 3 x 7 with 10 damage left leave 16.
    Run 'clear Rule1'; $xp = Get-Xp; Give 'inventory.4' 28; Drop-Orb 3 3; Start-Sleep 1
    Test-Step 'a merged orb is worth the same each time' ((Get-Damage 'inventory.4') -eq 10 -and (Get-Xp) -eq $xp) "damage 28 -> $(Get-Damage 'inventory.4'), xp $xp -> $(Get-Xp)"
    Drop-Orb 7 3; Start-Sleep 1
    Test-Step 'also when a part of it is left' ((Get-Damage 'inventory.4') -eq 0 -and (Get-Xp) -eq $xp + 16) "xp $xp -> $(Get-Xp)"
    Run 'clear Rule1'; $xp = Get-Xp; Give 'hotbar.0' 20; Drop-Orb 3 3; Start-Sleep 1
    Test-Step 'and with the tool in the hand' ((Get-Damage 'hotbar.0') -eq 2 -and (Get-Xp) -eq $xp) "damage 20 -> $(Get-Damage 'hotbar.0'), xp $xp -> $(Get-Xp)"

    # A last odd bit is free, as in the original.
    Run 'clear Rule1'; $xp = Get-Xp; Give 'inventory.4' 3; Drop-Orb 4
    Test-Step 'the last odd bit is free' ((Get-Damage 'inventory.4') -eq 0 -and (Get-Xp) -eq $xp + 3) "xp $xp -> $(Get-Xp)"

    # In a box, and a box in it; the other things stay as they are.
    Run 'clear Rule1'; $xp = Get-Xp
    $inner = '{id:"minecraft:iron_axe",count:1,components:{"minecraft:damage":8,"minecraft:enchantments":{"minecraft:mending":1}}}'
    $deep = '{id:"minecraft:shulker_box",count:1,components:{"minecraft:container":[{slot:9,item:' + $inner + '}]}}'
    $dull = '{id:"minecraft:iron_sword",count:1,components:{"minecraft:damage":7}}'
    Run ('item replace entity Rule1 inventory.2 with minecraft:shulker_box[custom_name="Box",container=[{slot:3,item:' + $inner + '},{slot:4,item:' + $dull + '},{slot:20,item:{id:"minecraft:dirt",count:33}},{slot:21,item:' + $deep + '}]]')
    Drop-Orb 10
    $data = Get-Data 'Inventory'
    $axes = [regex]::Matches($data, 'iron_axe').Count
    Test-Step 'repairs in boxes, and boxes in boxes' ($axes -eq 2 -and $data -notmatch 'damage": 8' -and (Get-Xp) -eq $xp + 2) "xp $xp -> $(Get-Xp)"
    Test-Step 'the box keeps the rest' ($data -match 'damage": 7' -and $data -match '33' -and $data -match 'Box' -and $data -match 'slot: 20' -and $data -match 'slot: 9') $data.Substring(0, [math]::Min(400, $data.Length))
    # Nothing to repair, and things that must not be.
    Run 'clear Rule1', 'item replace entity Rule1 inventory.1 with minecraft:iron_sword[damage=9]'; $xp = Get-Xp; Drop-Orb 6
    Test-Step 'without Mending nothing changes' ((Get-Xp) -eq $xp + 6 -and (Test-Command 'execute if items entity Rule1 inventory.1 *[damage=9]')) "xp $xp -> $(Get-Xp)"
    # The point that was stopped does not eat a later gift.
    Give 'inventory.4' 40; $xp = Get-Xp; Drop-Orb 3; Run 'experience add Rule1 10 points'
    Test-Step 'a later gift arrives whole' ((Get-Xp) -eq $xp + 10) "xp $xp -> $(Get-Xp)"

    # /xpbottle: 95 % of 700 points = 95 bottles.
    Run 'clear Rule1', 'kill @e[type=experience_orb]', 'experience add Rule1 1500 points'; $xp = Get-Xp
    $said = Send-Line 'execute as Rule1 run xpbottle 700' 'Rule1|95|error|Unknown' 5
    Test-Step '700 points make 95 bottles' ((Get-Xp) -eq $xp - 700 -and (Send-Line 'clear Rule1 minecraft:experience_bottle 0' 'Found|No items') -match 'Found 95') "xp $xp -> $(Get-Xp)"
    $xp = Get-Xp
    Run 'execute as Rule1 run xpbottle 7'
    Test-Step 'too little makes nothing' ((Get-Xp) -eq $xp)
    Run 'execute as Rule1 run xpbottle 2000000'
    Test-Step 'more than one has: nothing' ((Get-Xp) -eq $xp)
    Run 'item replace entity Rule1 inventory.0 with minecraft:stone', 'fill 0 -60 5 0 -60 5 minecraft:air'
    foreach ($i in 0..26) { Run "item replace entity Rule1 inventory.$i with minecraft:stone" }
    foreach ($i in 0..8) { Run "item replace entity Rule1 hotbar.$i with minecraft:stone" }
    Run 'item replace entity Rule1 hotbar.3 with minecraft:experience_bottle 60', 'execute as Rule1 run xpbottle 100'
    Test-Step 'no room: nothing' ((Get-Xp) -eq $xp -and (Send-Line 'clear Rule1 minecraft:experience_bottle 0' 'Found|No items') -match 'Found 60')
    Run 'execute as Rule1 run xpbottle 30'
    Test-Step 'fills a started stack' ((Get-Xp) -eq $xp - 30 -and (Send-Line 'clear Rule1 minecraft:experience_bottle 0' 'Found|No items') -match 'Found 64') "xp $xp -> $(Get-Xp)"
    # A bot's points, 90 %, into the asker's bag.
    Run 'clear Rule1', 'experience add Rule2 1000 points', 'execute as Rule1 run xpbottle Rule2 700'
    Test-Step 'a bot: 90 bottles for the asker' ((Get-Number 'data get entity Rule2 XpTotal') -eq 300 -and (Send-Line 'clear Rule1 minecraft:experience_bottle 0' 'Found|No items') -match 'Found 90')

    Run 'execute as Rule1 run xpbottle Rule2 5000'
    Test-Step 'a bot with too little: nothing' ((Get-Number 'data get entity Rule2 XpTotal') -eq 300)
    # /getHeldItemID
    Test-Step 'off: no /getHeldItemID, no /killitem' ((Send-Line 'execute as Rule1 run getHeldItemID' 'Unknown|Incorrect|error') -and (Send-Line 'killitem' 'Unknown|Incorrect|error'))
    Run 'trio commandGetHeldItemID true', 'trio commandKillItem true', 'clear Rule1', 'player Rule1 hotbar 3', 'item replace entity Rule1 hotbar.2 with minecraft:diamond_hoe'
    Test-Step 'the held item''s id' (Send-Line 'execute as Rule1 run getHeldItemID' 'minecraft:diamond_hoe \[C\]' 4)
    Run 'player Rule1 hotbar 4'
    Test-Step 'an empty hand is air' (Send-Line 'execute as Rule1 run getHeldItemID' 'minecraft:air \[C\]' 4)

    # /killitem, in every dimension.
    Run 'kill @e[type=item]', 'execute in minecraft:the_nether run forceload add 0 0'; Start-Sleep 2
    $drop = '{Item:{id:"minecraft:stone",count:3},Age:-32768,PickupDelay:32767}'
    Run "summon minecraft:item 5 -60 5 $drop", "summon minecraft:item 7 -60 5 $drop", "execute in minecraft:the_nether run summon minecraft:item 5 100 5 $drop", 'summon minecraft:armor_stand 9 -60 9'
    Test-Step 'warns first' ((Send-Line 'killitem' '将在5秒后清除 \[取消\]' 4) -and (Get-Count '@e[type=item]') -eq 3)
    Test-Step 'can be called off' (Send-Line 'killitem cancel' '取消了一个任务' 4)
    Start-Sleep 6
    Test-Step 'and nothing goes then' ((Get-Count '@e[type=item]') -eq 3)
    Test-Step 'nothing to call off' (Send-Line 'killitem cancel' '没有任务被取消' 4)
    Test-Step 'clears after five seconds' (Send-Line 'killitem' '清除了3个掉落物' 9)
    foreach ($i in 1..4) { Run "summon minecraft:item $i -60 9 $drop" }
    foreach ($i in 1..7) { Run "execute as @e[type=item] at @s run summon minecraft:item ~3 ~ ~ $drop" }
    $many = Get-Count '@e[type=item]'
    Test-Step 'clears many at once' ((Send-Line 'killitem' "清除了${many}个掉落物" 12) -and $many -gt 400) "$many items"
    Test-Step 'only items' ((Get-Count '@e[type=item]') -eq 0 -and (Get-Count '@e[type=armor_stand]') -eq 1 -and (Get-Count '@a') -eq 2)
    Test-Step 'none left to clear' (Send-Line 'killitem' '没有可清除的掉落物' 9)
    Run 'execute in minecraft:the_nether run forceload remove all'

    # Deaths. A dead bot leaves the game, so it is called back each time.
    function Kill-Bot([string]$where = 'tp Rule2 20.5 -60 0.5') {
        if (-not (Test-Command 'execute if entity @a[name=Rule2]')) { Send-Line 'player Rule2 spawn at 20 -60 0' 'Rule2 joined the game' 30 | Out-Null; Start-Sleep 3 }
        Run $where; Start-Sleep 1
        Send-Line 'kill Rule2' 'Rule2 left the game' 15 | Out-Null
        (Get-Lines) -join "`n"
    }
    $said = Kill-Bot
    Test-Step 'off: no head, no message' ($said -notmatch '死亡位置' -and (Get-Count '@e[type=item]') -eq 0)
    Run 'trio sendPlayerDeathLocation all', 'trio headHunter true'
    $said = Kill-Bot
    Test-Step 'tells where' ($said -match 'Rule2 死亡位置 @ 主世界 -> \[ 20, -60, 0 \] \[C\]')
    $head = Send-Line 'data get entity @e[type=item,limit=1] Item' 'has the following|No entity'
    Test-Step 'drops its own head' ($head -match 'player_head' -and $head -match 'Rule2' -and (Get-Count '@e[type=item]') -eq 1) $head.Substring([math]::Max(0, $head.Length - 170))
    Run 'kill @e[type=item]', 'trio sendPlayerDeathLocation realPlayerOnly', 'gamerule keep_inventory true'
    $said = Kill-Bot
    Test-Step 'realPlayerOnly: not for a bot' ($said -notmatch '死亡位置')
    Test-Step 'a head with keep_inventory too' ((Get-Count '@e[type=item]') -eq 1)
    Run 'kill @e[type=item]', 'trio sendPlayerDeathLocation fakePlayerOnly', 'execute in minecraft:the_nether run forceload add 0 0', 'execute in minecraft:the_nether run fill 0 99 0 8 99 8 minecraft:stone', 'execute in minecraft:the_nether run fill 0 100 0 8 104 8 minecraft:air'
    $said = Kill-Bot 'execute in minecraft:the_nether run tp Rule2 4.5 100 4.5'
    Test-Step 'fakePlayerOnly, in the nether' ($said -match 'Rule2 死亡位置 @ 下界 -> \[ 4, 100, 4 \]')
    Test-Step 'the head is there too' (Test-Command 'execute in minecraft:the_nether if entity @e[type=item,x=4,y=100,z=4,distance=..5]')
    Run 'kill @e[type=item]', 'summon minecraft:zombie 9 -60 9', 'kill @e[type=zombie]'; Start-Sleep 2
    Test-Step 'a mob drops no player head' (-not (Test-Command 'execute if items entity @e[type=item] contents minecraft:player_head'))
    Test-Step 'refuses a value it does not know' (Send-Line 'trio sendPlayerDeathLocation maybe' 'Incorrect|Unknown')

    # The switches are kept.    Stop-Server | Out-Null; Start-Again
    Test-Step 'the switches are kept over a restart' ((Send-Line 'trio' 'sendPlayerDeathLocation = fakePlayerOnly') -and ((Get-Lines) -match 'InventoryMending = true'))
    Test-Step 'switches off' ((Send-Line 'trio InventoryMending false' 'InventoryMending = false') -and (Get-Content "$dir\config\trio_rules.conf" -Raw) -match 'InventoryMending false')
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally { Complete-Test }
exit $script:failed
