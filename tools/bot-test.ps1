# Functional test of the server bots' life (/player spawn, kill): joining, chunks, mobs, physics, saves. A
# throwaway server with online mode and the whitelist on. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25599, [Parameter(Mandatory)][string]$OutDir)
$Name = 'bots'; $ExtraProperties = ''
. "$PSScriptRoot\bot-lib.ps1"
try {
    Wait-Started
# A platform far from the world spawn; the chunk asked about is four chunks off it, held by nothing.
    Send-Line 'forceload add 984 984 1016 1016' 'Marked|force' | Out-Null
    foreach ($i in 1..40) { if ((Send-Line 'execute if loaded 1016 100 1016' 'Test (passed|failed)') -match 'passed') { break }; Start-Sleep -Milliseconds 500 }
    Send-Line 'fill 985 129 985 1015 129 1015 minecraft:bedrock' 'Successfully filled|No blocks' | Out-Null
    Test-Step 'far chunk not loaded before' (Send-Line 'execute if loaded 1080 100 1000' 'Test failed')

    $t = [Diagnostics.Stopwatch]::StartNew()
    Test-Step 'spawn accepted' (Send-Line 'player Farm1 spawn at 1000 136 1000' 'Farm1 is joining')
    Test-Step 'joined with whitelist and online mode on' (Wait-Line 'Farm1 joined the game' 30) "$([math]::Round($t.Elapsed.TotalSeconds, 1)) s"
    Send-Line 'forceload remove all' | Out-Null
    Start-Sleep 3
    Test-Step 'listed as a player' ((Send-Line 'list' 'players online') -match 'Farm1')
    Test-Step 'survival, fell onto the platform' ((Get-Count '@a[name=Farm1,gamemode=survival,x=1000.5,y=130,z=1000.5,distance=..0.6,nbt={OnGround:1b}]') -eq 1)
    # 15 blocks: 12 of damage. Asked for at once, since a fed player heals quickly.
    Send-Line 'tp Farm1 1000.5 145 1000.5' | Out-Null
    $low = 20.0
    foreach ($i in 1..12) { if ((Send-Line 'data get entity Farm1 Health' 'Farm1 has') -match ': ([\d.]+)f') { $low = [math]::Min($low, [double]$matches[1]) }; Start-Sleep -Milliseconds 100 }
    Test-Step 'fall damage' ($low -ge 7 -and $low -le 11) "health down to $low"
    $loaded = $false; foreach ($i in 1..30) { if ((Send-Line 'execute if loaded 1080 100 1000' 'Test (passed|failed)') -match 'passed') { $loaded = $true; break }; Start-Sleep 1 }
    Test-Step 'its chunks load' $loaded
    Send-Line 'effect give Farm1 minecraft:resistance infinite 4 true' | Out-Null
    Send-Line 'summon minecraft:tnt 1003.5 130 1000.5 {fuse:1}' | Out-Null
    Start-Sleep 3
    Test-Step 'an explosion pushes it, and it stays on its feet' ((Get-Count '@a[name=Farm1,x=1000.5,y=130,z=1000.5,distance=..0.6]') -eq 0 -and (Get-Count '@a[name=Farm1,x=985,y=130,z=985,dx=30,dy=1,dz=30,nbt={OnGround:1b}]') -eq 1)
    Send-Line 'tp Farm1 1000.5 130 1000.5' | Out-Null
    Test-Step 'the same name twice is refused' (Send-Line 'player farm1 spawn' 'already online')
    Test-Step 'a bad name is refused' (Send-Line 'player a.b spawn' 'not a player name')
    Test-Step 'kill of nobody is refused' (Send-Line 'player Nobody kill' 'is not a bot')

    # Mobs: night, and ten minutes of ticks as fast as they go.
    Send-Line 'time set midnight' | Out-Null
    Send-Line 'kill @e[type=!player]' | Out-Null
    $before = Get-Count '@e[type=#minecraft:undead]'
    Send-Line 'tick sprint 2400' 'Sprint completed' 200 | Out-Null
    $after = Get-Count '@e[type=#minecraft:undead]'
    Test-Step 'mobs spawn around the bot' ($after -gt $before + 3) "undead $before -> $after"
    Test-Step 'the bot is still there' ((Get-Count '@a[name=Farm1]') -eq 1)

    # Its things are saved and come back.
    Send-Line 'give Farm1 minecraft:diamond 7' 'Gave|Given' | Out-Null
    Test-Step 'removed' (Send-Line 'player Farm1 kill' 'Farm1 left the game' 20)
    Test-Step 'player data saved' (@(Get-ChildItem "$dir\world" -Recurse -Filter '*.dat' | Where-Object { $_.Directory.Name -match 'data' -and $_.Directory.Parent.Name -match 'player' -or $_.Directory.Name -eq 'playerdata' }).Count -ge 1)
    Send-Line 'player Farm1 spawn at 1000 130 1000' 'joined the game' 30 | Out-Null
    Start-Sleep 2
    Test-Step 'inventory kept' ((Send-Line 'clear Farm1 minecraft:diamond 0' 'Found|No items') -match '7')

    # Death: it leaves, and comes back alive.
    Test-Step 'leaves when it dies' (Send-Line 'kill Farm1' 'Farm1 left the game' 20)
    Start-Sleep 1
    Send-Line 'player Farm1 spawn at 1000 130 1000' 'joined the game' 30 | Out-Null
    Start-Sleep 3
    Test-Step 'alive after coming back' ((Send-Line 'data get entity Farm1 Health' 'Farm1 has|No entity') -match '20')

    # Several at once, then a clean stop with bots online.
    foreach ($n in 2..4) { Send-Line "player Farm$n spawn at $(985 + 3 * $n) 130 990" 'is joining' | Out-Null }
    Start-Sleep 5
    Test-Step 'four bots at once' ((Get-Count '@a') -eq 4)
    # In the nether, on the bedrock roof.
    Send-Line 'player Farm4 kill' 'left the game' | Out-Null
    Send-Line 'execute in minecraft:the_nether run player Farm5 spawn at 0 131 0' 'joined the game' 30 | Out-Null
    Start-Sleep 4
    Test-Step 'stands in the nether' ((Send-Line 'data get entity Farm5 Dimension' 'Farm5 has') -match 'the_nether' -and (Send-Line 'data get entity Farm5 Pos' 'Farm5 has') -match '128\.0d')
    Send-Line 'give Farm2 minecraft:emerald 3' 'Gave|Given' | Out-Null
    Send-Line 'tick query' 'Percentiles' | Out-Null
    (Get-Lines | Where-Object { $_ -match 'Average time' } | Select-Object -First 1)

    # The server stops with bots online; what they hold is there after a restart.
    Stop-Server
    Start-Again
    Test-Step 'the bots come back by themselves' (Wait-Line 'Farm2 joined the game' 30)
    Start-Sleep 2
    Test-Step 'inventory kept over a restart' ((Send-Line 'clear Farm2 minecraft:emerald 0' 'Found|No items') -match '3')
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally { Complete-Test }
exit $script:failed
