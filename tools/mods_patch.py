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
    # 比较器、校频幽匿感测体和陶罐：客户端不知道它们带有数据，按方块名认。
    swap(src / "accessor.rs",
         ("    let be_kind = be.and_then(|b| b.kind(host)).map(|k| k.id(host)).unwrap_or_default();\n    BlockAcc { at, state, id: state.block().id(host), be, be_kind }\n",
          "    let id = state.block().id(host);\n    let kind = be.and_then(|b| b.kind(host)).map(|k| k.id(host));\n"
          "    let unseen = matches!(id.as_str(), \"minecraft:comparator\" | \"minecraft:calibrated_sculk_sensor\" | \"minecraft:decorated_pot\");\n"
          "    let be_kind = kind.unwrap_or_else(|| if unseen { id.clone() } else { String::new() });\n"
          "    BlockAcc { at, state, id, be, be_kind }\n", 1),
         ("    fn clone_item(&self) -> Option<ItemStack>;\n",
          "    fn clone_item(&self) -> Option<ItemStack>;\n    /// What the client itself holds of an entity.\n    fn known(&self, id: u32) -> crate::seen::Known;\n", 1))
    # 客户端自己就知道的实体信息：村民职业、展示框里的物品、画。
    swap(src / "overlay.rs",
         ("        a.data = kept.clone().unwrap_or_default();\n",
          "        a.data = kept.clone().unwrap_or_default();\n"
          "        let own = a.entity().filter(|_| a.get(\"$nbt\").is_none()).and_then(|e| crate::java::view(h, n, e));\n"
          "        if let Some(own) = own {\n            put(&mut a.data, \"$nbt\", own);\n        }\n", 1))
    swap(src / "seen.rs",
         ("    attributes: [Option<f64>; 4],\n}\n",
          "    attributes: [Option<f64>; 4],\n    villager: Option<[i32; 3]>,\n}\n\n"
          "/// What the game holds of a frame or a painting.\n#[derive(Default)]\npub struct Known {\n    pub item: Option<ItemStack>,\n    pub painting: Option<String>,\n}\n", 1),
         ("pub fn attribute(id: i32,",
          "/// `VillagerData`: type, profession and level.\npub fn villager(id: i32, data: [i32; 3]) {\n    with(|s| s.seen.entry(id).or_default().villager = Some(data));\n}\n"
          "pub fn villager_of(id: i32) -> Option<[i32; 3]> {\n    with(|s| s.seen.get(&id)?.villager)\n}\npub fn attribute(id: i32,", 1))
    tick = src / "game/tick.rs"
    swap(tick,
         ("    item: Option<mod_api::ItemStack>,\n}\n", "    item: Option<mod_api::ItemStack>,\n    known: &'a dyn Fn(u32) -> mod_jade_port::seen::Known,\n}\n", 1),
         ("        self.item.clone()\n    }\n", "        self.item.clone()\n    }\n    fn known(&self, id: u32) -> mod_jade_port::seen::Known {\n        (self.known)(id)\n    }\n", 1),
         ("                    (9, Value::Float(health)) => seen::health(p.id, *health),\n",
          "                    (9, Value::Float(health)) => seen::health(p.id, *health),\n"
          "                    (_, Value::Ids(ids)) => {\n                        if let Ok(data) = <[i32; 3]>::try_from(ids.as_slice()) {\n                            seen::villager(p.id, data);\n                        }\n                    }\n", 1),
         ("    mod_jade_port::tick_client(game, &Eyes { clip: &clip, darkness, digs, item });\n",
          "    let known = |id: u32| mod_jade_port::seen::Known {\n"
          "        item: game.item_frames.iter().find(|f| f.id == id).and_then(|f| f.item.as_ref()?.try_into_api().ok()),\n"
          "        painting: game.paintings.iter().find(|p| p.id == id).map(|p| p.variant.to_string()),\n    };\n"
          "    mod_jade_port::java::exchange(game, &Line(game));\n"
          "    mod_jade_port::tick_client(game, &Eyes { clip: &clip, darkness, digs, item, known: &known });\n"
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