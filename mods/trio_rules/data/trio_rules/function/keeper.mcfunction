# Every second, see src/keeper.rs.
schedule function trio_rules:keeper 20t replace
execute in minecraft:overworld run function trio_rules:keeper/level
execute in minecraft:the_nether run function trio_rules:keeper/level
execute in minecraft:the_end run function trio_rules:keeper/level