"""Java (with the player's own performance mods) against the Rust edition, and the Rust edition against itself with
other settings. Horizon's own tools/perf_bench.py does the work (same seed, same flights, same statistics code); this
only gives it the player's settings and adds a graphics card log.

    python compare-bench.py NAME --game java|rust [--distance 32] [--sim 32] [--size 2560x1600] [--repeats 2]
        [--scenes village,forest,ocean,mountain] [--set options.txt-key=value]... [--gfx horizon-graphics-key=value]...
        [--server] [--seconds 12]
    python compare-bench.py --show NAME...          one table

One game at a time, on a plugged-in and otherwise idle machine. Results: run/compare/NAME.json.
"""
import argparse
import contextlib
import json
import os
import shutil
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUT = ROOT / "run/compare"
INSTANCE = Path(r"D:\game\pcl2\.minecraft\versions\server-recovered")
JAVA_HOME = Path(r"D:\JDK\jdk25")
os.environ["JAVA_HOME"] = str(JAVA_HOME)
sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab  # noqa: E402
import perf_bench as bench  # noqa: E402

# What the player's Java instance uses (options.txt of 12-29); both games get the same.
PLAYER = {"renderClouds": '"false"', "cloudRange": "128", "maxAnisotropyBit": "2", "textureFiltering": "0",
          "prioritizeChunkUpdates": "0", "guiScale": "5"}
# The mods that change performance, and what they need. Read from the instance, which is never written to.
MODS = ["sodium-fabric", "lithium-fabric", "ferritecore", "ImmediatelyFast", "entityculling", "iris-fabric", "Ixeris",
        "fabric-api-"]
CONFIGS = ["sodium-options.json", "iris.properties", "entityculling.json", "immediatelyfast.json", "lithium.properties"]
# The launcher's own JVM arguments for that instance (LatestLaunch.bat).
JVM = ["-XX:+UnlockExperimentalVMOptions", "-XX:+UseCompactObjectHeaders", "-XX:+UseG1GC", "-XX:G1NewSizePercent=20",
       "-XX:G1ReservePercent=20", "-XX:G1HeapRegionSize=32M", "-XX:MaxGCPauseMillis=50", "-XX:+PerfDisableSharedMem",
       "-XX:MinHeapFreeRatio=25", "-XX:MaxHeapFreeRatio=40"]


class Card(threading.Thread):
    """The whole graphics card once a second: (time, MB used, % busy, W, degrees)."""

    def __init__(self):
        super().__init__(daemon=True)
        self.samples, self.done = [], threading.Event()

    def run(self):
        while not self.done.is_set():
            out = subprocess.run(["nvidia-smi", "--query-gpu=memory.used,utilization.gpu,power.draw,temperature.gpu",
                                  "--format=csv,noheader,nounits"], capture_output=True, text=True)
            with contextlib.suppress(ValueError):
                self.samples.append((time.time(), *(float(v) for v in out.stdout.strip().split(","))))
            self.done.wait(1)


def patch(args):
    bench.OPTIONS.update(PLAYER, simulationDistance=str(args.sim))
    for item in args.set:
        key, _, value = item.partition("=")
        bench.OPTIONS[key] = value
    bench.LAUNCHER_JVM[:] = JVM
    jars = [next((p for p in sorted((INSTANCE / "mods").glob("*.jar")) if p.name.startswith(m)), None) for m in MODS]
    bench.perf_mod_jars = lambda: [j for j in jars if j]
    write = bench.write_options

    def write_options(game_dir, distance, version=None):
        text = write(game_dir, distance, version)
        if args.game == "java":
            (game_dir / "config").mkdir(exist_ok=True)
            for name in CONFIGS:
                if (INSTANCE / "config" / name).exists():
                    shutil.copy(INSTANCE / "config" / name, game_dir / "config")
        elif args.gfx:
            lines = "".join(item.replace("=", ":", 1) + "\n" for item in args.gfx)
            (game_dir / "horizon-graphics.txt").write_text("preset:custom\n" + lines)
        return text

    bench.write_options = write_options
    # perf_bench keeps the settings beside the game only for options.txt; HORIZON_HOME is where the graphics file is read.
    env = lab.game_env
    lab.game_env = lambda base=None, **extra: env(base, **{"HORIZON_HOME": bench.WORK / "horizon", **extra})


