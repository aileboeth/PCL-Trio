"""用 Rust 版客户端进一个旧版本的 Java 服务器，逐项检查能不能玩（.github/workflows/old-servers.yml）。

在 GitHub 的 Linux 编译机上运行：没有显卡，用软件画面。服务器和 Minecraft 文件从 Mojang 临时下载，不会保存。

用法: python tools/old-servers-test.py run <服务器版本> <工作文件夹> <结果文件夹>
      python tools/old-servers-test.py report <所有结果的文件夹>
"""

import importlib.util
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import threading
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("build_native", ROOT / "tools" / "build-native.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

NAME = "Tester"
ORDER = ["进服", "画面", "拿到物品", "聊天", "走动", "放方块", "挖方块", "开箱子", "看到生物", "持续在线"]


class Control:
    """游戏的控制接口：每次一行命令，回一行 JSON。"""

    def __init__(self, path):
        self.path = str(path)

    def __call__(self, line, timeout=60):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(timeout)
            s.connect(self.path)
            s.sendall((line + "\n").encode())
            data = b""
            while not data.endswith(b"\n"):
                chunk = s.recv(1 << 20)
                if not chunk:
                    break
                data += chunk
        reply = json.loads(data)
        if isinstance(reply, dict) and "error" in reply:
            raise RuntimeError(f"{line}: {reply['error']}")
        return reply


class Server:
    def __init__(self, version, work):
        listed = json.loads(build.fetch(build.VERSIONS, work / "manifest.json").read_text("utf-8"))["versions"]
        entry = next(v for v in listed if v["id"] == version)
        details = json.loads(build.fetch(entry["url"], work / "server.json", entry["sha1"]).read_text("utf-8"))
        jar = details["downloads"]["server"]
        folder = work / "server"
        build.fetch(jar["url"], folder / "server.jar", jar["sha1"])
        (folder / "eula.txt").write_text("eula=true\n")
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        (folder / "server.properties").write_text("\n".join([
            f"server-port={self.port}", "server-ip=127.0.0.1", "online-mode=false", "enforce-secure-profile=false",
            "level-type=minecraft\\:flat", "gamemode=survival", "difficulty=easy", "spawn-protection=0", "view-distance=5",
            "simulation-distance=5", "max-tick-time=-1", "white-list=false", "enforce-whitelist=false", "spawn-monsters=false", "generate-structures=false", ""]))
        java = details["javaVersion"]["majorVersion"]
        home = os.environ.get(f"JAVA_HOME_{java}_X64") or os.environ["JAVA_HOME_25_X64"]
        self.lines = []
        self.process = subprocess.Popen([f"{home}/bin/java", "-Xmx2G", "-jar", "server.jar", "nogui"], cwd=folder, text=True,
                                        encoding="utf-8", errors="replace", stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT)
        threading.Thread(target=self.read, daemon=True).start()
        if not self.wait(r"Done \(", 240):
            raise RuntimeError("服务器没有启动: " + " / ".join(self.lines[-5:]))

    def read(self):
        for line in self.process.stdout:
            self.lines.append(line.rstrip())

    def wait(self, pattern, seconds, since=0):
        deadline = time.time() + seconds
        while time.time() < deadline:
            for line in self.lines[since:]:
                if re.search(pattern, line):
                    return line
            if self.process.poll() is not None:
                return None
            time.sleep(.1)
        return None

    def __call__(self, line, pattern=None, seconds=8):
        since = len(self.lines)
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()
        return self.wait(pattern, seconds, since) if pattern else None

    def stop(self):
        try:
            self("stop")
            self.process.wait(30)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


def position(server):
    line = server(f"data get entity {NAME} Pos", r"entity data: \[")
    return [float(v) for v in re.findall(r"(-?[\d.]+)d", line)] if line else None


def prepare(work):
    """官方的 Linux 版客户端，和模组版用的是同一个版本。返回程序和资源的位置。"""
    plan = json.loads((ROOT / "tools" / "rust-mods.json").read_text("utf-8"))
    tool, tag = plan["linux_launcher"], plan["base"]
    archive = build.fetch(tool["url"], work / "launcher.tar.gz", tool["sha256"], "sha256")
    with tarfile.open(archive) as packed:
        packed.extractall(work / "launcher", filter="data")
    launcher = next(p for p in (work / "launcher").rglob("horizon-launcher") if p.is_file())
    env = dict(os.environ, HORIZON_LAUNCHER_HOME=str(work / "home"), HORIZON_HOME=str(work / "game"))
    build.minecraft(work / "minecraft", plan["minecraft"])
    for arguments in (["install", tag], ["prepare", "--version", tag, "--minecraft", str(work / "minecraft")]):
        done = subprocess.run([launcher, *arguments], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, errors="replace")
        if done.returncode:
            raise RuntimeError(f"{arguments[0]} 失败: {done.stdout[-1500:]}")
    folder = work / "home" / "versions" / tag
    # 和我们的安装包一样放在自己的文件夹里：官方启动器管理的文件夹只能由它启动。
    own = work / "client"
    shutil.move(folder / ".local" / "horizon-client" / plan["minecraft"], work / "resources")
    shutil.copytree(folder, own, ignore=shutil.ignore_patterns(".*", "tools"))
    return own / "horizon-client", work / "resources"


def play(version, work, out, result):
    program, resources = prepare(work)
    print(f"客户端准备好了 ({result.seconds()} s)", flush=True)
    server = Server(version, work)
    print(f"服务器 {version} 启动了 ({result.seconds()} s)", flush=True)
    home = work / "play"
    home.mkdir()
    (home / "options.txt").write_text(
        "version:5141\nlang:zh_cn\nguiScale:2\nrenderDistance:4\nsimulationDistance:5\npauseOnLostFocus:false\ntutorialStep:none\n"
        "onboardAccessibility:false\nskipMultiplayerWarning:true\nmaxFps:30\nsoundCategory_master:0.0\n")
    control = pathlib.Path("/tmp/trio-old-server.sock")
    control.unlink(missing_ok=True)
    env = dict(os.environ, HORIZON_HOME=str(home), HORIZON_NO_AUDIO="1", HORIZON_TELEMETRY_URL="off", HORIZON_NO_DISCORD="1")
    output = open(out / "client.txt", "w")
    game = subprocess.Popen([program, "--resources", resources, "--control-socket", str(control), "--no-pause", "--game-dir", home,
                             "--home", home, "--width", "854", "--height", "480"], cwd=home, env=env, stdout=output,
                            stderr=subprocess.STDOUT)
    c = Control(control)

    def wait(test, seconds, what):
        deadline, error = time.time() + seconds, None
        while time.time() < deadline:
            if game.poll() is not None:
                raise RuntimeError(f"客户端退出了，返回值 {game.returncode}")
            try:
                if test():
                    return
            except (OSError, ValueError, RuntimeError, KeyError, TypeError) as failure:
                error = failure
            time.sleep(.3)
        raise RuntimeError(f"{what}: {seconds} 秒没有完成 {error or ''}")

    def shot(name):
        c(f"screenshot {out / (name + '.png')}")
        time.sleep(1)

    try:
        wait(lambda: c("status").get("screen") == "title", 180, "打开客户端")

        def join():
            c(f"connect 127.0.0.1:{server.port} {NAME}")
            try:
                wait(lambda: c("status").get("player"), 90, "进入世界")
            except RuntimeError:
                shot("refused")
                raise RuntimeError("没有进去: " + json.dumps(c("screen"), ensure_ascii=False)[:500]) from None
            if not server.wait(rf"{NAME} joined the game", 5):
                raise RuntimeError("服务器没有记录到玩家")

        if not result.check("进服", join):
            return
        joined = time.time()
        server(f"op {NAME}")
        server("time set noon")
        server(f"gamemode creative {NAME}")
        time.sleep(6)

        def picture():
            if c("status").get("chunks", 0) < 20:
                raise RuntimeError(f"只收到 {c('status').get('chunks')} 个区块")
            at = [int(v // 1) for v in position(server)]
            ground = json.dumps(c(f"block {at[0]} {at[1] - 1} {at[2]}"))
            if "grass_block" not in ground:
                raise RuntimeError(f"脚下应该是草方块: {ground[:200]}")
            shot("world")

        def items():
            server(f"give {NAME} minecraft:stone 5")
            server(f"give {NAME} minecraft:diamond_sword 1")
            time.sleep(2)
            have = json.dumps(c("inventory"))
            for item in ("minecraft:stone", "minecraft:diamond_sword"):
                if item not in have and item.split(":")[1] not in have:
                    raise RuntimeError(f"没有收到 {item}")

        def chat():
            since = len(server.lines)
            c("chat hello from rust")
            if not server.wait(rf"<{NAME}> hello from rust", 8, since):
                raise RuntimeError("服务器没有收到聊天")
            server("say hello from java")
            time.sleep(1.5)
            if "hello from java" not in json.dumps(c("messages")):
                raise RuntimeError("客户端没有收到聊天")

        def move():
            before = position(server)
            c("move forward 1.5")
            time.sleep(1.5)
            after = position(server)
            if not before or not after or abs(before[0] - after[0]) + abs(before[2] - after[2]) < 1:
                raise RuntimeError(f"服务器上的位置没有变化: {before} -> {after}")

        place = {}

        def spot():
            x, y, z = (int(v // 1) for v in position(server))
            return x, y, z

        def put():
            x, y, z = spot()
            place["at"] = (x, y, z + 2)
            c("select 1")
            c(f"place {x} {y} {z + 2}")
            time.sleep(1)
            if not server(f"execute if block {x} {y} {z + 2} minecraft:stone run say placed-ok", "placed-ok", 5):
                raise RuntimeError("服务器上没有出现方块")

        def dig():
            x, y, z = place.get("at") or spot()
            server(f"setblock {x} {y} {z} minecraft:stone")
            time.sleep(1)
            c("select 1")
            c(f"break {x} {y} {z}")
            time.sleep(1)
            if not server(f"execute if block {x} {y} {z} minecraft:air run say broken-ok", "broken-ok", 5):
                raise RuntimeError("服务器上的方块还在")

        def chest():
            x, y, z = spot()
            z += 2
            server(f"setblock {x} {y} {z} minecraft:chest")
            server(f"item replace block {x} {y} {z} container.0 with minecraft:emerald 7")
            time.sleep(1)
            c(f"interact {x} {y} {z}")
            time.sleep(1.5)
            menu = json.dumps(c("menu"))
            shot("chest")
            c("close")
            if "emerald" not in menu:
                raise RuntimeError(f"箱子里没有看到绿宝石: {menu[:200]}")

        def mob():
            x, y, z = spot()
            server(f"summon minecraft:cow {x + 2} {y} {z + 3}")
            time.sleep(2)
            if "cow" not in json.dumps(c("entities")):
                raise RuntimeError("没有看到牛")
            shot("mob")

        def stay():
            time.sleep(max(0, 45 - (time.time() - joined)))
            left = next((line for line in server.lines if f"{NAME} lost connection" in line or f"{NAME} left the game" in line), None)
            if left or not c("status").get("player"):
                raise RuntimeError(f"中途掉线: {left}")

        for name, test in zip(ORDER[1:], (picture, items, chat, move, put, dig, chest, mob, stay)):
            result.check(name, test)
            if game.poll() is not None:
                raise RuntimeError(f"客户端崩溃，返回值 {game.returncode}")
    finally:
        try:
            c("quit", 20)
            game.wait(20)
        except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired):
            game.kill()
        server.stop()
        (out / "server.txt").write_text("\n".join(server.lines), "utf-8")
        for log in [*home.glob("logs/latest.log"), *home.glob("crash-reports/*")]:
            shutil.copy2(log, out / log.name)


class Result:
    def __init__(self, version):
        self.started, self.data = time.time(), {"version": version, "checks": {}, "error": ""}

    def seconds(self):
        return int(time.time() - self.started)

    def check(self, name, test):
        try:
            test()
            self.data["checks"][name] = ""
            print(f"PASS  {name}", flush=True)
            return True
        except Exception as error:  # 一项出错不影响后面的检查
            self.data["checks"][name] = f"{type(error).__name__}: {error}"[:600]
            print(f"FAIL  {name}  {self.data['checks'][name]}", flush=True)
            return False


def run(version, work, out):
    work, out = pathlib.Path(work).resolve(), pathlib.Path(out).resolve()
    work.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)
    result = Result(version)
    try:
        play(version, work, out, result)
    except Exception as error:
        result.data["error"] = f"{type(error).__name__}: {error}"[:1500]
        print("ERROR", result.data["error"], flush=True)
    result.data["seconds"] = result.seconds()
    (out / "result.json").write_text(json.dumps(result.data, ensure_ascii=False, indent=1), "utf-8")


def report(folder):
    results = [json.loads(p.read_text("utf-8")) for p in pathlib.Path(folder).rglob("result.json")]
    results.sort(key=lambda r: [int(v) for v in r["version"].split(".")], reverse=True)
    print("# Rust 版 26.4.1 客户端能进哪些服务器\n")
    print("| 服务器版本 | 结论 | " + " | ".join(ORDER) + " |")
    print("| --- | --- | " + " | ".join("---" for _ in ORDER) + " |")
    notes = []
    for r in results:
        checks = r["checks"]
        passed = [name for name in ORDER if checks.get(name) == ""]
        verdict = "测试没有跑起来" if not checks else "❌ 进不去" if "进服" not in passed else "✅ 可以玩" if len(passed) == len(ORDER) else "⚠️ 能进，有问题"
        print(f"| {r['version']} | {verdict} | " + " | ".join("✅" if n in passed else "❌" if n in checks else "–" for n in ORDER) + " |")
        notes += [f"- **{r['version']} {name}**：{text}" for name, text in checks.items() if text]
        if r["error"]:
            notes.append(f"- **{r['version']}**：{r['error']}")
    if notes:
        print("\n## 没通过的原因\n\n" + "\n".join(note.replace("\n", " ") for note in notes))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    if sys.argv[1] == "run":
        run(*sys.argv[2:5])
    else:
        report(sys.argv[2])
