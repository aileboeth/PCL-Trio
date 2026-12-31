execute store result score #x trio_keeper run data get entity @s Pos[0] 0.0625
execute store result score #z trio_keeper run data get entity @s Pos[2] 0.0625
execute store result storage trio_rules:keeper chunk.x int 16 run scoreboard players get #x trio_keeper
execute store result storage trio_rules:keeper chunk.z int 16 run scoreboard players get #z trio_keeper
function trio_rules:keeper/count with storage trio_rules:keeper chunk