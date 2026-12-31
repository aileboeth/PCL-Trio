# Named, kept, leashed, ridden and riding mobs stay. The others go without loot.
tag @s remove trio_stuck
scoreboard players reset @s trio_keeper
execute if data entity @s CustomName run return run tag @s add trio_keep
execute if data entity @s {PersistenceRequired:1b} run return run tag @s add trio_keep
execute if data entity @s leash run return run tag @s add trio_keep
execute if data entity @s Passengers[0] run return run tag @s add trio_keep
execute on vehicle run return run tag @s add trio_keep
data merge entity @s {DeathLootTable:"minecraft:empty",Size:0,drop_chances:{mainhand:0f,offhand:0f,head:0f,chest:0f,legs:0f,feet:0f,body:0f}}
kill @s