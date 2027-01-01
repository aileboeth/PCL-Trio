"""Picks things up with the pickupnotifications mod, in single player or on a local Java 26.3 server.
   python pickup-test.py single|server CLIENT_FOLDER HMOD OUTDIR"""
import argparse, contextlib, io, os, shutil, subprocess, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
os.environ["JAVA_HOME"] = r"D:\JDK\jdk25"; sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b
where, client, hmod, out = sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve(), Path(sys.argv[4]).resolve(); out.mkdir(parents=True, exist_ok=True)
base = ROOT / f"run/pickup-{where}"; home = base / "home"; shutil.rmtree(home, ignore_errors=True); (home / "horizon-mods").mkdir(parents=True); (home / "config").mkdir()
shutil.copy(hmod, home / "horizon-mods"); (home / "horizon-mods.txt").write_text("mod.pickupnotifications:true\nmod.minimap_worldmap_waypoints_reworked:false\n")
# The Java mod's file: three rows at most, bottom right (advancements cover the top).
(home / "config/pickupnotifications.toml").write_text('configVersion = 2\nmodEnabled = true\nguiAlignment = "bottom_right"\nguiOffset = [6, 8]\nguiScale = 1.5\nmaxNotifications = 3\n')
(home / "options.txt").write_text("lang:zh_cn\nguiScale:2\nrenderDistance:6\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:60\nsoundCategory_master:0.0\n")
fails = 0
def check(name, ok, note=""):
    global fails; fails += not ok; print("PASS " if ok else "FAIL ", name, "", str(note)[:200], flush=True)
sock = b.control_path().with_name(f"trio-pickup-{where}.json"); sock.unlink(missing_ok=True)
def run(server, console):
    command = [str(client / "horizon-client.exe"), "--resources", str(client / "resources"), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1000", "--height", "620"]
    p = subprocess.Popen(command + ([] if server else ["--developer-single-player"]), cwd=home, env=lab.game_env(HORIZON_HOME=home), stdout=open(base / "out.txt", "w"), stderr=subprocess.STDOUT); c = b.Control(sock)
    def shot(n): c(f"screenshot {(out / f'pickup-{where}-{n}.png').as_posix()}"); time.sleep(.4)
    try:
        b.poll(c, lambda s: s.get("screen") == "title", 120); c(f"connect {server} Tester") if server else c("open PickupTest 1234 survival"); b.wait_loaded(c, lambda q: True, 90, 60); time.sleep(4)
        x, y, z = (int(v // 1) for v in c("state")["player"]["position"])
        for line in ("gamemode survival @a", "time set noon", "effect give @a minecraft:resistance infinite 4 true", "clear @a", "gamerule spawn_mobs false", "kill @e[type=!player]"): console(c, line)
        def drop(what): console(c, f"summon item {x} {y + 1} {z} {{Item:{{{what}}}}}")
        time.sleep(1); drop('id:"minecraft:cobblestone",count:20'); drop('id:"minecraft:diamond_pickaxe",count:1,components:{"minecraft:damage":900,"minecraft:custom_name":"我的镐子","minecraft:enchantments":{"minecraft:mending":1}}'); time.sleep(.9); shot("1-items")
        drop('id:"minecraft:cobblestone",count:5'); console(c, f"summon experience_orb {x} {y + 1} {z} {{Value:40}}"); time.sleep(1); shot("2-joined-and-xp")
        drop('id:"minecraft:nether_star",count:1'); time.sleep(1); shot("3-queue")
        time.sleep(9); shot("4-gone"); check("the game still runs", p.poll() is None)
        inv = str(c("inventory")); check("picked up", "nether_star" in inv and "cobblestone" in inv, inv)
    except Exception as e:
        check("no problem on the way", False, f"{type(e).__name__}: {e}")
    finally:
        with contextlib.suppress(Exception): c("quit", timeout=30)
        b.stop(p); sock.unlink(missing_ok=True)
if where == "single": run(None, lambda c, line: c("command " + line))
else:
    options = argparse.Namespace(server="vanilla", server_build=None, server_bots=0, bots_build=None, build=str(ROOT / "bin"), heap="2G", seconds=1, settle=1)
    with b.LocalServer(options, 6) as local:
        java = next(v for v in vars(local).values() if isinstance(v, subprocess.Popen))
        def console(c, line): java.stdin.write(line + "\n" if isinstance(java.stdin, io.TextIOBase) else (line + "\n").encode()); java.stdin.flush()
        run(local.address, console)
lines = (home / "logs/latest.log").read_text("utf-8", errors="replace").splitlines()
check("the mod loads", any("wasm mods loaded (1)" in l for l in lines)); bad = [l for l in lines if "pickupnotif" in l and ("refus" in l or "stopp" in l or "ERROR" in l) or "panicked" in l]; check("nothing refused or stopped", not bad, bad[:3])
print("failed checks:", fails); sys.exit(fails)