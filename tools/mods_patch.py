"""编译前给移植模组加上我们自己的改动（mods-patch/），由 build-native.py 调用。

    python tools/mods_patch.py <模组文件夹>...

Jade：让它在 Java 服务器上也能拿到服务端数据（箱子内容、熔炉进度等），和原版 Jade 的服务端直接通信。
投影、Tweakeroo、MiniHUD、TweakerMore、一键整理：切出窗口时按着的键，回来后不再卡住。
"""
import re
import shutil
import sys
import tomllib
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
         ("        self.be.is_some() && self.be_kind.strip_prefix(", "        self.be_kind.strip_prefix(", 1),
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


# 切出窗口时按着的键，游戏收不到“松开”，移植版就一直当它按着：单键的快捷键全部失灵，
# 平常的键又会触发组合键（按 S 变成 Ctrl+Alt+S）。Java 版由 GLFW 在失去焦点时补发“松开”，这里照做：
# 每刻和每次按键之前，引擎说已经没按着的键都当作刚松开。
def held_keys(src):
    text = (src / "malilib/hotkeys.rs").read_text("utf-8").replace("\r\n", "\n")
    if "fn input_name" in text:
        raise SystemExit(f"{src}: 移植版已有 input_name，要重新检查")
    (src / "malilib/hotkeys.rs").write_text(text + (HERE / "keys/hotkeys.rs").read_text("utf-8").replace("\r\n", "\n"), "utf-8", newline="\n")
    swap(src / "malilib/options.rs",
         ("    /// Whether every key of `keys` is held (`isKeybindHeld`), or `keys` is empty.\n",
          "    /// The recorded keys nobody holds any more: the window never hears of a release while another has the focus.\n"
          "    pub fn lost(&self, host: &dyn mod_api::ClientHost) -> Vec<String> {\n"
          "        self.pressed.iter().filter(|k| !host.is_key_down(&super::hotkeys::input_name(k))).cloned().collect()\n    }\n\n"
          "    /// Whether every key of `keys` is held (`isKeybindHeld`), or `keys` is empty.\n", 1))


def litematica(src):
    held_keys(src)
    swap(src / "keys.rs",
         ("pub fn input(host: &mut dyn Native, name: String, down: bool) -> bool {\n",
          "pub fn input(host: &mut dyn Native, name: String, down: bool) -> bool {\n    release_lost(host);\n    key(host, name, down)\n}\n\n"
          "/// Lets go of the keys that came up while another window had the focus.\n"
          "pub fn release_lost(host: &mut dyn Native) {\n"
          "    let lost = input::KEYS.lock().unwrap().get_or_insert_with(Keys::default).lost(host.host());\n"
          "    for name in lost {\n        key(host, name, false);\n    }\n}\n\n"
          "fn key(host: &mut dyn Native, name: String, down: bool) -> bool {\n", 1))
    swap(src / "mixin/native.rs",
         ("    let y = game.world.layout();\n    mod_litematica::app::set_env(",
          "    mod_litematica::keys::release_lost(&mut Here(game));\n    let y = game.world.layout();\n    mod_litematica::app::set_env(", 1))


def tweakeroo(src):
    held_keys(src)
    swap(src / "keys.rs",
         ("    /// A key or mouse button going down or up.\n    pub(crate) fn input(&mut self, host: &dyn ClientHost, name: String, down: bool) {\n",
          "    /// A key or mouse button going down or up.\n    pub(crate) fn input(&mut self, host: &dyn ClientHost, name: String, down: bool) {\n"
          "        self.release_lost(host);\n        self.key(host, name, down);\n    }\n\n"
          "    /// Lets go of the keys that came up while another window had the focus.\n"
          "    pub(crate) fn release_lost(&mut self, host: &dyn ClientHost) {\n"
          "        for name in self.keys.keys.lost(host) {\n            self.key(host, name, false);\n        }\n    }\n\n"
          "    fn key(&mut self, host: &dyn ClientHost, name: String, down: bool) {\n", 1))
    swap(src / "lib.rs",
         ("    fn client_tick_pre(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPreEvent) {\n",
          "    fn client_tick_pre(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPreEvent) {\n"
          "        self.state.lock().unwrap().release_lost(&*host);\n", 1),
         ("            let cancel = event.pressed && !label.is_empty() && host.current_screen().is_none() && st.keys.cancels(label);\n",
          "            st.release_lost(&*host);\n"
          "            let cancel = event.pressed && !label.is_empty() && host.current_screen().is_none() && st.keys.cancels(label);\n", 1))


RELEASE_LOST = ("    /// Lets go of the keys that came up while another window had the focus.\n"
                "    fn release_lost(&mut self, host: &dyn ClientHost) {\n"
                "        for name in self.keys.lost(host) {\n            self.input(name, false);\n        }\n    }\n\n")


