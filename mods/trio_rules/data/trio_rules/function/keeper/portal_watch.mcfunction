execute unless block ~ ~ ~ minecraft:nether_portal run return run function trio_rules:keeper/portal_out
scoreboard players add @s trio_keeper 1
execute if score @s trio_keeper matches 30.. run function trio_rules:keeper/remove
