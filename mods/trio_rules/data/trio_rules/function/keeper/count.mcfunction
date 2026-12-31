# Over 160 in the chunk: down to 128.
$execute store result score #count trio_keeper if entity @e[type=#trio_rules:hostile,x=$(x),y=-2048,z=$(z),dx=15,dy=4095,dz=15]
execute unless score #count trio_keeper matches 161.. run return 0
scoreboard players remove #count trio_keeper 128
execute store result storage trio_rules:keeper chunk.over int 1 run scoreboard players get #count trio_keeper
function trio_rules:keeper/trim with storage trio_rules:keeper chunk