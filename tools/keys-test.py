"""Keys held while the window loses the focus, in a single-player world: they must not stay down for the ported mods.
   python keys-test.py CLIENT_FOLDER OUTDIR CONFIG_FOLDER [off]
CONFIG_FOLDER: Litematica's menu on the comma, Tweakeroo's free camera on the full stop (the launcher's user).
With "quick" only the save-schematic key is tried. With "off" every native mod is turned off in horizon-mods.txt instead: none of their keys may do anything."""
import contextlib, json, shutil, subprocess, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent; sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b
client, out, config = (Path(a).resolve() for a in sys.argv[1:4]); off, quick = (sys.argv[4:] == [w] for w in ("off", "quick"))
name = out.name; out.mkdir(parents=True, exist_ok=True)
home = ROOT / "run/keys-test" / name; shutil.rmtree(home, ignore_errors=True); home.mkdir(parents=True); shutil.copytree(config, home / "config")
(home / "options.txt").write_text("lang:zh_cn\nguiScale:2\nrenderDistance:5\nsimulationDistance:5\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:60\nsoundCategory_master:0.0\n")
mods = [m["id"] for m in json.loads((client / "native-mods.json").read_text("utf-8"))["mods"]]
if off: (home / "horizon-mods.txt").write_text("".join(f"mod.{m}:false\n" for m in mods))
fails = 0
def check(what, ok, note=""):
    global fails; fails += not ok; print("PASS " if ok else "FAIL ", what, "", str(note)[:200], flush=True)
sock = b.control_path().with_name(f"trio-keys-{name}.json"); sock.unlink(missing_ok=True)
p = subprocess.Popen([str(client / "horizon-client.exe"), "--resources", str(client / "resources"), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1000", "--height", "620", "--developer-single-player"], cwd=home, env=lab.game_env(HORIZON_HOME=home), stdout=open(home / "out.txt", "w"), stderr=subprocess.STDOUT)
c = b.Control(sock)
NAMES = {",": "comma", ".": "period", "ctrl": "left.control", "alt": "left.alt", "shift": "left.shift", "super": "left.win"}
def key(k, action): c(f"key key.keyboard.{NAMES.get(k, k)} {action}")
def screen(): return c("state").get("screen")
def shot(n): c(f"screenshot {(out / f'{n}.png').as_posix()}"); time.sleep(.6)
def keys(*held, wait=.8):
    for k in held: key(k, "down"); time.sleep(.1)
    for k in reversed(held): key(k, "up"); time.sleep(.05)
    time.sleep(wait)
def away(*held):  # Alt+Tab, a screenshot tool: the keys go down here and come up elsewhere
    for k in held: key(k, "down"); time.sleep(.08)
    c("pad focus false"); time.sleep(.3); c("pad focus true"); time.sleep(.3)
def back():
    for _ in range(4):
        if screen() == "playing": return
        c("close"); time.sleep(.5)
def opens(what, want, *held, shot_as=None):
    keys(*held); now = screen(); check(what, (now == "mod") == want, now)
    if shot_as: shot(shot_as)
    back()
try:
    b.poll(c, lambda s: s.get("screen") == "title", 120); c("open KeysTest 1234 creative"); b.wait_loaded(c, lambda q: True, 90, 30); time.sleep(3)
    if off:
        for what, held in (("投影菜单 ,", [","]), ("投影设置 M+C", "mc"), ("Tweakeroo 设置 X+C", "xc"), ("MiniHUD 设置 H+C", "hc"), ("一键整理设置 R+C", "rc"), ("小地图 M", "m")): opens(f"关掉后没反应：{what}", False, *held)
        keys("."); c("look 0 20"); shot("off"); keys(".")
    else:
        opens("平时：R+C 打开一键整理设置", True, "r", "c")
        opens("平时：, 打开投影菜单", True, ","); keys("."); shot("1-freecam-on"); keys(".")
        # The player's case: an area is selected, Ctrl and Alt went with another program, and S walked into the save screen.
        c("command give @s minecraft:stick 1"); time.sleep(.5); c("look 0 60"); time.sleep(.3); keys("m", "a"); back()
        opens("真的按 Ctrl+Alt+S 打开保存原理图", True, "ctrl", "alt", "s", shot_as="2-save")
        away("ctrl", "alt"); keys("s", wait=.4); shot("2-s"); check("Ctrl+Alt 切出去之后：S 不打开保存页面", screen() == "playing", screen()); back(); c("release"); time.sleep(.2)
        if quick: raise SystemExit
        for n, held in (("Alt+Tab", ["alt", "tab"]), ("Ctrl+Alt+A 截图", ["ctrl", "alt", "a"]), ("Win+Shift+S 截图", ["super", "shift", "s"])):
            away(*held); opens(f"{n} 之后：, 打开投影菜单", True, ","); c("release"); time.sleep(.2)
            away(*held); keys("s", wait=.4); shot(f"2-s-after-{held[0]}"); check(f"{n} 之后：S 不打开页面", screen() == "playing", screen()); back(); c("release"); time.sleep(.2)
            away(*held); keys("."); shot(f"3-freecam-after-{held[0]}"); c("release"); keys("."); time.sleep(.2)
            away(*held); opens(f"{n} 之后：X+C 打开 Tweakeroo 设置", True, "x", "c"); c("release")
            away(*held); opens(f"{n} 之后：R+C 打开一键整理设置", True, "r", "c"); c("release")
            away(*held); opens(f"{n} 之后：H+C 打开 MiniHUD 设置", True, "h", "c"); c("release")
        opens("真的按着 Ctrl 时 , 不算单键", False, "ctrl", ",")
    check("the game still runs", p.poll() is None)
except SystemExit: pass
except Exception as e: check("no problem on the way", False, f"{type(e).__name__}: {e}")
finally:
    with contextlib.suppress(Exception): c("quit", timeout=30)
    b.stop(p); sock.unlink(missing_ok=True)
print("failed checks:", fails); sys.exit(fails)