# Functional test of what the bots do unasked (trio-bot-habits): refill, shulkers, tools, fish, sleep.
# On a flat world. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25597, [Parameter(Mandatory)][string]$OutDir)
$Name = 'habits'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false`ntrio-bot-habits=shulkers,tools,fish,sleep"
. "$PSScriptRoot\bot-lib.ps1"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Test-Items([string]$slot, [string]$item) { Test-Command "execute if items entity Hab1 $slot $item" }

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'time set noon'
    Send-Line 'player Hab1 spawn at 0 -60 0' 'joined the game' 30 | Out-Null
    Start-Sleep 3

    # Refill, from the bag and from a box, without making or losing any.
    Run 'clear Hab1', 'player Hab1 hotbar 1', 'item replace entity Hab1 inventory.5 with minecraft:stone 60', 'item replace entity Hab1 hotbar.0 with minecraft:stone 8'
    Start-Sleep 1
    Test-Step 'refills the hand from the bag' (Test-Items 'hotbar.0' 'minecraft:stone[count=64]')
    Test-Step 'and leaves the rest' (Test-Items 'inventory.5' 'minecraft:stone[count=4]')
    Run 'clear Hab1', 'item replace entity Hab1 inventory.3 with minecraft:shulker_box[container=[{slot:2,item:{id:"minecraft:dirt",count:64}},{slot:5,item:{id:"minecraft:stone",count:9}}]]', 'item replace entity Hab1 weapon.offhand with minecraft:dirt 4'
    Start-Sleep 1
    Test-Step 'refills the off hand from a shulker box' (Test-Items 'weapon.offhand' 'minecraft:dirt[count=64]')
    $box = Send-Line 'data get entity Hab1 Inventory' 'Hab1 has'
    Test-Step 'and the box keeps the rest' ($box -match 'count: 4, id: "minecraft:dirt"|id: "minecraft:dirt", count: 4' -and $box -match 'minecraft:stone') $box.Substring([math]::Max(0, $box.Length - 60))
    Run 'clear Hab1', 'item replace entity Hab1 hotbar.0 with minecraft:stone 9', 'item replace entity Hab1 inventory.5 with minecraft:stone 20'
    Start-Sleep 1
    Test-Step 'does not refill early' (Test-Items 'hotbar.0' 'minecraft:stone[count=9]')

    # Tools.
    Run 'clear Hab1', 'item replace entity Hab1 inventory.7 with minecraft:diamond_pickaxe', 'item replace entity Hab1 inventory.8 with minecraft:iron_axe', 'item replace entity Hab1 hotbar.0 with minecraft:iron_pickaxe[enchantments={"minecraft:mending":1},damage=242]'
    Start-Sleep 1
    Test-Step 'puts a worn Mending pickaxe away for another pickaxe' ((Test-Items 'hotbar.0' 'minecraft:diamond_pickaxe') -and (Test-Items 'inventory.7' 'minecraft:iron_pickaxe'))
    Run 'clear Hab1', 'item replace entity Hab1 inventory.7 with minecraft:iron_shovel', 'item replace entity Hab1 hotbar.0 with minecraft:wooden_shovel[damage=58]', 'setblock 0 -60 2 minecraft:dirt', 'player Hab1 look at 0.5 -59.5 2.5', 'player Hab1 attack continuous'
    Test-Step 'replaces a broken shovel' (Wait-Command 'execute if items entity Hab1 hotbar.0 minecraft:iron_shovel' 6)
    Run 'player Hab1 stop', 'setblock 0 -60 2 minecraft:air'

    # Fishing: a pond with the bot at its edge; time runs fast.
    Run 'clear Hab1', 'fill -6 -61 2 6 -61 16 minecraft:water', 'fill -6 -62 2 6 -62 16 minecraft:water', 'tp Hab1 0.5 -60 0.5 0 25', 'item replace entity Hab1 hotbar.0 with minecraft:fishing_rod[enchantments={"minecraft:lure":3,"minecraft:unbreaking":3}]', 'player Hab1 use once'
    Test-Step 'casts' (Wait-Command 'execute if entity @e[type=fishing_bobber]' 3)
    Send-Line 'tick sprint 3000' 'Sprint completed' 120 | Out-Null
    $caught = Send-Line 'execute store result score fish fish run clear Hab1 *[!damage] 0' '' ; Start-Sleep -Milliseconds 300
    $count = Send-Line 'clear Hab1 *[!damage] 0' 'Found|No items'
    Test-Step 'catches fish by itself' ($count -match 'Found (\d+)' -and [int]$matches[1] -ge 3) $count.Substring([math]::Max(0, $count.Length - 60))
    Test-Step 'and has cast again' (Wait-Command 'execute if entity @e[type=fishing_bobber]' 3)

    # Sleep.
    Run 'clear Hab1', 'player Hab1 stop', 'kill @e[type=!player]', 'fill -6 -61 2 6 -61 16 minecraft:grass_block', 'tp Hab1 0.5 -60 0.5', 'setblock 1 -60 2 minecraft:red_bed[part=head,facing=south]', 'setblock 1 -60 1 minecraft:red_bed[part=foot,facing=south]'
    Start-Sleep 3
    $occupied = 'execute if block 1 -60 2 minecraft:red_bed[occupied=true]'
    Test-Step 'does not sleep by day' (-not (Test-Command $occupied))
    # More sleepers asked for than there are players: the night goes on.
    Run 'gamerule players_sleeping_percentage 200', 'time set midnight'
    Test-Step 'goes to bed at night' (Wait-Command $occupied 5)
    Run 'player Hab1 jump continuous'
    Start-Sleep 1
    Test-Step 'gets up for an order' (-not (Test-Command $occupied))
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally { Complete-Test }
exit $script:failed
