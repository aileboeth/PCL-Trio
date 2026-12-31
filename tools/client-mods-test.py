"""Loads the client mods of deploy/client-mods and uses them, in a single-player world or on a local Java server.
   python client-mods-test.py single|server OUTDIR"""
import json, os, shutil, subprocess, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
os.environ["JAVA_HOME"] = r"D:\JDK\jdk25"
sys.path.insert(0, str(ROOT / "horizon/tools"))
import argparse, contextlib, lab, perf_bench as b
where, out = sys.argv[1], Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
base = ROOT / f"run/client-mods-{where}"; home = base / "home"
shutil.rmtree(home, ignore_errors=True); (home / "horizon-mods").mkdir(parents=True)
mods = sorted((ROOT / "deploy/client-mods").glob("*.hmod"))
for m in mods: shutil.copy(m, home / "horizon-mods")
(home / "horizon-mods.txt").write_text("".join(f"mod.{m.stem}:true\n" for m in mods))
# Item Scroller's shortcuts start off; one file per setting.
data = home / "horizon-mods/.horizon-mod-data/item_scroller"; data.mkdir(parents=True); (data / "gameplay_shortcuts").write_text("true")
(home / "options.txt").write_text("lang:zh_cn\nguiScale:3\nrenderDistance:8\nsimulationDistance:6\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:60\nsoundCategory_master:0.0\n")
fails = 0
def check(name, ok, note=""):
    global fails; fails += not ok; print("PASS " if ok else "FAIL ", name, "", str(note)[:160], flush=True)
sock = b.control_path().with_name(f"trio-mods-{where}.json"); sock.unlink(missing_ok=True)
env = lab.game_env(HORIZON_HOME=home)
def run(server):
    cmd = [str(ROOT / "bin/horizon-client.exe"), "--resources", str(lab.RESOURCES), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1200", "--height", "750"]
    p = subprocess.Popen(cmd, cwd=home, env=env, stdout=open(base / "out.txt", "w"), stderr=subprocess.STDOUT)
    c = b.Control(sock)
    def shot(n): c(f"screenshot {(out / f'mods-{where}-{n}.png').as_posix()}"); time.sleep(.6)
    def cmdl(x): return c("command " + x)
    try:
        b.poll(c, lambda s: s.get("screen") == "title", 120)
        if server: c(f"connect {server} Tester")
        else: c("open ModTest 1234 survival")
        b.wait_loaded(c, lambda q: True, 90, b.view_chunks(8)); time.sleep(2)
        check("in the world with the mods", True)
        for x in ("gamemode survival @a", "time set noon", "give @a minecraft:bread 5", "give @a minecraft:oak_log 20", 'give @a minecraft:shulker_box[container=[{slot:0,item:{id:"minecraft:diamond",count:12}},{slot:1,item:{id:"minecraft:emerald",count:30}}]]'): send(server, c, x)
        time.sleep(1); st = c("state")["player"]; (base / "state.json").write_text(json.dumps(st, indent=1)); at = next(v for k, v in st.items() if k in ("pos", "position", "feet", "xyz") or (isinstance(v, (list, dict)) and len(v) == 3)); x, y, z = (int(v // 1) for v in (at.values() if isinstance(at, dict) else at))
        for q in (f"fill {x-3} {y-1} {z-3} {x+3} {y-1} {z+3} stone", f"fill {x-3} {y} {z-3} {x+3} {y+3} {z+3} air", f'setblock {x} {y} {z+2} chest[facing=north]{{Items:[{{Slot:0b,id:"minecraft:cobblestone",count:64}},{{Slot:1b,id:"minecraft:cobblestone",count:64}},{{Slot:2b,id:"minecraft:iron_ingot",count:10}}]}}'): send(server, c, q)
        time.sleep(1); c(f"look-at block {x} {y} {z+2}"); time.sleep(2); shot("1-jade")
        send(server, c, f'summon item {x} {y+1} {z} {{Item:{{id:"minecraft:diamond",count:5}}}}'); time.sleep(2.2); shot("2-pickup")
        check("item picked up", "diamond" in json.dumps(c("inventory")))
        c("select minecraft:bread") if False else c("select 1"); send(server, c, "effect give @a hunger 6 120"); time.sleep(5); shot("3-appleskin")
        c("open-inventory"); time.sleep(1.5)
        s = c("screen"); (base / "screen.json").write_text(json.dumps(s, indent=1)); shot("4-inventory")
        # GUI scale 3 on 1800 x 1125: the inventory's third hotbar slot holds the shulker box.
        c("scroll-at 264 254 0.01"); time.sleep(1); shot("5-shulker"); c("close"); time.sleep(.5)
        c(f"interact {x} {y} {z+2}"); time.sleep(1.2)
        have = lambda: sum(q["count"] for q in c("inventory").get("main", []) + c("inventory").get("hotbar", []) if q and "cobblestone" in json.dumps(q)) if isinstance(c("inventory").get("hotbar"), list) else json.dumps(c("inventory")).count("cobblestone")
        before = json.dumps(c("menu"))
        for _ in range(3): c("scroll-at 228 130 1"); time.sleep(.3)
        time.sleep(.6); after = json.dumps(c("menu")); shot("7-scroller"); (base / "menu.json").write_text(before + "\n" + after)
        check("Item Scroller moves items with the wheel", before != after and '"count": 61' in after, "61 of 64 left" if '"count": 61' in after else after[:140])
        c("close"); time.sleep(.5); c("look 0 0"); time.sleep(.4); shot("6a-before-zoom")
        c("key z down"); time.sleep(1); shot("6b-zoom"); c("release")
    except Exception as e: check("no problem on the way", False, f"{type(e).__name__}: {e}")
    finally:
        with contextlib.suppress(Exception): c("quit", timeout=30)
        b.stop(p); sock.unlink(missing_ok=True)
def send(server, c, line):
    if server: console(line)
    else: c("command " + line)
if where == "single": run(None)
else:
    a = argparse.Namespace(server="vanilla", server_build=None, server_bots=0, bots_build=None, build=str(ROOT / "bin"), heap="2G", seconds=1, settle=1)
    with b.LocalServer(a, 8) as srv:
        proc = next(v for v in vars(srv).values() if isinstance(v, subprocess.Popen))
        def console(line): proc.stdin.write((line + "\n") if isinstance(proc.stdin, __import__("io").TextIOBase) else (line + "\n").encode()); proc.stdin.flush()
        run(srv.address)
log = (home / "logs/latest.log").read_text(errors="replace") if (home / "logs/latest.log").exists() else ""
bad = [l for l in log.splitlines() if ("refused" in l or "panicked" in l or "stopped" in l or "trap" in l) and "wgpu" not in l]
n = next((l for l in log.splitlines() if "wasm mods loaded" in l), ""); check(f"all {len(mods)} mods loaded", f"loaded ({len(mods)})" in n, n[-130:]); check("no mod was refused or stopped", not bad, bad[:3])
print("failed checks:", fails); sys.exit(fails)