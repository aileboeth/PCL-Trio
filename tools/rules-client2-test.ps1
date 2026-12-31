# trio_rules, second part, with two real clients (offscreen): /mail, the greeting, @NAME, /wlist, the TPS
# line, /transfer and /stop. Exit code = number of failed checks.
param([string]$Engine = '', [int]$Port = 25590, [Parameter(Mandatory)][string]$OutDir)
$Name = 'rulesclient2'; $ExtraProperties = "level-type=minecraft\:flat`ngenerate-structures=false`nonline-mode=false`nwhite-list=false`nenforce-whitelist=false`naccepts-transfers=true"
$early = Split-Path $PSScriptRoot -Parent
$Prepare = {
    param($dir)
    New-Item -ItemType Directory -Force "$dir\horizon-mods", "$dir\config" | Out-Null
    Copy-Item "$early\mods\trio_rules\target\horizon-mod\trio_rules.hmod" "$dir\horizon-mods"
    [IO.File]::WriteAllText("$dir\horizon-mods.txt", "mod.trio_rules:true`n")
    $rules = 'commandMail true', 'commandXpTransfer true', 'commandTransfer true', 'commandWlist true', 'welcomePlayer true', 'fastPingFriend true', 'stopCommandDoubleConfirmation true', 'defaultLoggers tps'
    [IO.File]::WriteAllText("$dir\config\trio_rules.conf", ($rules -join "`n") + "`n")
    [IO.File]::WriteAllText("$dir\config\trio_rules-welcome.txt", "{player}，欢迎！`n在线 {online} 人`n")
}
. "$PSScriptRoot\bot-lib.ps1"
$ctl = "$root\bin\horizon-ctl.exe"
function Run([string[]]$lines) { foreach ($line in $lines) { Send-Line $line | Out-Null } }
function Invoke-Ctl([string]$who) {
    $ErrorActionPreference = 'Continue'; [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $text = (& $ctl --socket "$dir\$who.json" @args 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { "ERROR $text" } else { $text }
}
function Join-Client([string]$who) {
    Invoke-Ctl $who launch --game "$root\bin\horizon-client.exe" --offscreen --resources "$root\horizon\.local\horizon-client\26.3" --game-dir "$dir\client-$who" --server "127.0.0.1:$Port" --name $who --render-distance 3 | Out-Null
    $in = Wait-Line "$who joined the game" 60; Invoke-Ctl $who wait-ready 60 | Out-Null; $in
}
function Test-Said([string]$who, [string]$text, [int]$seconds = 5) { # in the player's own chat
    $end = (Get-Date).AddSeconds($seconds)
    do { $script:chat = Invoke-Ctl $who messages 12; if ($chat -match $text) { return $true }; Start-Sleep -Milliseconds 250 } while ((Get-Date) -lt $end); $false
}
function Say([string]$who, [string]$line) { Invoke-Ctl $who command $line | Out-Null; Start-Sleep -Milliseconds 500 }
function Get-Held([string]$who, [string]$item) { if ((Send-Line "clear $who minecraft:$item 0" 'Found|No items') -match 'Found (\d+)') { [int]$matches[1] } else { 0 } }
try {
    Wait-Started
    Run 'gamerule spawn_mobs false', 'time set noon'
    Test-Step 'the first client joins' (Join-Client Viewer)
    Test-Step 'is greeted' (Test-Said Viewer 'Viewer，欢迎！') $chat.Substring(0, [math]::Min(160, $chat.Length))
    Test-Step 'every line, with its numbers' (Test-Said Viewer '在线 1 人')
    Run 'gamemode survival Viewer', 'item replace entity Viewer hotbar.0 with minecraft:diamond_sword[custom_name="Blade",enchantments={"minecraft:sharpness":5},damage=7]'
    Invoke-Ctl Viewer select 1 | Out-Null
    Invoke-Ctl Viewer key tab down | Out-Null; Start-Sleep 2; Invoke-Ctl Viewer screenshot "$dir\tab.png" | Out-Null; Invoke-Ctl Viewer key tab up | Out-Null

    # Mail to someone who is not there, but has been.
    Say Viewer 'mail send Nobody'; Test-Step 'an unknown name keeps the item' ((Test-Said Viewer '没有找到玩家 Nobody') -and (Get-Held Viewer diamond_sword) -eq 1)
    Join-Client Second | Out-Null; Invoke-Ctl Second quit | Out-Null; Wait-Line 'Second left the game' 15 | Out-Null; Start-Sleep 2
    Say Viewer 'mail send Second'
    Test-Step 'sends to an offline player' ((Test-Said Viewer '向Second发送了') -and (Get-Held Viewer diamond_sword) -eq 0)
    Say Viewer 'mail send Second'; Test-Step 'an empty hand sends nothing' (Test-Said Viewer '请将要发送的物品放在手上')
    Run 'item replace entity Viewer hotbar.0 with minecraft:dirt 10'
    Say Viewer 'mail send Viewer'; Test-Step 'not to oneself' ((Test-Said Viewer '不能将快递发送给自己') -and (Get-Held Viewer dirt) -eq 10)
    Test-Step 'the second client joins' (Join-Client Second)
    Test-Step 'and hears of its mail' (Test-Said Second '你有一件包含1个\[?Blade\]?的快递尚未接收') $chat.Substring(0, [math]::Min(200, $chat.Length))
    Run 'gamemode survival Second'
    Say Viewer 'mail collect 1'; Test-Step 'others cannot take it' ((Test-Said Viewer '只能接收发送给自己的') -and (Get-Held Viewer diamond_sword) -eq 0)
    Say Second 'mail intercept 1'; Test-Step 'nor intercept it' ((Get-Held Second diamond_sword) -eq 0)
    Say Second 'mail collect 1'
    Test-Step 'arrives as it was' (Test-Command 'execute if items entity Second container.* minecraft:diamond_sword[custom_name="Blade",damage=7,enchantments={"minecraft:sharpness":5}]')
    Test-Step 'the sender hears of it' (Test-Said Viewer 'Second接收了一件你发送的快递')
    Say Second 'mail collect 1'; Test-Step 'only once' ((Test-Said Second '不存在单号为1的快递') -and (Get-Held Second diamond_sword) -eq 1)
    # A full bag: 60 dirt lie there, so 4 of the 10 fit.
    Run 'clear Second'; foreach ($i in 0..26) { Run "item replace entity Second inventory.$i with minecraft:stone 64" }; foreach ($i in 0..8) { Run "item replace entity Second hotbar.$i with minecraft:stone 64" }
    Say Viewer 'mail send Second'
    Test-Step 'tells an online player' (Test-Said Second 'Viewer向你发送了10个')
    Say Second 'mail collect'; Test-Step 'a full bag takes nothing' ((Test-Said Second '请检查物品栏是否有充足容量') -and (Get-Held Second dirt) -eq 0)
    Run 'item replace entity Second hotbar.4 with minecraft:dirt 60'
    Say Second 'mail collect'; Test-Step 'takes what fits, the rest waits' ((Test-Said Second '接收了4个物品，但仍有6个物品未能接收') -and (Get-Held Second dirt) -eq 64)
    Say Viewer 'mail list'; Test-Step 'lists it' (Test-Said Viewer '单号2 - 6个')
    Say Viewer 'mail recall'; Test-Step 'the sender takes the rest back' ((Get-Held Viewer dirt) -eq 6 -and (Test-Said Second 'Viewer撤回了一件'))

    # @NAME
    Invoke-Ctl Second chat '@Viewer hello' | Out-Null; Test-Step '@NAME calls a player' ((Test-Said Viewer 'Second @ 了你') -and (Test-Said Second '@Viewer hello'))
    Invoke-Ctl Second chat 'hello @Viewer' | Out-Null; Start-Sleep 1; Invoke-Ctl Viewer messages 1 | Out-Null
    Test-Step 'only at the start of a line' ((Invoke-Ctl Viewer messages 1) -notmatch '了你')

    # Someone else's experience.
    Run 'experience add Second 500 points'; Say Viewer 'xpTransfer Second Viewer all'
    Test-Step 'another player''s experience is theirs' ((Test-Said Viewer '只能转移自己或假人的经验') -and (Get-Number 'data get entity Viewer XpTotal') -eq 0)

    # /wlist
    Say Viewer 'wlist add Second'; Test-Step 'no /wlist without leave' ((Test-Said Viewer '没有操作白名单的权限') -and -not ((Get-Content "$dir\whitelist.json" -Raw) -match 'Second'))
    Run 'wlist permission add Viewer'; Say Viewer 'wlist add Second'
    Test-Step 'with leave it adds' ((Get-Content "$dir\whitelist.json" -Raw) -match 'Second')
    Say Viewer 'wlist'; Test-Step 'and lists' (Test-Said Viewer '白名单共有 1 名玩家：Second')
    Say Viewer 'wlist permission add Second'; Test-Step 'leave is the operators'' to give' (-not ((Get-Content "$dir\config\trio_rules-wlist.txt" -Raw) -match 'Second'))
    Say Viewer 'wlist remove Second'; Test-Step 'and removes' (-not ((Get-Content "$dir\whitelist.json" -Raw) -match 'Second'))

    Say Viewer 'log tps'; Test-Step 'the TPS line can be hidden' (Test-Said Viewer '已隐藏 TPS')
    # /transfer: here, to the same server.
    Say Viewer 'transfer bad;host'; Test-Step 'refuses what is no address' (Test-Said Viewer '用法：/transfer')
    $script:mark = @(Get-Content $log).Count
    Invoke-Ctl Second command "transfer 127.0.0.1 $Port" | Out-Null
    Test-Step 'a player transfers' ((Wait-Line 'Second left the game' 15) -and (Wait-Line 'Second joined the game' 30))

    # Parcels outlive a restart, and /stop wants to hear it twice.
    Run 'item replace entity Viewer hotbar.0 with minecraft:emerald 3'; Say Viewer 'mail send Second'
    Say Viewer 'stop'; Start-Sleep 1; Test-Step 'no /stop for a player' (-not $server.HasExited -and -not (Test-Said Viewer '再次执行此条指令' 1))
    Run 'op Viewer'; Start-Sleep 1; Say Viewer 'stop'
    Test-Step 'an operator is asked again' ((Test-Said Viewer '再次执行此条指令以确认关闭服务器操作') -and -not $server.HasExited)
    Invoke-Ctl Viewer command stop | Out-Null
    Test-Step 'and the second time it stops' ($server.WaitForExit(30000))
    Start-Again
    Send-Line 'player Rule2 spawn at 0 -60 0' 'joined the game' 30 | Out-Null; Run 'op Rule2'; Start-Sleep 2
    Run 'execute as Rule2 run mail intercept 3'
    Test-Step 'the parcel is there after a restart' ((Get-Held Rule2 emerald) -eq 3)
} catch { $script:failed++; "FAIL  $($_.Exception.Message)" } finally {
    foreach ($who in 'Viewer', 'Second') { Invoke-Ctl $who quit | Out-Null }
    Complete-Test
}
exit $script:failed