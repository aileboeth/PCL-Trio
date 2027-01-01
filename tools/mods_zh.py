"""把原模组自带的中文补进移植版（Tweakeroo、TweakerMore、MiniHUD 的移植版只有英文）。

    python tools/mods_zh.py make <放移植版源码的文件夹> <放原模组语言文件的文件夹>   重新生成 mods-zh/*.table.rs
    apply(模组文件夹)                                                     编译前由 build-native.py 调用

中文来自原模组的 zh_cn.json（Tweakeroo、MiniHUD、MaLiLib、TweakerMore，均为 LGPL-3.0）。
"""
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "mods-zh"
MODS = {"tweakeroo_port": "tweakeroo", "tweakermore": "tweakermore", "minihud": "minihud"}
STRING = r'"((?:[^"\\]|\\.)*)"'
# 移植版直接写在代码里的按钮文字。
BUTTONS = ["RESET", "NONE", "All", "Generic", "Fixes", "Lists", "Tweaks", "Hotkeys", "Yeets", "Colors", "Info Lines", "Structures",
           "Renderers", "Shapes", "Features", "MC Tweaks", "Mods Tweaks", "Porting", "Setting", "None", "Whitelist", "Blacklist",
           "Activate On", "Context", "Allow empty keybind", "Allow extra keys", "Order Sensitive", "Exclusive",
           "Cancel further processing", "Press", "Release", "Both", "In-game", "GUI", "Any", "ANY", "PRESS", "RELEASE", "BOTH", "INGAME"]


def rust(text):
    return '"' + "".join({"\\": "\\\\", '"': '\\"', "\n": "\\n", "\t": "\\t", "\r": ""}.get(c, c) for c in text) + '"'


def unescape(text):
    return json.loads('"' + text.replace("\\'", "'").replace("\\u{a7}", "\\u00a7") + '"', strict=False)