def minihud(src):
    held_keys(src)
    swap(src / "lib.rs",
         ("    /// A key or mouse button going down or up.\n    fn input(&mut self,", RELEASE_LOST + "    /// A key or mouse button going down or up.\n    fn input(&mut self,", 1),
         ("            st.input(hotkeys::key_name(event.key), down);\n",
          "            st.release_lost(&*host);\n            st.input(hotkeys::key_name(event.key), down);\n", 1),
         ("            st.load();\n            let cancel = event.pressed\n",
          "            st.load();\n            st.release_lost(&*host);\n            let cancel = event.pressed\n", 1),
         ("        st.load();\n        st.screen_before = host.current_screen().is_some();\n",
          "        st.load();\n        st.release_lost(&*host);\n        st.screen_before = host.current_screen().is_some();\n", 1))


def tweakermore(src):
    held_keys(src)
    swap(src / "lib.rs",
         ("    fn input(&mut self, name: String, down: bool) {\n", RELEASE_LOST + "    fn input(&mut self, name: String, down: bool) {\n", 1),
         ("        self.state.lock().unwrap().input(hotkeys::key_name(event.key), down);\n",
          "        let mut st = self.state.lock().unwrap();\n        st.release_lost(&*host);\n        st.input(hotkeys::key_name(event.key), down);\n        drop(st);\n", 1),
         ("        self.state.lock().unwrap().input(name, event.pressed);\n",
          "        let mut st = self.state.lock().unwrap();\n        st.release_lost(&*host);\n        st.input(name, event.pressed);\n        drop(st);\n", 1),
         ("        st.load();\n        st.screen_before = host.current_screen().is_some();\n",
          "        st.load();\n        st.release_lost(&*host);\n        st.screen_before = host.current_screen().is_some();\n", 1))


def inventory_profiles(src):
    swap(src / "input.rs",
         ("    static BEFORE: RefCell<Vec<i32>>",
          "    /// The input names of the keys that went down, to ask the game whether they still are.\n"
          "    static NAMES: RefCell<Vec<(i32, String)>> = const { RefCell::new(Vec::new()) };\n    static BEFORE: RefCell<Vec<i32>>", 1),
         ("pub fn forget_all() {\n",
          "pub fn learn(key: i32, name: &str) {\n    NAMES.with_borrow_mut(|n| {\n        if !n.iter().any(|(k, _)| *k == key) {\n            n.push((key, name.to_owned()));\n        }\n    });\n}\n"
          "/// The keys that came up while another window had the focus.\n"
          "pub fn lost() -> Vec<i32> {\n"
          "    let held = HELD.with_borrow(Clone::clone);\n"
          "    let up = |key: &i32| NAMES.with_borrow(|n| n.iter().find(|(k, _)| k == key).is_some_and(|(_, name)| mc::host(|h| !h.is_key_down(name)) == Some(true)));\n"
          "    held.into_iter().filter(up).collect()\n}\npub fn forget_all() {\n", 1))
    swap(src / "lib.rs",
         ("        let key = input::named(event.key);\n", "        let key = input::named(event.key);\n        input::learn(key, event.key);\n", 1),
         ("fn tick() {\n",
          "/// Lets go of the keys that came up while another window had the focus.\nfn release_lost() {\n    for key in input::lost() {\n        on_key(key, input::RELEASE);\n    }\n}\n\nfn tick() {\n", 1),
         ("    sync_screen();\n    if editor::is_open() {\n        editor::tick();\n",
          "    sync_screen();\n    release_lost();\n    if editor::is_open() {\n        editor::tick();\n", 1),
         ("    let key = input::named(name);\n    HEARD.set(Some((key, i32::from(pressed))));\n    mc::scope(host, || on_key(key, i32::from(pressed)))\n",
          "    let key = input::named(name);\n    input::learn(key, name);\n    HEARD.set(Some((key, i32::from(pressed))));\n"
          "    mc::scope(host, || {\n        release_lost();\n        on_key(key, i32::from(pressed))\n    })\n", 1),
         ("            mc::scope(host, || on_key(key, i32::from(pressed)));\n",
          "            mc::scope(host, || {\n                release_lost();\n                on_key(key, i32::from(pressed))\n            });\n", 1),
         ("        let (button, open) = (input::mouse_code(glfw), editor::is_open());\n",
          "        release_lost();\n        let (button, open) = (input::mouse_code(glfw), editor::is_open());\n"
          "        let name = [\"left\", \"right\", \"middle\"].get(glfw as usize).map_or_else(|| (glfw + 1).to_string(), |n| n.to_string());\n"
          "        input::learn(button, &format!(\"key.mouse.{name}\"));\n", 1))


