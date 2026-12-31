# The game does not say that a teleport failed, and one that just came through stands in a portal too:
# only who has not left it for 30 seconds is stuck. Those found in one are watched; 40 others drawn by lot
# are looked at (all of 768 at once took the phone 75 ms).
execute as @e[type=#trio_rules:hostile,tag=trio_stuck,distance=0..] at @s run function trio_rules:keeper/portal_watch
execute as @e[type=#trio_rules:hostile,tag=!trio_stuck,tag=!trio_keep,distance=0..,sort=random,limit=40] at @s if block ~ ~ ~ minecraft:nether_portal run tag @s add trio_stuck