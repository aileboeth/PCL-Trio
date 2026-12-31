# 100 wither skulls or more in a dimension: all of them go.
execute if data storage trio_rules:keeper {on:{skulls:1b}} store result score #skulls trio_keeper if entity @e[type=minecraft:wither_skull,distance=0..]
execute if data storage trio_rules:keeper {on:{skulls:1b}} if score #skulls trio_keeper matches 100.. run kill @e[type=minecraft:wither_skull,distance=0..]
# One hostile mob drawn by lot: the fuller a chunk, the sooner it is looked at.
execute if data storage trio_rules:keeper {on:{hostile:1b}} as @e[type=#trio_rules:hostile,distance=0..,sort=random,limit=1] run function trio_rules:keeper/chunk
# In a portal for half a minute on end: it does not get through.
execute if data storage trio_rules:keeper {on:{portal:1b}} run function trio_rules:keeper/portal