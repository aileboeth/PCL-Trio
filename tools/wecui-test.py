"""Selects regions with the real WorldEdit on a local Fabric 26.3 server (run\we-test) and looks at them with the port.
   python wecui-test.py CLIENT_FOLDER HMOD OUTDIR"""
import contextlib, os, re, shutil, subprocess, sys, threading, time
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent; HERE = ROOT / "run/we-test"
os.environ["JAVA_HOME"] = r"D:\JDK\jdk25"; sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b
client, hmod, out = (Path(a).resolve() for a in sys.argv[1:4]); out.mkdir(parents=True, exist_ok=True)
java = subprocess.Popen([r"D:\JDK\jdk25\bin\java.exe", "-Xmx1500M", "-Dfile.encoding=UTF-8", "-Dstdout.encoding=UTF-8", "-Dhttps.proxyHost=127.0.0.1", "-Dhttps.proxyPort=7890", "-jar", "server.jar", "nogui"], cwd=HERE, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
lines = []; threading.Thread(target=lambda: [lines.append(l.rstrip()) for l in java.stdout], daemon=True).start()
def run(c, pause=.4): java.stdin.write(c + "\n"); java.stdin.flush(); time.sleep(pause)
fails = 0
def check(name, ok, note=""):
    global fails; fails += not ok; print("PASS " if ok else "FAIL ", name, "", str(note)[:300], flush=True)
home = HERE / "home"; shutil.rmtree(home, ignore_errors=True); (home / "horizon-mods").mkdir(parents=True); shutil.copy(hmod, home / "horizon-mods")
(home / "horizon-mods.txt").write_text("mod.worldeditcui:true\nmod.minimap_worldmap_waypoints_reworked:false\nkey.worldeditcui.toggle:key.keyboard.j\n")
(home / "options.txt").write_text("lang:zh_cn\nguiScale:2\nrenderDistance:5\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:60\nsoundCategory_master:0.0\n")
sock = b.control_path().with_name("trio-wecui.json"); sock.unlink(missing_ok=True); p = None
def image(n): f = out / f"wecui-{n}.png"; c(f"screenshot {f.as_posix()}"); time.sleep(.5); return f
def red(f):
    """Pixels of the selection's red lines; the flat world has none."""
    from PIL import Image
    im = Image.open(f).convert("RGB").resize((500, 310)).crop((120, 30, 380, 215)); return sum(r > 110 and r - g > 45 for r, g, bl in im.getdata())   # no chat, no hand
try:
    end = time.time() + 200
    while time.time() < end and not any("Done (" in l for l in lines): time.sleep(.3)
    p = subprocess.Popen([str(client / "horizon-client.exe"), "--resources", str(client / "resources"), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1000", "--height", "620"], cwd=home, env=lab.game_env(HORIZON_HOME=home), stdout=open(HERE / "client.txt", "w"), stderr=subprocess.STDOUT); c = b.Control(sock)
    b.poll(c, lambda s: s.get("screen") == "title", 120); c("connect 127.0.0.1:25599 Tester"); b.wait_loaded(c, lambda q: True, 60, 30); time.sleep(2)
    for line in ("op Tester", "gamemode creative Tester", "time set noon", "kill @e[type=!player]", "gamerule spawn_mobs false"): run(line)
    run("tp Tester 0.5 -52 -14.5 0 25"); time.sleep(1); c("look 0 25"); time.sleep(.5); before = image("0-nothing")
    def say(*what):
        for w in what: c("command " + w); time.sleep(.5)   # the socket takes one slash off
    say("//pos1 -5,-60,-2", "//pos2 5,-55,6"); time.sleep(5); f = image("1-cuboid"); check("the cuboid is drawn", red(f) > red(before) + 300, (red(before), red(f)))
    c("key j down"); time.sleep(.1); c("key j up"); time.sleep(.5); f = image("2-hidden"); check("the key hides it", red(f) < red(before) + 60, red(f)); c("key j down"); time.sleep(.1); c("key j up")
    for n, kind, a, z in (("3-ellipsoid", "ellipsoid", "0,-56,2", "5,-52,6"), ("4-cylinder", "cyl", "0,-60,2", "5,-55,4"), ("5-polygon", "poly", "-4,-60,0", "5,-56,0")):
        say(f"//sel {kind}", f"//pos1 {a}", f"//pos2 {z}"); say("//pos2 2,-57,7") if kind == "poly" else None; time.sleep(1.2); f = image(n); check(kind + " is drawn", red(f) > red(before) + 200, (red(before), red(f)))
    say("//sel cuboid", "//sel"); time.sleep(1); f = image("6-cleared"); check("cleared", red(f) < red(before) + 60, red(f)); check("the game still runs", p.poll() is None)
except Exception as e: check("no problem on the way", False, f"{type(e).__name__}: {e}")
finally:
    with contextlib.suppress(Exception): c("quit", timeout=30)
    if p: b.stop(p)
    sock.unlink(missing_ok=True); run("stop", 1)
    try: java.wait(40)
    except Exception: java.kill()
log = (home / "logs/latest.log").read_text("utf-8", errors="replace").splitlines() if (home / "logs/latest.log").exists() else []
check("nothing refused or stopped", not [l for l in log if "worldeditcui" in l and ("refus" in l or "stopp" in l)], [l for l in log if "worldeditcui" in l][:3])
print("server:", [l[11:170] for l in lines if re.search(r"Tester|WorldEdit|cui|Exception", l)][-14:]); print("failed checks:", fails); sys.exit(fails)