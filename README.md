# PCL Trio

一个启动器，三种 Minecraft：**Java 版**、**基岩版**、**Rust 版**。

> **这是第三方修改版。** PCL Trio 由 aileboeth 独立维护，基于 [PCL Symbio Edition](https://github.com/Hydrogen-Peroxide/PCL-Symbio-Edition) 2.18.2 修改；
> 它的上游是 [PCL CE](https://github.com/PCL-Community/PCL2-CE)，而 PCL（Plain Craft Launcher）的原作者是 **龙腾猫跃**（[赞助原作者](https://ifdian.net/a/LTCat)）。
> PCL Trio 不是 PCL 官方版本，和上面这些项目都没有隶属关系，遇到问题请在[本仓库反馈](https://github.com/aileboeth/PCL-Trio/issues)，不要去打扰它们。

![首页](docs/images/home.png)

## 下载

到 [Releases](https://github.com/aileboeth/PCL-Trio/releases) 下载，系统要求 Windows 10 / 11 64 位：

- **`PCL-Trio-Setup-版本号.exe`**：安装程序，不需要管理员权限，会放一个桌面快捷方式。
- **`PCL-Trio-版本号-x64.exe`**：单个文件，放在自己的文件夹里直接运行。

程序没有代码签名，Windows 可能会提示“已保护你的电脑”，点“更多信息 → 仍要运行”。

新版本会自动下载，重启启动器时装好；在 **设置 → 软件更新** 里可以改成只提示或关闭。

## Rust 版

用 Rust 重写的 Minecraft 26.3 客户端，由开源项目 [Horizon](https://github.com/horizon-rust/horizon) 修改而来（不是 Horizon 官方版本）。

1. 点右上角头像，登录**拥有 Minecraft Java 版的正版账号**。
2. 首页切到 **Rust 版**，点 **安装 Rust 版**。
3. 启动器会下载客户端（约 73 MB），再用你自己的游戏文件生成资源。缺少的游戏文件从 Mojang 下载，做完自动启动。

安装包和仓库里都**不包含** Minecraft 的代码、贴图或声音。

可以装多个版本，每个版本的存档和模组分开放，按键和画面设置会自动带过去：

| 版本 | 内容 |
| --- | --- |
| 26.3 | 自己修改的 Horizon，包含假人和生电规则 |
| 26.4.1 | 官方 Horizon，编入投影（Litematica）、投影打印机、MiniHUD、Tweakeroo、TweakerMore、Inventory Profiles Next、Jade、Zoomify、Controlling 和小地图；也能进 26.3 的服务器 |

26.4.1 由 GitHub Actions 编译（`.github/workflows/rust-mods.yml`），模组版本在 `tools/rust-mods.json`，Tweakeroo、TweakerMore 和 MiniHUD 的中文由 `mods-zh/` 补上；各模组的源码和许可证在安装包的 `horizon-native-mods` 里。

## 限制

- 基岩版只能启动系统里已经装好的版本。
- CurseForge 搜索不可用（没有 API Key），Modrinth 正常。
- 只有 x64 版本。

## 仓库里有什么

| 文件夹 | 内容 |
| --- | --- |
| `launcher/` | 启动器源码。第一个提交是原样的 PCL Symbio Edition 2.18.2-hotfix.2，之后都是 PCL Trio 的改动 |
| `patches/` | 对 Horizon（提交 `c666da0ce8ba97d5542e9d321d40f9df10455e29`）的修改：并行刷怪、假人 `/player`、快速红石等规则、显存不足时不再崩溃 |
| `mods/` | Rust 版服务器用的规则模组（WASM，一份文件各种 CPU 通用） |
| `docs/` | [启动器用法](docs/启动器用法.md)、[假人用法](docs/假人用法.md)、[规则模组用法](docs/规则模组用法.md) |
| `tools/` | 编译、测试、打包脚本 |

### 自己编译

启动器需要 .NET 10 SDK（路径写在脚本开头，按自己的电脑改）：

```powershell
powershell -ExecutionPolicy Bypass -File tools\build-launcher.ps1    # app\PCL Trio.exe
powershell -ExecutionPolicy Bypass -File tools\build-installer.ps1   # run\release\，需要 NSIS
```

Rust 版：把 Horizon 的上述提交取到 `horizon\`，依次应用 `patches\` 里的补丁，然后运行 `tools\build-client.ps1`。

## 许可证

- `launcher/`：PCL Symbio Edition 的部分为 [GPL-3.0](launcher/LICENSE)，来自原版 PCL 的部分遵循[《PCL 分发有限许可》与《PCL 存储库合理使用指南》](<launcher/Plain Craft Launcher 2/LICENCE>)；第三方内容见 [NOTICE](launcher/NOTICE)。
- `patches/`、`mods/` 和 Rust 版客户端：LGPL-3.0-or-later，与 Horizon 相同。
- 其余文件：GPL-3.0。

非 Minecraft 官方产品，未经 Mojang 或 Microsoft 批准，也不与它们关联。请通过官方渠道购买正版 Minecraft。

---

**English:** PCL Trio is an unofficial, third-party Windows launcher for Minecraft Java Edition, Bedrock Edition and a Rust edition (a modified [Horizon](https://github.com/horizon-rust/horizon) 26.3 client). It is based on PCL Symbio Edition; PCL was created by LTCat (龙腾猫跃). The Rust edition needs an account that owns Java Edition; no Minecraft files are distributed here. Not approved by or associated with Mojang or Microsoft.