def make(ports, lang):
    def load(name):
        return json.loads((lang / name).read_text("utf-8-sig"), strict=False)

    shared = load("malilib-en_us.json"), load("malilib-zh_cn.json")
    for port, name in MODS.items():
        en, zh = load(f"{name}-en_us.json"), load(f"{name}-zh_cn.json")

        def plain(text, table):
            """@option#名字@ 换成带颜色的名字，和移植版的写法一样。"""
            text = re.sub(r"@option#(\w+)@", lambda m: f"§e{table.get(f'{name}.config.{m[1]}', m[1])}§r", text)
            return text.replace("%%", "%") if "@option#" in text or not re.search(r"%[\d$.]*[sdf]", text) else text

        english = {}
        for table, other in ((en, zh), shared):
            for key, text in table.items():
                if key in other:
                    english.setdefault(plain(text, table), plain(other[key], other))

        def by_name(option, kind):
            for key in zh:
                if key.startswith(f"{name}.config.") and (key.endswith(f".{kind}.{option}") or kind == "name" and key == f"{name}.config.{option}"):
                    return plain(zh[key], zh)

        texts, missing = {}, []
        source = (ports / port / "src/options.rs").read_text("utf-8")
        for option, display, comment, pretty in re.findall(rf"name: {STRING}, display: {STRING}, comment: {STRING}, pretty: {STRING}", source):
            option, display, comment, pretty = map(unescape, (option, display, comment, pretty))
            for text, kind in ((display, "name"), (comment, "comment"), (pretty, "prettyName")):
                found = english.get(text) or by_name(option, kind) or (kind == "prettyName" and by_name(option, "name"))
                if found and found != text:
                    texts.setdefault(text, found)
                elif text and kind != "prettyName":
                    missing.append(text.split("\n")[0][:50])
        values = {unescape(v) for v in re.findall(rf"\({STRING}, {STRING}\)", source) for v in v}
        for text in [*BUTTONS, *values]:
            if text in english and english[text] != text:
                texts.setdefault(text, english[text])

        # 信息行和提示里没有数值的短句，例如朝向和天气。
        for key, text in en.items():
            if re.match(rf"{name}\.(info_line|message|label)\.", key) and key in zh and zh[key] != text and "%" not in text:
                texts.setdefault(text, zh[key])
        templates = []
        gap = re.compile(r"%(?:(\d+)\$)?[\d.]*[sdf]")
        for table, other in ((en, zh), shared):
            for key, text in table.items():
                if ".comment" in key or key not in other or not gap.search(text):
                    continue
                order = [int(m[1]) - 1 if m[1] else i for i, m in enumerate(gap.finditer(text))]
                pieces = gap.split(text)[::2]
                if sum(c.isalpha() for c in re.sub("§.", "", "".join(pieces))) < 3 or len(set(order)) != len(order) or "\n" in text:
                    continue
                count = [0]

                def number(m):
                    i = int(m[1]) - 1 if m[1] else count[0]
                    count[0] += 1
                    return "{%d}" % order.index(i) if i in order else ""

                chinese = gap.sub(number, other[key]).replace("%%", "%")
                templates.append(([p.replace("%%", "%") for p in pieces], chinese))
        templates.sort(key=lambda t: -sum(map(len, t[0])))
        lines = [f"//! {name} 原模组的中文，由 tools/mods_zh.py 生成。", "#[rustfmt::skip]", "pub static TEXTS: &[(&str, &str)] = &["]
        lines += [f"    ({rust(k)}, {rust(v)})," for k, v in sorted(texts.items(), key=lambda t: t[0].encode())]
        lines += ["];", "#[rustfmt::skip]", "pub static TEMPLATES: &[(&[&str], &str)] = &["]
        lines += [f"    (&[{', '.join(map(rust, p))}], {rust(c)})," for p, c in templates] + ["];", ""]
        (HERE / f"{port}.table.rs").write_text("\n".join(lines), "utf-8", newline="\n")
        print(f"{port}: {len(texts)} 条文字，{len(templates)} 个模板，没有中文的 {len(missing)}: {missing[:12]}; 按钮没有: {[b for b in BUTTONS if b not in english]}")


def swap(path, *changes):
    """每处改动都必须正好出现这么多次，否则说明移植版变了，要重新检查。"""
    text = path.read_text("utf-8").replace("\r\n", "\n")
    for old, new, times in changes:
        if text.count(old) != times:
            raise SystemExit(f"{path}: 应有 {times} 处，实际 {text.count(old)} 处: {old}")
        text = text.replace(old, new)
    path.write_text(text, "utf-8", newline="\n")


