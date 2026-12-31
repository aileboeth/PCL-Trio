# End-to-end test of a bot's inventory menu with a real client: our Horizon client joins a throwaway server
# (offscreen, no window), right-clicks the bot and clicks slots. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25595, [Parameter(Mandatory)][string]$OutDir)
$Name = 'view'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false`nonline-mode=false`nwhite-list=false`nenforce-whitelist=false"
. "$PSScriptRoot\bot-lib.ps1"
$ctl = "$root\bin\horizon-ctl.exe"; $socket = "$dir\control.json"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Invoke-Ctl {
    $ErrorActionPreference = 'Continue'
    $text = (& $ctl --socket $socket @args 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { "ERROR $text" } else { $text }
}
function Get-Held([string]$who, [string]$item) { # how many, in the bag, the hands, the armor and on the cursor
    if ((Send-Line "clear $who minecraft:$item 0" 'Found|No items') -match 'Found (\d+)') { [int]$matches[1] } else { 0 }
}
function Open-Bot([switch]$Sneak) {
    Invoke-Ctl look-at 0.5 -58.8 3.5 | Out-Null
    if ($Sneak) { Invoke-Ctl key shift down | Out-Null; Start-Sleep -Milliseconds 300 }
    Invoke-Ctl mouse right click | Out-Null
    Start-Sleep -Milliseconds 700
    if ($Sneak) { Invoke-Ctl key shift up | Out-Null }
}
function Test-Open { (Invoke-Ctl state | ConvertFrom-Json).screen -ne 'playing' }

try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'time set noon'
    Send-Line 'player View1 spawn at 0 -60 3' 'joined the game' 30 | Out-Null
    $launched = Invoke-Ctl launch --game "$root\bin\horizon-client.exe" --offscreen --resources "$root\horizon\.local\horizon-client\26.3" --game-dir "$dir\client" --server "127.0.0.1:$Port" --name Viewer --render-distance 4
    Test-Step 'a real client joins' (Wait-Line 'Viewer joined the game' 60) $launched.Substring(0, [math]::Min(80, $launched.Length))
    Invoke-Ctl wait-ready 60 | Out-Null
    Run 'gamemode survival Viewer', 'clear Viewer', 'tp View1 0.5 -60 3.5 180 0', 'tp Viewer 0.5 -60 0.5 0 0'
    Start-Sleep 1

    Run 'item replace entity View1 inventory.0 with minecraft:stone 64', 'item replace entity View1 hotbar.0 with minecraft:dirt 5', 'item replace entity View1 enderchest.3 with minecraft:diamond 7'
    Open-Bot
    Test-Step 'a right click opens its bag' (Test-Open) (Invoke-Ctl state | ConvertFrom-Json).screen
    Invoke-Ctl screenshot "$dir\bag.png" | Out-Null
    Invoke-Ctl click-slot 309 shift | Out-Null; Start-Sleep -Milliseconds 500
    Test-Step 'takes a stack' ((Get-Held View1 stone) -eq 0 -and (Get-Held Viewer stone) -eq 64)
    Invoke-Ctl click-slot 336 | Out-Null; Invoke-Ctl click-slot 344 | Out-Null; Start-Sleep -Milliseconds 500
    Test-Step 'moves one within the bot' (Test-Command 'execute if items entity View1 hotbar.8 minecraft:dirt[count=5]')
    Run 'item replace entity View1 inventory.9 with minecraft:gold_ingot 3'; Start-Sleep -Milliseconds 400
    Test-Step 'shows what the bot gets meanwhile' ((Invoke-Ctl menu) -match 'gold_ingot')

    # Armor and the blank slots.
    Run 'item replace entity Viewer hotbar.7 with minecraft:iron_helmet', 'item replace entity Viewer hotbar.8 with minecraft:iron_boots'; Start-Sleep -Milliseconds 400
    Invoke-Ctl click-slot 7 | Out-Null; Invoke-Ctl click-slot 306 | Out-Null; Start-Sleep -Milliseconds 400
    Test-Step 'a blank slot takes nothing' ((Get-Held View1 iron_helmet) -eq 0 -and (Get-Count '@e[type=item]') -eq 0)
    Invoke-Ctl click-slot 300 | Out-Null; Start-Sleep -Milliseconds 400
    Test-Step 'puts a helmet on it' (Test-Command 'execute if items entity View1 armor.head minecraft:iron_helmet')
    Invoke-Ctl click-slot 8 | Out-Null; Invoke-Ctl click-slot 302 | Out-Null; Start-Sleep -Milliseconds 200
    $boots = (Get-Held View1 iron_boots) + (Get-Held Viewer iron_boots) + (Get-Count '@e[type=item,nbt={Item:{id:"minecraft:iron_boots"}}]')
    Test-Step 'boots do not go on its legs and are not lost' (-not (Test-Command 'execute if items entity View1 armor.legs *') -and $boots -eq 1) "boots: $boots"
    Invoke-Ctl close | Out-Null; Start-Sleep -Milliseconds 400

    # The bot throws its things away while the viewer takes them: none made, none lost.
    Run 'kill @e[type=item]', 'clear Viewer', 'clear View1', 'player View1 hotbar 1'
    foreach ($round in 1..3) {
        Run 'item replace entity View1 hotbar.0 with minecraft:cobblestone 64', 'item replace entity View1 inventory.0 with minecraft:cobblestone 64'
        Open-Bot
        Run 'player View1 drop continuous'
        foreach ($i in 1..6) { Invoke-Ctl click-slot 336 | Out-Null; Invoke-Ctl click-slot (340 + $i % 3) | Out-Null; if ($i -eq 4) { Invoke-Ctl click-slot 309 shift | Out-Null } }
        Invoke-Ctl click-slot 336 shift | Out-Null
        Run 'player View1 stop'
        Invoke-Ctl close | Out-Null; Start-Sleep -Milliseconds 400
    }
    Run 'tp View1 0.5 -60 30.5'
    foreach ($i in 1..12) { Run 'execute as @e[type=item] at Viewer run tp @s ~ ~ ~'; Start-Sleep -Milliseconds 400; if ((Get-Count '@e[type=item]') -eq 0) { break } }
    $bot = Get-Held View1 cobblestone; $viewer = Get-Held Viewer cobblestone
    # Each round put 128 in, over what was left in those two slots: count what the commands replaced.
    Test-Step 'nothing is made while both reach in' ($bot + $viewer -le 384) "bot $bot + viewer $viewer of 384"
    Run 'clear Viewer', 'clear View1', 'tp View1 0.5 -60 3.5 180 0', 'item replace entity View1 hotbar.0 with minecraft:cobblestone 64'; Start-Sleep 1
    Open-Bot
    Run 'player View1 drop continuous'
    foreach ($i in 1..4) { Invoke-Ctl click-slot 336 | Out-Null; Invoke-Ctl click-slot 336 | Out-Null }
    Run 'player View1 stop'
    Invoke-Ctl close | Out-Null; Run 'tp View1 0.5 -60 30.5'
    foreach ($i in 1..12) { Run 'execute as @e[type=item] at Viewer run tp @s ~ ~ ~'; Start-Sleep -Milliseconds 400; if ((Get-Count '@e[type=item]') -eq 0) { break } }
    $bot = Get-Held View1 cobblestone; $viewer = Get-Held Viewer cobblestone
    Test-Step 'and nothing is lost' ($bot + $viewer -eq 64) "bot $bot + viewer $viewer of 64"

    # The ender chest; walking off; the bot leaving under an open menu.
    Run 'clear Viewer', 'tp View1 0.5 -60 3.5 180 0', 'tp Viewer 0.5 -60 0.5 0 0'; Start-Sleep 1
    Open-Bot -Sneak
    Invoke-Ctl screenshot "$dir\ender.png" | Out-Null
    Invoke-Ctl click-slot 303 shift | Out-Null; Start-Sleep -Milliseconds 500
    Test-Step 'sneaking opens its ender chest' ((Get-Held Viewer diamond) -eq 7 -and -not (Test-Command 'execute if items entity View1 enderchest.* *'))
    Run 'tp Viewer 0.5 -60 40.5'; Start-Sleep 1
    Test-Step 'the menu closes out of reach' (-not (Test-Open))
    Run 'tp Viewer 0.5 -60 0.5 0 0'; Start-Sleep 1
    Open-Bot
    $was = Test-Open
    Send-Line 'player View1 kill' 'left the game' | Out-Null; Start-Sleep 1
    Test-Step 'and when the bot leaves' ($was -and -not (Test-Open))
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally {
    Invoke-Ctl quit | Out-Null
    Complete-Test
}
exit $script:failed
