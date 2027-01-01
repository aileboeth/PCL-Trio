"""编译前给移植模组加上我们自己的改动（mods-patch/），由 build-native.py 调用。

    python tools/mods_patch.py <模组文件夹>...

Jade：让它在 Java 服务器上也能拿到服务端数据（箱子内容、熔炉进度等），和原版 Jade 的服务端直接通信。
"""
import shutil
import sys
from pathlib import Path

from mods_zh import swap

HERE = Path(__file__).resolve().parent.parent / "mods-patch"


def jade(src):
    here = HERE / "jade_port"
    shutil.copy(here / "java.rs", src / "java.rs")
    shutil.copy(here / "java_handshake.bin", src / "java_handshake.bin")
    swap(src / "lib.rs",
         ("mod harvest;\n", "mod harvest;\npub mod java;\n", 1),
         ("        let hello = Compound::from([(\"version\".into(), Tag::String(net::PROTOCOL.into()))]);\n",
          "        if !host.has_channel(&PayloadId(net::HELLO.to_owned())) {\n            java::begin();\n            return;\n        }\n        java::end();\n"
          "        let hello = Compound::from([(\"version\".into(), Tag::String(net::PROTOCOL.into()))]);\n", 1),
         ("        cx::scope(host, || overlay::with(overlay::Overlay::disconnect));\n",
          "        java::end();\n        cx::scope(host, || overlay::with(overlay::Overlay::disconnect));\n", 1),
         ("        let Some(data) = data else { return };\n",
          "        let Some(data) = data else { return };\n        if java::receive(&payload.channel, data) {\n            return;\n        }\n", 1))
    swap(src / "overlay.rs",
         ("            let wanted = wanted(&Ctx { h, n, a: &a, cfg: &cfg });\n",
          "            let wanted = crate::java::known(a.block().is_some(), wanted(&Ctx { h, n, a: &a, cfg: &cfg }));\n", 1),
         ("fn request(h: &dyn ClientHost, a: &Accessor, wanted: &[&str]) {\n",
          "fn request(h: &dyn ClientHost, a: &Accessor, wanted: &[&str]) {\n"
          "    if crate::java::request(a, wanted, cfg().plugin.get(&id(\"minecraft:item_storage.sort\"))) {\n        return;\n    }\n", 1))
    swap(src / "net.rs",
         ("pub fn read(bytes: &[u8]) -> Option<Compound> {\n",
          "/// A tag of any kind and the bytes it took.\npub fn read_any(bytes: &[u8]) -> Option<(Tag, usize)> {\n"
          "    let mut r = Reader(bytes);\n    let [id] = r.take()?;\n    let tag = r.body(id, 0)?;\n    Some((tag, bytes.len() - r.0.len()))\n}\n\n"
          "pub fn read(bytes: &[u8]) -> Option<Compound> {\n", 1))
    tick = src / "game/tick.rs"
    swap(tick,
         ("    mod_jade_port::tick_client(game, &Eyes { clip: &clip, darkness, digs, item });\n",
          "    mod_jade_port::java::exchange(game, &Line(game));\n"
          "    mod_jade_port::tick_client(game, &Eyes { clip: &clip, darkness, digs, item });\n"
          "    mod_jade_port::java::exchange(game, &Line(game));\n", 1))
    with open(tick, "a", encoding="utf-8", newline="\n") as file:
        file.write((here / "link.rs").read_text("utf-8").replace("\r\n", "\n"))


PATCHES = {"jade_port": jade}


def apply(folder):
    folder = Path(folder)
    if folder.name in PATCHES:
        PATCHES[folder.name](folder / "src")
        print(f"{folder.name}: 已加上我们的改动")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    for name in sys.argv[1:]:
        apply(name)