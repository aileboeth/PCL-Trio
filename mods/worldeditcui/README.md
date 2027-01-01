# WorldEdit CUI（Rust 版移植）

把 [WorldEditCUI](https://github.com/EngineHub/WorldEditCUI)（WorldEditCUI team and contributors，EPL-2.0）移植到 Horizon：用创世神选好的区域显示成线框。源码按 EPL-2.0 提供，许可证见 `LICENSE`。

- 支持长方体、椭球、圆柱、多边形和多面体，颜色是原版的默认值
- 打招呼和收选区都走原版的 `worldedit:cui` 频道，服务器只需要装 WorldEdit
- 两个快捷键默认不绑定：显示或隐藏选区、清除选区
- 用真的 WorldEdit 7.4.6（Fabric 26.3）测过，多面体只有规则测试

## 和原版的不同

- 不能改颜色，也没有区块边界显示
- 服务器画的跟随视线的选区点（`~`）不支持
- 圆柱和椭球每格一圈，最外一圈也画；原版少画一圈

编译：`tools\build-mod.ps1 -Mod worldeditcui`；测试：`tools\wecui-test.py`。