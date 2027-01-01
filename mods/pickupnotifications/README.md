# Pickup Notifications（Rust 版移植）

把 [Roundaround](https://github.com/Roundaround/mc-fabric-pickup-notifications) 的 Pickup Notifications 3.0.1（MIT）移植到 Horizon：捡起物品和经验时，在屏幕一角显示名称和数量。

- 设置项和原版一样，读写同一个 `config/pickupnotifications.toml`，可以直接用 Java 版的设置文件
- 在 Java 26.3 服务器和单人世界里测过

## 和原版的不同

- 原版要服务器也装，这里只用原版的捡起数据包，任何服务器都能用
- 经验显示的是总经验增加的点数；被经验修补用掉的部分不算在内
- 刚捡到时，图标是稍微放大，原版是纵向拉伸
- 偏移在设置页里分成水平和垂直两项，没有拖动位置的界面

编译：`tools\build-mod.ps1 -Mod pickupnotifications`；测试：`tools\pickup-test.py`。