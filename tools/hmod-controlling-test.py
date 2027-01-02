"""The key binds page with Controlling, as compiled in or as a .hmod, and what it costs a frame.
   python hmod-controlling-test.py CLIENT_FOLDER RESOURCES OUTDIR native|off|HMOD_FILE...
"off": the compiled-in mod is turned off in horizon-mods.txt."""
import contextlib, json, shutil, subprocess, sys, time
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent; sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b
client, resources, out = (Path(a).resolve() for a in sys.argv[1:4]); what = sys.argv[4:]; hmods = [Path(w) for w in what if w.endswith(".hmod")]
name = out.name; out.mkdir(parents=True, exist_ok=True); home = ROOT / "run/hmod-test" / name; shutil.rmtree(home, ignore_errors=True); home.mkdir(parents=True)
(home / "options.txt").write_text("lang:zh_cn\nguiScale:2\nrenderDistance:6\nsimulationDistance:5\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:260\nenableVsync:false\nsoundCategory_master:0.0\n")
lines = ["mod.controlling:false"] if "off" in what else []
if hmods:
    (home / "horizon-mods").mkdir()
    for h in hmods: shutil.copy(h, home / "horizon-mods"); lines.append(f"mod.{h.stem}:true")
(home / "horizon-mods.txt").write_text("".join(l + "\n" for l in lines))
sock = b.control_path().with_name(f"trio-hmod-{name}.json"); sock.unlink(missing_ok=True)
p = subprocess.Popen([str(client / "horizon-client.exe"), "--resources", str(resources), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1200", "--height", "750", "--developer-single-player"], cwd=home, env=lab.game_env(HORIZON_HOME=home), stdout=open(home / "out.txt", "w"), stderr=subprocess.STDOUT)
c = b.Control(sock)
def shot(n): c(f"screenshot {(out / f'{n}.png').as_posix()}"); time.sleep(.6)
def screen(): return c("state").get("screen")
def bench(label):
    r = c("bench 4", timeout=30); print(f"{label}:", {k: round(r[k], 2) for k in ("avg_fps", "p50_ms", "p95_ms", "p99_ms", "low_1pct_fps")}, flush=True)
try:
    b.poll(c, lambda s: s.get("screen") == "title", 120); c("open HmodTest 1234 creative"); b.wait_loaded(c, lambda q: True, 90, 40); time.sleep(5)
    c("look 0 10"); bench("world")
    c("options keybinds"); time.sleep(1); shot("1-page")
    c("key key.keyboard.left.control down"); c("key f tap"); c("key key.keyboard.left.control up"); time.sleep(.4); shot("2-search"); print("screen", screen()); bench("search open")
    c("key escape tap"); time.sleep(.3); c("key escape tap"); time.sleep(.8); shot("3-after-escape"); print("after Escape:", screen())
    print("the game still runs:", p.poll() is None)
except Exception as e: print("FAIL", type(e).__name__, e)
finally:
    with contextlib.suppress(Exception): c("quit", timeout=30)
    b.stop(p); sock.unlink(missing_ok=True)
log = (home / "logs/latest.log").read_text("utf-8", "replace").splitlines()
for l in log:
    if "wasm mods loaded" in l or "refus" in l.lower() or "panicked" in l or "controlling" in l.lower(): print("  |", l[:260])