# Functional test of what the bots can be told to do (/player NAME use, attack, move, look, ...), on a flat
# world. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25598, [Parameter(Mandatory)][string]$OutDir)
$Name = 'actions'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false"
. "$PSScriptRoot\bot-lib.ps1"
# Quiet commands: no answer to wait for.
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
# The bot at 0.5 -60 0.5 looking south at the block in front of it, with nothing else about.
function Reset-Bot([string]$look = '0.5 -59.5 2.5') {
    Run 'player Act1 stop', 'kill @e[type=!player]', 'clear Act1', 'fill -3 -60 -3 3 -57 12 minecraft:air', 'tp Act1 0.5 -60 0.5 0 0', "player Act1 look at $look"
}
$cow = 'summon minecraft:cow 0.5 -60 2.5 {NoAI:1b,PersistenceRequired:1b}'

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'gamerule random_tick_speed 0', 'time set noon'
    Send-Line 'player Act1 spawn at 0 -60 0' 'joined the game' 30 | Out-Null
    Start-Sleep 3
    Test-Step 'orders to nobody are refused' (Send-Line 'player Nobody attack' 'is not a bot')

    # Looking.
    foreach ($case in @('look north', 180), @('look east', -90), @('turn back', 90), @('look 30 10', 30)) {
        Run "player Act1 $($case[0])"
        $yaw = Get-Number 'data get entity Act1 Rotation[0]'
        Test-Step $case[0] ([math]::Abs((($yaw - $case[1]) % 360 + 540) % 360 - 180) -lt 0.1) "yaw $yaw"
    }

    # Attack.
    Reset-Bot '0.5 -59.3 2.5'
    Run $cow, 'player Act1 attack once'
    Test-Step 'attack once hurts a cow' ((Get-Number 'data get entity @e[type=cow,limit=1] Health') -lt 10)
    Run 'kill @e[type=!player]', $cow, 'player Act1 attack continuous'
    Start-Sleep 2
    Test-Step 'a held attack does not hit it again and again' ((Get-Number 'data get entity @e[type=cow,limit=1] Health') -ge 9)
    Run 'player Act1 attack interval 11'
    Test-Step 'attack interval kills it' (Wait-Command 'execute unless entity @e[type=cow]' 12)
    Reset-Bot '0.5 -59.8 2.5'
    Run 'summon minecraft:item 0.5 -59.9 2 {Item:{id:"minecraft:dirt",count:1},PickupDelay:32767}', 'player Act1 attack once'
    Start-Sleep 1
    Test-Step 'an item in the way does not get it kicked' ((Get-Count '@a[name=Act1]') -eq 1)

    # Digging: once, and again in the same place as at a cobblestone generator.
    Reset-Bot
    Run 'setblock 0 -60 2 minecraft:dirt', 'player Act1 attack continuous'
    Test-Step 'digs a block' (Wait-Command 'execute if block 0 -60 2 minecraft:air' 5)
    Run 'setblock 0 -60 2 minecraft:dirt'
    Test-Step 'digs the next one in the same place' (Wait-Command 'execute if block 0 -60 2 minecraft:air' 5)
    Run 'setblock 0 -60 2 minecraft:short_grass', 'setblock 0 -60 3 minecraft:short_grass'
    Test-Step 'breaks grass at once' (Wait-Command 'execute if blocks 0 -60 2 0 -60 3 0 -58 2 all' 2)
    Run 'setblock 0 -60 2 minecraft:obsidian'
    Start-Sleep 1
    Run 'player Act1 stop'
    Start-Sleep 2
    Test-Step 'stop ends a dig' (Test-Command 'execute if block 0 -60 2 minecraft:obsidian')

    # Use: a block, an item on a block, an item in the air, an entity.
    Reset-Bot '0.5 -59.9 2.5'
    Run 'setblock 0 -60 2 minecraft:lever[face=floor,facing=north]', 'player Act1 use once'
    Test-Step 'use pulls a lever' (Test-Command 'execute if block 0 -60 2 minecraft:lever[powered=true]')
    Reset-Bot '0.5 -60 2.5'
    Run 'give Act1 minecraft:stone 3', 'player Act1 use once'
    Test-Step 'use places a block' (Test-Command 'execute if block 0 -60 2 minecraft:stone')
    Reset-Bot
    Run 'setblock 0 -60 2 minecraft:chest', 'give Act1 minecraft:ender_pearl 3', 'player Act1 use once'
    Test-Step 'a chest takes the click, not the pearl in the hand' ((Send-Line 'clear Act1 minecraft:ender_pearl 0' 'Found|No items') -match '3')
    Reset-Bot '0.5 -55 9'
    Run 'give Act1 minecraft:bow', 'give Act1 minecraft:arrow 5', 'player Act1 use continuous'
    Start-Sleep 2
    Run 'player Act1 stop'
    Test-Step 'draws and shoots a bow' (Wait-Command 'execute if entity @e[type=arrow]' 3)
    Reset-Bot '0.5 -59.3 2.5'
    Run 'give Act1 minecraft:shears', 'summon minecraft:sheep 0.5 -60 2.5 {NoAI:1b}', 'player Act1 use once'
    Test-Step 'use shears a sheep' ((Send-Line 'data get entity @e[type=sheep,limit=1] Sheared' 'following|No entity') -match '1b')

    # The hands and the bag.
    Reset-Bot
    Run 'give Act1 minecraft:dirt 5', 'player Act1 drop once'
    Test-Step 'drops one' (Wait-Command 'execute if entity @e[type=item,nbt={Item:{id:"minecraft:dirt",count:1}}]' 3)
    Run 'player Act1 swapHands'
    Test-Step 'swaps hands' (Test-Command 'execute if items entity Act1 weapon.offhand minecraft:dirt')
    Run 'player Act1 hotbar 3'
    Test-Step 'hotbar slot' ((Get-Number 'data get entity Act1 SelectedItemSlot') -eq 2)
    Run 'give Act1 minecraft:stone 64', 'give Act1 minecraft:stick 1', 'player Act1 dropStack all'
    Test-Step 'drops everything' (Test-Command 'execute unless items entity Act1 container.* * unless items entity Act1 weapon.offhand *')

    # Moving.
    $way = @{}
    foreach ($how in 'walk', 'sprint', 'sneak') {
        Reset-Bot
        Run 'fill -3 -60 -3 3 -57 40 minecraft:air', 'player Act1 look south'
        if ($how -ne 'walk') { Run "player Act1 $how" }
        Run 'player Act1 move forward'
        Start-Sleep 2
        Run 'player Act1 move'
        $way[$how] = [math]::Round((Get-Number 'data get entity Act1 Pos[2]') - 0.5, 1)
    }
    Test-Step 'walks, faster in a sprint, slower sneaking' ($way.walk -gt 5 -and $way.sprint -gt $way.walk + 1 -and $way.sneak -lt $way.walk / 2 -and $way.sneak -gt 0.5) "walk $($way.walk), sprint $($way.sprint), sneak $($way.sneak)"
    Reset-Bot
    Run 'player Act1 jump continuous'
    $top = -60.0; foreach ($i in 1..12) { $top = [math]::Max($top, (Get-Number 'data get entity Act1 Pos[1]')) }
    Test-Step 'jumps' ($top -gt -59.5 -and $top -lt -58.6) "up to $top"
    Reset-Bot
    Run 'summon minecraft:minecart 0.5 -60 2', 'player Act1 mount'
    Test-Step 'gets into a minecart' (Test-Command 'execute as Act1 on vehicle if entity @s[type=minecart]')
    Run 'player Act1 dismount'
    Test-Step 'gets out' (-not (Test-Command 'execute as Act1 on vehicle if entity @s[type=minecart]'))
    Run 'kill @e[type=minecart]', 'summon minecraft:oak_boat 0.5 -60 2.5', 'player Act1 mount'
    Test-Step 'gets into a boat' (Test-Command 'execute as Act1 on vehicle if entity @s[type=oak_boat]')
    Run 'player Act1 dismount', 'kill @e[type=!player]'
    Test-Step 'nothing to ride is said' (Send-Line 'player Act1 mount' 'found nothing to ride')

    # A restart brings it back where it was, still at work.
    Reset-Bot '0.5 -59.3 2.5'
    Run 'player Act1 attack interval 11', 'player Act1 sneak'
    Stop-Server
    Start-Again
    Test-Step 'comes back after a restart' (Wait-Line 'Act1 joined the game' 30)
    Start-Sleep 2
    Test-Step 'where it was' ((Get-Count '@a[name=Act1,x=0.5,y=-60,z=0.5,distance=..0.3]') -eq 1)
    Run $cow
    Test-Step 'and goes on with its work' (Wait-Command 'execute unless entity @e[type=cow]' 12)
    Send-Line 'player Act1 kill' 'left the game' | Out-Null
    Stop-Server
    Start-Again
    Start-Sleep 4
    Test-Step 'a removed bot stays away' ((Send-Line 'list' 'players online') -match 'There are 0')
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally { Complete-Test }
exit $script:failed