PATCHES = {"jade_port": jade, "litematica": litematica, "tweakeroo_port": tweakeroo, "minihud": minihud,
           "tweakermore": tweakermore, "inventoryprofilesnext": inventory_profiles}


# 在 horizon-mods.txt 里关掉（mod.<id>:false）的原生模组，引擎只停它的钩子，混入照样执行：
# 例如关掉 Controlling 后，按键页会变成空白。给每个混入加上开关，关掉就和没装一样。
def parameters(text):
    """函数的参数，按最外层的逗号分开：[(名字, 类型)]。"""
    parts, depth, start = [], 0, 0
    text = text.replace("->", "→")
    for i, c in enumerate(text + ","):
        depth += (c in "(<[") - (c in ")>]")
        if c == "," and depth == 0:
            if text[start:i].strip():
                name, kind = text[start:i].split(":", 1)
                parts.append((name.strip().removeprefix("mut "), " ".join(kind.replace("→", "->").split())))
            start = i + 1
    return parts


def gate(folder):
    manifest = tomllib.loads((folder / "horizon-mod.toml").read_text("utf-8"))
    mod, done = manifest["id"], {}
    for row in manifest.get("native", {}).get("mixin", []):
        # 整体替换的没有“原来的代码”可以退回；现在只有投影的 draw 一处，没有投影时它只画原版的方块边框。
        if row["kind"] == "OVERWRITE":
            if (mod, row["id"]) != ("litematica", "draw"):
                raise SystemExit(f"{mod} {row['id']}: 新的整体替换，要检查关掉后会怎样")
            continue
        path = folder / row["helper"]
        wraps = row["kind"] == "WRAP_OPERATION"
        if done.setdefault(path, wraps) != wraps:
            raise SystemExit(f"{path}: 同一个函数用在不同种类的混入里")
        text = path.read_text("utf-8").replace("\r\n", "\n")
        if "mod_index_on" in text:
            continue
        head = re.search(r"^(?:pub(?:\([^)]*\))? )?fn \w+(<[^(]*>)?\(", text, re.M)
        end, depth = head.end(), 1
        while depth:
            depth += (text[end] == "(") - (text[end] == ")")
            end += 1
        brace = text.index("{", end)
        given = parameters(text[head.end():end - 1])
        answer = " ".join(text[end:brace].split(" where ")[0].replace("->", "", 1).split())
        if wraps:
            *passed, (original, kind) = given
            if "FnOnce" not in kind:
                raise SystemExit(f"{path}: 最后一个参数不是原函数")
            back = f"return {original}({', '.join(name for name, _ in passed)});"
        elif "ControlFlow<" in answer:
            back = "return ::core::ops::ControlFlow::Continue(());"
        elif answer in ("", "()"):
            back = "return;"
        else:
            same = [name for name, kind in given if kind == answer]
            # 有好几个同类型的参数时，原值叫 value 或 result。
            same = [name for name in same if name in ("value", "result")] or same
            if len(same) != 1:
                raise SystemExit(f"{path}: 分不清哪个参数是原值: {given} -> {answer}")
            back = f"return {same[0]};"
        check = ("{\n    {\n        static INDEX: ::std::sync::OnceLock<usize> = ::std::sync::OnceLock::new();\n"
                 "        let index = INDEX.get().copied().or_else(|| {\n"
                 f"            let found = mod_api::__private::mod_index(\"{mod}\")?;\n"
                 "            Some(*INDEX.get_or_init(|| found))\n        });\n"
                 "        if index.is_some_and(|index| !mod_api::__private::mod_index_on(index)) {\n"
                 f"            {back}\n        }}\n    }}\n")
        path.write_text(text[:brace] + check + text[brace + 1:].removeprefix("\n"), "utf-8", newline="\n")
    return len(done)


# 几个模组共用一个日志出口，先注册的那个负责写进游戏的日志。它要是关着，就一直不会接通，所有模组的日志都丢了：
# 改成真正运行起来、接通了游戏日志的模组才去注册。
def logger(src):
    path = src / "logger.rs"
    if path.exists():
        swap(path,
             ("pub fn install() {\n    if log::set_logger(&LOGGER).is_ok() {\n        log::set_max_level(log::LevelFilter::Info);\n    }\n}\n", "pub fn install() {}\n", 1),
             ("pub fn connect(write: Write) {\n",
              "pub fn connect(write: Write) {\n    if log::set_logger(&LOGGER).is_ok() {\n        log::set_max_level(log::LevelFilter::Info);\n    }\n", 1))


def apply(folder):
    folder = Path(folder)
    logger(folder / "src")
    if folder.name in PATCHES:
        PATCHES[folder.name](folder / "src")
        print(f"{folder.name}: 已加上我们的改动")
    gated = gate(folder)
    if gated:
        print(f"{folder.name}: {gated} 处混入加上了开关")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    for name in sys.argv[1:]:
        apply(name)