def run(args):
    patch(args)
    bench.WORK.mkdir(parents=True, exist_ok=True)
    width, height = (int(v) for v in args.size.split("x"))
    if args.game == "rust":
        # Its window size is in Windows' scaled units, Java's in pixels: at 150% the same numbers would be 2.25 x the pixels.
        import ctypes
        ctypes.windll.user32.SetProcessDPIAware()
        scale = ctypes.windll.user32.GetDpiForSystem() / 96
        width, height = round(width / scale), round(height / scale)
    a = argparse.Namespace(
        game="vanilla-mods" if args.game == "java" else "horizon", label=args.name, scenes=args.scenes,
        seconds=args.seconds, settle=args.settle, timeout=240.0, heap="5427m", offscreen=False, resources=str(lab.RESOURCES),
        build=str(args.build), repeats=args.repeats, port_work=None, warm=False, server="vanilla" if args.server else None,
        server_build=None, server_bots=0, bots_build=None, width=width, height=height,
        # One long straight trip at the speed of the other flights, to see whether memory keeps growing.
        extra_scenes=[("long", (-960.0, 150.0, -176.0), (-960.0, 150.0, -176.0 + args.long), 25.0)] if args.long else [])
    if args.long:
        a.scenes, a.seconds, a.timeout = "none", args.long / 16, args.long / 16 + 240
        # The flight's answer comes when it is over.
        ask = bench.Control.__call__
        bench.Control.__call__ = lambda self, *x, **k: ask(self, *x, **{"timeout": a.timeout, **k})
    game = bench.run_vanilla if args.game == "java" else bench.run_horizon
    runs = []
    with contextlib.ExitStack() as stack:
        if args.server:
            server = stack.enter_context(bench.LocalServer(a, args.distance))
            a.server_address = server.address
            if server.fresh:
                print("first join of the new server world (not measured)", flush=True)
                game(a, args.distance)
        for _ in range(args.repeats):
            card = Card()
            card.start()
            try:
                result = game(a, args.distance)
            finally:
                card.done.set()
            result["card"] = card.samples
            runs.append(result)
    drawn = (runs[0].get("renderer") or {}).get("size")
    if drawn and any(abs(d - int(w)) > 2 for d, w in zip(drawn, args.size.split("x"))):
        print(f"WARNING: drawn at {drawn}, not {args.size}: not comparable")
    entry = {"name": args.name, "game": args.game, "distance": args.distance, "sim": args.sim, "size": args.size,
             "options": args.set, "graphics": args.gfx, "server": args.server,
             "renderer": runs[0].get("renderer"), "startup": [r["startup"] for r in runs],
             "memory": [r["memory"] for r in runs], "card": [], "scenes": {}}
    for r in runs:
        mb = [s[1] for s in r["card"]]
        busy = [s[2] for s in r["card"]]
        entry["card"].append({"max_mb": max(mb, default=None), "start_mb": mb[0] if mb else None,
                              "busy_p90": sorted(busy)[int(len(busy) * .9)] if busy else None,
                              "mb_over_time": mb[::15],
                              "max_c": max((s[4] for s in r["card"]), default=None)})
    for name in runs[0]["scenes"]:
        got = []
        for i, r in enumerate(runs):
            scene = r["scenes"][name]
            f = bench.frames(name, i, scene["frame_ms"], scene.get("cpu_ms", ()), scene.get("gpu_ms", ()))
            got.append({**{k: f.get(k) for k in ("avg_fps", "low_1pct_fps", "low_01pct_fps", "p50_ms", "p99_ms", "max_ms",
                                                  "cpu_p50_ms", "gpu_p50_ms")},
                        # The share of time spent in frames that a 180 Hz screen shows late, and that anyone notices.
                        "late_180": 100 * sum(t for t in scene["frame_ms"] if t > 8.0) / sum(scene["frame_ms"]),
                        "over_16ms": sum(t > 16.7 for t in scene["frame_ms"]),
                        "load_s": scene["load_s"], "gpu_mb": scene.get("gpu_mb"), "rss_mb": scene.get("rss_mb")})
        entry["scenes"][name] = got
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{args.name}.json").write_text(json.dumps(entry, indent=1))
    show([args.name])


def mean(values):
    values = [v for v in values if v is not None]
    return statistics.mean(values) if values else None


def num(value, digits=0):
    return "-" if value is None else f"{value:.{digits}f}"


def show(names):
    print("run | scene | avg FPS | 1% low | 0.1% low | slowest ms | load s | RAM MB | card MB (max) | card busy %")
    for name in names:
        path = OUT / f"{name}.json"
        if not path.exists():
            print(f"{name} | no result")
            continue
        e = json.loads(path.read_text())
        card = f"{num(mean([c['max_mb'] for c in e['card']]))} | {num(mean([c['busy_p90'] for c in e['card']]))}"
        for scene, runs in e["scenes"].items():
            cells = [num(mean([r[k] for r in runs]), d) for k, d in (
                ("avg_fps", 0), ("low_1pct_fps", 0), ("low_01pct_fps", 0), ("max_ms", 0), ("load_s", 1), ("rss_mb", 0))]
            spread = [r["avg_fps"] for r in runs]
            cells[0] += f" ({min(spread):.0f}-{max(spread):.0f})" if len(spread) > 1 else ""
            print(" | ".join([name, scene, *cells, card]))
        print(f"  start: title {num(mean([s.get('title_s') for s in e['startup']]), 1)} s, in the world "
              f"{num(mean([s.get('world_s') for s in e['startup']]), 1)} s; window {(e['renderer'] or {}).get('size')}")
    sys.stdout.flush()


p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("name", nargs="?")
p.add_argument("--game", choices=["java", "rust"])
p.add_argument("--distance", type=int, default=32)
p.add_argument("--sim", type=int, default=32)
p.add_argument("--size", default="2560x1600")
p.add_argument("--repeats", type=int, default=2)
p.add_argument("--scenes")
p.add_argument("--seconds", type=float, default=12.0)
p.add_argument("--settle", type=float, default=2.0)
p.add_argument("--set", action="append", default=[])
p.add_argument("--gfx", action="append", default=[])
p.add_argument("--server", action="store_true", help="join a local Java 26.3 server instead of a single-player world")
p.add_argument("--long", type=int, default=0, help="fly this many blocks in one go instead of the scenes")
p.add_argument("--build", default=str(ROOT / "bin"))
p.add_argument("--show", nargs="+")
arguments = p.parse_args()
if arguments.show:
    show(arguments.show)
elif arguments.name and arguments.game:
    run(arguments)
else:
    p.error("give NAME and --game, or --show NAMES")