def apply(folder):
    folder = Path(folder)
    port = folder.name
    if port not in MODS:
        return False
    src = folder / "src"
    shutil.copy(HERE / "zh.rs", src / "zh.rs")
    shutil.copy(HERE / f"{port}.table.rs", src / "zh_table.rs")
    swap(src / "lib.rs", ("mod malilib;\n", "mod malilib;\nmod zh;\nmod zh_table;\n", 1),
         ("fn client_tick_post(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPostEvent) {\n",
          "fn client_tick_post(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPostEvent) {\n        crate::zh::follow(host);\n", 1))
    more = port == "tweakermore"
    T = "crate::zh::t"
    gui = [
        ("o.display.to_lowercase().contains(f) ||", f"o.display.to_lowercase().contains(f) || {T}(o.display).to_lowercase().contains(f) ||", 1),
        ('{ "NONE".to_string() }', f'{{ {T}("NONE").to_string() }}', 1),
        ('cx.str_width("RESET")', f'cx.str_width({T}("RESET"))', 1),
        ('Draw::Button("RESET".into(), modified)', f'Draw::Button({T}("RESET").into(), modified)', 1),
        ("cx.str_width(tab.name)", f"cx.str_width({T}(tab.name))", 1),
        ("Draw::Button(tab.name.to_string(),", f"Draw::Button({T}(tab.name).to_string(),", 1),
        (".map_or(now, |v| v.1)", f".map_or(now, |v| {T}(v.1))", 1),
        ("cx.str_width(r.0)", f"cx.str_width({T}(r.0))", 1),
        ("Draw::Label(name.to_string(), 0xffff_ffff)", f"Draw::Label({T}(name).to_string(), 0xffff_ffff)", 1),
        ("ACTIONS[s.activate_on as usize].to_string()", f"{T}(ACTIONS[s.activate_on as usize]).to_string()", 1),
        ("CONTEXTS[s.context as usize].to_string()", f"{T}(CONTEXTS[s.context as usize]).to_string()", 1),
        ("Draw::Label(self.title.clone(),", "Draw::Label(crate::zh::message(self.title.clone()),", 1),
        ('format!("Advanced Keybind Settings for {}", o.name)', 'crate::zh::message(format!("Advanced Keybind Settings for {}", o.display))', 1),
    ]
    if more:
        gui += [
            ("{ o.display.to_string() } else { format!(\"{color}{}\\u{a7}r\", o.display) }",
             f"{{ {T}(o.display).to_string() }} else {{ format!(\"{{color}}{{}}\\u{{a7}}r\", {T}(o.display)) }}", 1),
            ("let original = o.display != o.name &&", f"let original = {T}(o.display) != o.name &&", 1),
            ("let name = if o.display != o.name &&", f"let name = if {T}(o.display) != o.name &&", 1),
            ("cx.str_width(o.display)", f"cx.str_width({T}(o.display))", 1),
        ]
        swap(src / "screen.rs", ("return o.comment.to_string();", f"return {T}(o.comment).to_string();", 1),
             ("if !o.comment.contains(", f"if !{T}(o.comment).contains(", 1),
             ("    o.comment.replacen(", f"    {T}(o.comment).replacen(", 1),
             ("if x.name == x.display {", f"if x.name == {T}(x.display) {{", 1),
             ("{id}\", x.display)", f"{{id}}\", {T}(x.display))", 1))
    else:
        gui += [
            ("Draw::Label(o.display.to_string(),", f"Draw::Label({T}(o.display).to_string(),", 1),
            ("hover: Some(o.comment.to_string())", f"hover: Some({T}(o.comment).to_string())", 1),
            ("cx.str_width(o.display)", f"cx.str_width({T}(o.display))", 1),
            ("let w = cx.str_width(name) + 10;", f"let name = {T}(name);\n            let w = cx.str_width(name) + 10;", 1),
        ]
    swap(src / "malilib/gui.rs", *gui)
    said = ('self.message = Some((format!("Toggled {} {state}", o.pretty), Instant::now()));',
            'self.message = Some((crate::zh::message(format!("Toggled {} {state}", o.pretty)), Instant::now()));', 1)
    if port != "minihud":
        swap(src / "flags.rs", ("pub fn message(text: String) {\n", "pub fn message(text: String) {\n    let text = crate::zh::message(text);\n", 1))
    if port != "tweakeroo_port":
        swap(src / "lib.rs", said)
    if port == "minihud":
        swap(src / "lib.rs", ("self.message = Some((text, Instant::now()));", "self.message = Some((crate::zh::message(text), Instant::now()));", 3))
        swap(src / "info.rs", ("pub fn lines(host: &dyn ClientHost, c: &ConfigFile, t: &Tracked) -> Vec<String> {",
                               "pub fn lines(host: &dyn ClientHost, c: &ConfigFile, t: &Tracked) -> Vec<String> {\n"
                               "    english(host, c, t).into_iter().map(crate::zh::message).collect()\n}\n\n"
                               "fn english(host: &dyn ClientHost, c: &ConfigFile, t: &Tracked) -> Vec<String> {", 1))
    print(f"{port}: 已补上中文")
    return True


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    if sys.argv[1] == "make":
        make(Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        for name in sys.argv[2:]:
            apply(name)