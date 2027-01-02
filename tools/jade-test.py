"""Looks at blocks and mobs on a local Java 26.3 server that has the real Jade (run\jade-test), to see its server data.
   python jade-test.py CLIENT_FOLDER OUTDIR [CONFIG_FOLDER]"""
import contextlib, math, os, re, shutil, subprocess, sys, threading, time
from pathlib import Path
from PIL import Image
ROOT = Path(__file__).resolve().parent.parent; HERE = ROOT / "run/jade-test"
os.environ["JAVA_HOME"] = r"D:\JDK\jdk25"; sys.path.insert(0, str(ROOT / "horizon/tools"))
import lab, perf_bench as b
client, out = (Path(a).resolve() for a in sys.argv[1:3]); shutil.rmtree(out, ignore_errors=True); out.mkdir(parents=True)
java = subprocess.Popen([r"D:\JDK\jdk25\bin\java.exe", "-Xmx1500M", "-Dfile.encoding=UTF-8", "-Dstdout.encoding=UTF-8", "-jar", "server.jar", "nogui"], cwd=HERE, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
lines = []; threading.Thread(target=lambda: [lines.append(l.rstrip()) for l in java.stdout], daemon=True).start()
def run(c, pause=.05): java.stdin.write(c + "\n"); java.stdin.flush(); time.sleep(pause)
fails = 0
def check(name, ok, note=""):
    global fails; fails += not ok; print("PASS " if ok else "FAIL ", name, "", str(note)[:400], flush=True)
home = HERE / "home"; shutil.rmtree(home, ignore_errors=True); home.mkdir()
if len(sys.argv) > 3: shutil.copytree(sys.argv[3], home / "config")
(home / "horizon-mods.txt").write_text("mod.minimap_worldmap_waypoints_reworked:false\nmod.minihud:false\n")
(home / "options.txt").write_text("lang:zh_cn\nguiScale:2\nrenderDistance:5\npauseOnLostFocus:false\ntutorialStep:none\nonboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:60\nsoundCategory_master:0.0\n")
def many(*ids): return "Items:[" + ",".join(f'{{Slot:{i}b,id:"minecraft:{n}",count:{c}}}' for i, (n, c) in enumerate(ids)) + "]"
SWORD = '{Slot:9b,id:"minecraft:diamond_sword",count:1,components:{"minecraft:enchantments":{"minecraft:sharpness":5},"minecraft:custom_name":"屠龙刀"}}'
BLOCKS = {
    "chest": "chest{" + many(("diamond", 64), ("diamond", 64), ("diamond", 64), ("cherry_log", 32), ("sulfur", 5), ("bread", 7))[:-1] + "," + SWORD + '],CustomName:"我的箱子"}',
    "furnace": "furnace{" + many(("raw_iron", 20), ("coal", 8), ("iron_ingot", 3)) + "}",
    "beehive": "beehive[honey_level=3]{bees:[{entity_data:{id:\"minecraft:bee\"},ticks_in_hive:0,min_ticks_in_hive:60000}]}",
    "brewing": "brewing_stand{Fuel:12b,BrewTime:300s," + many(("potion", 1), ("potion", 1), ("potion", 1), ("nether_wart", 9)) + "}",
    "campfire": "campfire{CookingTimes:[I;100,0,0,0],CookingTotalTimes:[I;6000,6000,0,0]," + many(("beef", 1), ("cod", 1)) + "}", "cauldron": "water_cauldron[level=2]", "loot": 'barrel{LootTable:"minecraft:chests/simple_dungeon"}',
    "hopper": "hopper[enabled=false]{" + many(("redstone", 11)) + "}", "jukebox": 'jukebox[has_record=true]{RecordItem:{id:"minecraft:music_disc_cat",count:1}}',
    "lectern": 'lectern[has_book=true]{Book:{id:"minecraft:written_book",count:1,components:{"minecraft:written_book_content":{title:"日记",author:"Tester",pages:["a"]}}}}',
    "comparator": "comparator{OutputSignal:9}", "dispenser": "dispenser{" + many(("arrow", 64), ("arrow", 30)) + "}", "dropper": "dropper{" + many(("egg", 16)) + "}", "crafter": "crafter{" + many(("oak_planks", 4), ("stick", 2)) + "}",
    "pot": 'decorated_pot{item:{id:"minecraft:emerald",count:5}}', "bookshelf": 'chiseled_bookshelf[facing=north,slot_0_occupied=true,slot_1_occupied=true,slot_2_occupied=true,slot_3_occupied=true,slot_4_occupied=true,slot_5_occupied=true]{' + many(*[("enchanted_book", 1)] * 6) + "}",
    "shelf": "oak_shelf[facing=north]{" + many(("clock", 1), ("compass", 1), ("map", 1)) + "}", "sensor": "calibrated_sculk_sensor[facing=north]", "enderchest": "ender_chest", "blast": "blast_furnace{" + many(("raw_gold", 5), ("coal", 1)) + "}", "shulker": "shulker_box{" + many(("elytra", 1), ("firework_rocket", 64)) + "}", "command": 'command_block{Command:"say hello"}',
}
MOBS = {
    "villager": 'villager ~ ~ ~ {NoAI:1b,VillagerData:{profession:"minecraft:farmer",level:2,type:"minecraft:plains"},RestocksToday:1,LastRestock:0L,Offers:{Recipes:[{buy:{id:"minecraft:wheat",count:20},sell:{id:"minecraft:emerald",count:1},uses:3,maxUses:16}]}}',
    "horse": 'donkey ~ ~ ~ {NoAI:1b,Tame:1b,ChestedHorse:1b,Items:[{Slot:0b,id:"minecraft:carrot",count:9}]}', "curing": 'zombie_villager ~ ~ ~ {NoAI:1b,PersistenceRequired:1b,ConversionTime:3000,VillagerData:{profession:"minecraft:cleric",level:1,type:"minecraft:plains"},equipment:{head:{id:"minecraft:iron_helmet",count:1}}}', "love": "pig ~ ~ ~ {NoAI:1b,Age:3000}", "golem": "copper_golem ~ ~ ~ {NoAI:1b,next_weather_age:-2L}",
    "minecart": "chest_minecart ~ ~ ~ {" + many(("gold_ingot", 40), ("apple", 2)) + "}", "calf": "cow ~ ~ ~ {NoAI:1b,Age:-20000}", "chicken": "chicken ~ ~ ~ {NoAI:1b,EggLayTime:4000}",
    "zombie": 'zombie ~ ~ ~ {NoAI:1b,Silent:1b,PersistenceRequired:1b,active_effects:[{id:"minecraft:strength",duration:99999,amplifier:1},{id:"minecraft:speed",duration:5000}],equipment:{head:{id:"minecraft:iron_helmet",count:1}}}',
    "frame": 'item_frame ~ ~ ~ {Facing:2b,Fixed:1b,Item:{id:"minecraft:golden_apple",count:1}}', "painting": 'painting ~ ~ ~ {facing:2b,variant:"minecraft:kebab"}', "drop": 'item ~ ~ ~ {NoGravity:1b,Age:-32768,PickupDelay:32767,Item:{id:"minecraft:netherite_sword",count:1}}',
    "wolf": "wolf ~ ~ ~ {NoAI:1b,Sitting:1b,Owner:[I;1,2,3,4]}",
}
sock = b.control_path().with_name("trio-jade.json"); sock.unlink(missing_ok=True); p = tap = None; tips = []
try:
    p = subprocess.Popen([str(client / "horizon-client.exe"), "--resources", str(client / "resources"), "--control-socket", str(sock), "--no-pause", "--game-dir", str(home), "--home", str(home), "--width", "1000", "--height", "620"], cwd=home, env=lab.game_env(HORIZON_HOME=home), stdout=open(HERE / "client.txt", "w"), stderr=subprocess.STDOUT); c = b.Control(sock)
    end = time.time() + 120
    while time.time() < end and not any("Done (" in l for l in lines): time.sleep(.3)
    time.sleep(3)  # it says Done before its mods have
    b.poll(c, lambda s: s.get("screen") == "title", 120); tap = subprocess.Popen([sys.executable, str(ROOT / "tools/packet-tap.py"), "25597", "25598", "jade:", str(out / "packets")], stdout=subprocess.PIPE); tap.stdout.readline(); c("connect 127.0.0.1:25597 Tester"); b.wait_loaded(c, lambda q: True, 60, 30); time.sleep(1)
    for line in ("op Tester", "gamemode creative Tester", "time set noon", "kill @e[type=!player]", "gamerule spawn_mobs false", "difficulty normal", "item replace entity Tester enderchest.0 with minecraft:netherite_ingot 3", "forceload add -60 0 90 8", "fill -60 -60 0 90 -57 8 air"): run(line)
    run(f"setblock {44 + 4 * list(MOBS).index('painting')} -60 5 minecraft:stone")
    time.sleep(.5); places = {}
    for i, (n, what) in enumerate(BLOCKS.items()): x = -50 + 4 * i; places[n] = (x, -59.6); run(f"setblock {x} -60 4 minecraft:{what}")
    for i, (n, what) in enumerate(MOBS.items()): x = 44 + 4 * i; places[n] = (x, -59.5 if n not in ("zombie", "villager", "curing") else -58.8); run(f"execute positioned {x + .5} -60 4.5 run summon minecraft:{what}")
    for n, (x, y) in places.items():
        run(f"tp Tester {x + .5} -60 2.3 0 {math.degrees(math.atan2(-58.38 - y, 2.2)):.1f}", .9); f = out / f"{n}.png"; c(f"screenshot {f.as_posix()}"); time.sleep(.45); tips.append((n, f))
    check("the game still runs", p.poll() is None)
except Exception as e: check("no problem on the way", False, f"{type(e).__name__}: {e}")
finally:
    with contextlib.suppress(Exception): c("quit", timeout=30)
    if p: b.stop(p)
    if tap: tap.kill()
    sock.unlink(missing_ok=True); run("stop", 1)
    try: java.wait(40)
    except Exception: java.kill()
log = (home / "logs/latest.log").read_text("utf-8", errors="replace").splitlines() if (home / "logs/latest.log").exists() else []
check("the real Jade answers", any("Connected to Jade on a Java server" in l for l in log), [l for l in log if "Java server" in l][:2])
check("everything it sends is understood", not [l for l in log if "cannot be read" in l or "numbers its blocks" in l], [l for l in log if "cannot be read" in l or "numbers its" in l][:3])
check("nothing refused, still connected", not [l for l in log if "refused" in l or "disconnected" in l.lower()], [l for l in log if "refused" in l or "disconnected" in l.lower()][:3])
bad = [l[11:200] for l in lines if re.search(r"<--\[HERE\]|Could not|Unable|Unknown (block|item|entity)|Invalid", l)]; check("the scene was built", not bad, bad[:5])
if tips:
    wide = 5; w, h = 400, 130; s = Image.new("RGB", (w * wide, h * -(-len(tips) // wide)))
    for i, (n, f) in enumerate(tips): im = Image.open(f).convert("RGB"); s.paste(im.crop((im.width // 2 - w // 2, 0, im.width // 2 + w // 2, h)), (w * (i % wide), h * (i // wide)))
    s.save(out / "sheet.png")
print("failed checks:", fails); sys.exit(fails)