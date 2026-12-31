# The trio_rules mod seen by a real client (offscreen): what tells players from bots, and the messages.
# Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25593, [Parameter(Mandatory)][string]$OutDir)
$Name = 'rulesclient'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false`nonline-mode=false`nwhite-list=false`nenforce-whitelist=false"
$early = Split-Path $PSScriptRoot -Parent
$Prepare = {
    param($dir)
    New-Item -ItemType Directory -Force "$dir\horizon-mods", "$dir\config" | Out-Null
    Copy-Item "$early\mods\trio_rules\target\horizon-mod\trio_rules.hmod" "$dir\horizon-mods"
    [IO.File]::WriteAllText("$dir\horizon-mods.txt", "mod.trio_rules:true`n")
    [IO.File]::WriteAllText("$dir\config\trio_rules.conf", "ExperienceBottleConversion true`nheadHunter true`nsendPlayerDeathLocation realPlayerOnly`ncommandGetHeldItemID true`ncommandKillItem true`n")
}
. "$PSScriptRoot\bot-lib.ps1"
$ctl = "$root\bin\horizon-ctl.exe"; $socket = "$dir\control.json"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Invoke-Ctl {
    $ErrorActionPreference = 'Continue'
    $text = (& $ctl --socket $socket @args 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { "ERROR $text" } else { $text }
}
try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'time set noon'
    Send-Line 'player Rule2 spawn at 20 -60 0' 'joined the game' 30 | Out-Null
    Invoke-Ctl launch --game "$root\bin\horizon-client.exe" --offscreen --resources "$root\horizon\.local\horizon-client\26.3" --game-dir "$dir\client" --server "127.0.0.1:$Port" --name Viewer --render-distance 4 | Out-Null
    Test-Step 'a real client joins' (Wait-Line 'Viewer joined the game' 60)
    Invoke-Ctl wait-ready 60 | Out-Null
    Run 'gamemode survival Viewer', 'tp Viewer 0.5 -60 0.5 0 30', 'item replace entity Viewer hotbar.0 with minecraft:netherite_ingot'
    Invoke-Ctl select 1 | Out-Null
    # Everyone may use these: the client is no operator.
    Invoke-Ctl command getHeldItemID | Out-Null
    Invoke-Ctl command killitem | Out-Null
    Test-Step 'a player may warn and clear' (Wait-Line '警告：掉落物将在5秒后清除' 4)
    Start-Sleep 1
    Invoke-Ctl screenshot "$dir\chat.png" | Out-Null
    Test-Step 'and it runs' (Wait-Line '没有可清除的掉落物|清除了' 8)
    Run 'experience add Viewer 1000 points'
    Send-Line 'execute as Rule2 run xpbottle Viewer 700' '' | Out-Null
    Test-Step 'a player is no bot for /xpbottle' ((Get-Number 'data get entity Viewer XpTotal') -eq 1000)
    Test-Step 'a bot''s death is not told' (-not ((Send-Line 'kill Rule2' 'Rule2 left the game' 15) -and ((Get-Lines) -match '死亡位置')))
    Run 'kill @e[type=item]'
    $told = Send-Line 'kill Viewer' 'Viewer 死亡位置' 8
    Test-Step 'a player''s is' ($told -match '主世界 -> \[ 0, -60, 0 \] \[C\]') $told
    Start-Sleep 1
    Test-Step 'with their head' (Test-Command 'execute if items entity @e[type=item] contents minecraft:player_head')
    Invoke-Ctl screenshot "$dir\death.png" | Out-Null
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally {
    Invoke-Ctl quit | Out-Null
    Complete-Test
}
exit $script:failed