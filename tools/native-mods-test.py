"""Uses a Rust edition with native mods (pack-rust-mods.ps1), in a single-player world or on a local Java 26.3 server.
   python native-mods-test.py single|server CLIENT_FOLDER OUTDIR [CONFIG_FOLDER [WASM_FOLDER [MAP_KEY]]]
WASM_FOLDER holds .hmod files to load too; MAP_KEY puts the world map on another key, as the launcher's user has it.
CLIENT_FOLDER is an installed copy with its resources (rust-versions-test.ps1 -KeepInstalled makes one)."""
import argparse, contextlib, json, os, shutil, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
os.environ["JAVA_HOME"] = r"D:\JDK\jdk25"
sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b

where, client, out = sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve()
out.mkdir(parents=True, exist_ok=True)
base = ROOT / f"run/native-mods-{where}"; home = base / "home"
shutil.rmtree(home, ignore_errors=True); home.mkdir(parents=True)
(home / "options.txt").write_text(
    "lang:zh_cn\nguiScale:2\nrenderDistance:8\nsimulationDistance:6\npauseOnLostFocus:false\ntutorialStep:none\n"
    "onboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:120\nsoundCategory_master:0.0\n")
print("mods:", *[m["id"] for m in json.loads((client / "native-mods.json").read_text("utf-8"))["mods"]])
if len(sys.argv) > 4:  # another version's config folder, to see that its settings are understood
    shutil.copytree(sys.argv[4], home / "config")
wasm = sorted(Path(sys.argv[5]).glob("*.hmod")) if len(sys.argv) > 5 else []
map_key = sys.argv[6] if len(sys.argv) > 6 else "m"
switches = [f"mod.{m.stem}:true" for m in wasm]
switches.append("key.jade_port.config:key.keyboard.j")  # the control socket has no keypad keys
if map_key != "m":
    switches.append(f"key.minimap_worldmap_waypoints_reworked.world_map:key.keyboard.{map_key}")
if wasm:
    (home / "horizon-mods").mkdir()
    for m in wasm: shutil.copy(m, home / "horizon-mods")
    scroller = home / "horizon-mods/.horizon-mod-data/item_scroller"; scroller.mkdir(parents=True)
    (scroller / "gameplay_shortcuts").write_text("true")  # starts off
(home / "horizon-mods.txt").write_text("".join(f"{s}\n" for s in switches))
built_in = {m["id"] for m in json.loads((client / "native-mods.json").read_text("utf-8"))["mods"]}
fails = 0


def check(name, ok, note=""):
    global fails
    fails += not ok
    print("PASS " if ok else "FAIL ", name, "", str(note)[:220], flush=True)


sock = b.control_path().with_name(f"trio-native-{where}.json"); sock.unlink(missing_ok=True)
env = lab.game_env(HORIZON_HOME=home)


def run(server, console):
    command = [str(client / "horizon-client.exe"), "--resources", str(client / "resources"), "--control-socket", str(sock),
               "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1200", "--height", "750"]
    if not server:
        command.append("--developer-single-player")
    process = subprocess.Popen(command, cwd=home, env=env, stdout=open(base / "out.txt", "w"), stderr=subprocess.STDOUT)
    c = b.Control(sock)

    def shot(name):
        c(f"screenshot {(out / f'native-{where}-{name}.png').as_posix()}"); time.sleep(.7)

    def press(key, hold=.12):
        c(f"key {key} down"); time.sleep(hold); c(f"key {key} up"); time.sleep(1)

    def screen():
        return c("state").get("screen")

    try:
        b.poll(c, lambda s: s.get("screen") == "title", 120)
        shot("0-title")
        c(f"connect {server} Tester") if server else c("open NativeTest 1234 creative")
        b.wait_loaded(c, lambda q: True, 90, b.view_chunks(8)); time.sleep(4)
        check("in the world" + (" of a 26.3 server" if server else ""), True)
        for line in ("gamemode creative @a", "time set noon", "give @a minecraft:oak_log 20", "give @a minecraft:stick 1",
                     "give @a minecraft:cobblestone 7"):
            console(c, line)
        time.sleep(1); shot("1-world")
        press(map_key); check("the world map opens", screen() == "mod", screen()); shot("2-map"); c("close"); time.sleep(.6)
        # Each of masa's mods opens its settings with its own key and C.
        for name, key in (("minihud", "h"), ("tweakeroo", "x"), ("inventory-profiles", "r"), ("litematica", "m")):
            c(f"key {key} down"); time.sleep(.1); c("key c down"); time.sleep(.1); c("key c up"); c(f"key {key} up"); time.sleep(1)
            check(f"{name}: its settings open", screen() == "mod", screen()); shot(f"2-{name}")
            for _ in range(3):
                if screen() == "playing": break
                c("close"); time.sleep(.6)
        c("open-inventory"); time.sleep(1.2); shot("3-inventory"); c("close"); time.sleep(.5)
        if "jade_port" in built_in:
            c("look 0 70"); time.sleep(1.5); shot("4-jade")
            press("j"); check("jade: its settings open", screen() == "mod", screen()); shot("4-jade-settings")
            for _ in range(3):
                if screen() == "playing": break
                c("close"); time.sleep(.6)
        if "zoomify_port" in built_in:
            c("look 0 0"); time.sleep(.6); shot("5-before-zoom"); c("key c down"); time.sleep(1.8); shot("5-zoom"); c("release"); time.sleep(.8)
        # Each way on its own: one may be blocked by a wall, and there and back can end where it began.
        seen = [json.dumps(c("state")["player"])]
        for k in "wsad":
            c(f"key {k} down"); time.sleep(.7); c("release"); time.sleep(.3); seen.append(json.dumps(c("state")["player"]))
        check("the player moves", len(set(seen)) > 1, f"{len(set(seen))} places, screen {screen()}")
        check("the game still runs", process.poll() is None)
        (base / "state.json").write_text(json.dumps(c("state"), indent=1))
    except Exception as error:
        check("no problem on the way", False, f"{type(error).__name__}: {error}")
        with contextlib.suppress(Exception): shot("failed")
    finally:
        with contextlib.suppress(Exception): c("quit", timeout=30)
        b.stop(process); sock.unlink(missing_ok=True)


if where == "single":
    run(None, lambda c, line: c("command " + line))
else:
    options = argparse.Namespace(server="vanilla", server_build=None, server_bots=0, bots_build=None, build=str(ROOT / "bin"),
                                 heap="2G", seconds=1, settle=1)
    with b.LocalServer(options, 8) as local:
        java = next(v for v in vars(local).values() if isinstance(v, subprocess.Popen))

        def console(c, line):
            import io
            java.stdin.write(line + "\n" if isinstance(java.stdin, io.TextIOBase) else (line + "\n").encode()); java.stdin.flush()
        run(local.address, console)

log = home / "logs/latest.log"
lines = log.read_text("utf-8", errors="replace").splitlines() if log.exists() else []
for line in lines:
    if "mod" in line.lower() or "adapter" in line.lower() or "26.3" in line: print("      |", line[:230])
if wasm:
    loaded = next((l for l in lines if "wasm mods loaded" in l), "")
    check(f"all {len(wasm)} wasm mods load", f"loaded ({len(wasm)})" in loaded, loaded[-150:])
bad = [l for l in lines if ("panicked" in l or "refused" in l or "ERROR" in l) and "wgpu" not in l]
check("no errors in the log", not bad, bad[:3])
print("failed checks:", fails); sys.exit(fails)
