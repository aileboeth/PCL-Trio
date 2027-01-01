"""在 GitHub 的编译机上，把原生模组编进官方预编译的 Horizon（.github/workflows/rust-mods.yml）。

模组的版本和校验值在 tools/rust-mods.json。生成资源要用到的 Minecraft 文件从 Mojang 临时下载，
只留在编译机上，不会进入结果。

用法: python tools/build-native.py <工作文件夹> <每日版标签> <结果文件夹>
"""

import concurrent.futures
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import time
import urllib.request
import zipfile

import mods_patch
import mods_zh

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERSIONS = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"


def fetch(url, path, sha=None, kind="sha1"):
    """下载一个文件；校验值不对就重试，三次都不对就报错。"""
    if path.is_file() and sha and hashlib.new(kind, path.read_bytes()).hexdigest() == sha:
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    error = None
    for attempt in range(3):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "pcl-trio-build"})
            with urllib.request.urlopen(request, timeout=60) as response:
                data = response.read()
            if sha and hashlib.new(kind, data).hexdigest() != sha:
                raise ValueError("校验值不对")
            path.write_bytes(data)
            return path
        except (OSError, ValueError) as failure:
            error = failure
            time.sleep(1 + attempt)
    raise SystemExit(f"下载失败 {url}: {error}")


def minecraft(folder, version):
    """像官方启动器一样排好一个 .minecraft：版本、支持库和素材。"""
    listed = json.loads(fetch(VERSIONS, folder / "manifest.json").read_text("utf-8"))["versions"]
    entry = next(v for v in listed if v["id"] == version)
    home = folder / "versions" / version
    details = json.loads(fetch(entry["url"], home / f"{version}.json", entry["sha1"]).read_text("utf-8"))
    client = details["downloads"]["client"]
    wanted = [(client["url"], home / f"{version}.jar", client["sha1"])]
    for library in details["libraries"]:
        artifact = library.get("downloads", {}).get("artifact")
        if artifact:
            wanted.append((artifact["url"], folder / "libraries" / artifact["path"], artifact["sha1"]))
    index = details["assetIndex"]
    listing = fetch(index["url"], folder / "assets" / "indexes" / f"{index['id']}.json", index["sha1"])
    for value in {o["hash"] for o in json.loads(listing.read_text("utf-8"))["objects"].values()}:
        part = f"{value[:2]}/{value}"
        wanted.append((f"https://resources.download.minecraft.net/{part}", folder / "assets" / "objects" / part, value))
    with concurrent.futures.ThreadPoolExecutor(32) as pool:
        list(pool.map(lambda item: fetch(*item), wanted))
    print(f"Minecraft {version}: {len(wanted)} 个文件", flush=True)


def main():
    work, tag, output = pathlib.Path(sys.argv[1]).resolve(), sys.argv[2], pathlib.Path(sys.argv[3]).resolve()
    plan = json.loads((ROOT / "tools" / "rust-mods.json").read_text("utf-8"))
    started = time.time()

    def step(name):
        print(f"\n===== {name} ({time.time() - started:.0f} s)", flush=True)

    step("启动器和模组源码")
    tool = plan["launcher"]
    archive = fetch(tool["url"], work / "launcher.zip", tool["sha256"], "sha256")
    with zipfile.ZipFile(archive) as packed:
        packed.extractall(work / "launcher")
    launcher = next((work / "launcher").rglob("horizon-launcher.exe"))
    mods = work / "mods"
    for mod in plan["mods"]:
        url = f"{plan['registry']}/{mod['id']}-{mod['version']}/{mod['file']}"
        package = fetch(url, work / "packages" / mod["file"], mod["sha256"], "sha256")
        with zipfile.ZipFile(package) as packed:
            packed.extractall(mods / mod["id"])
        mods_zh.apply(mods / mod["id"])
        mods_patch.apply(mods / mod["id"])
    for own in sorted((ROOT / "mods-native").glob("*/horizon-mod.toml")):
        shutil.copytree(own.parent, mods / own.parent.name)
    print("模组:", ", ".join(sorted(p.name for p in mods.iterdir())))

    home = work / "home"
    env = dict(os.environ, HORIZON_LAUNCHER_HOME=str(home), HORIZON_HOME=str(work / "game"))

    def run(*arguments):
        print(">", " ".join(map(str, arguments)), flush=True)
        done = subprocess.run([launcher, *arguments], env=env, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        # 进度条用 \r 刷新，只留每行最后的样子。
        for line in done.stdout.decode("utf-8", "replace").splitlines():
            if line.strip():
                print("  ", line.split("\r")[-1][:400], flush=True)
        return done.returncode

    step(f"安装 {tag}")
    if run("install", tag):
        raise SystemExit("安装官方版本失败")

    step("生成游戏资源")
    minecraft(work / "minecraft", plan["minecraft"])
    if run("prepare", "--version", tag, "--minecraft", work / "minecraft"):
        raise SystemExit("生成资源失败")

    step("编译模组")
    code = run("native-build", mods, "--version", tag, "--trust-native-code", "--verbose")
    output.mkdir(parents=True, exist_ok=True)
    for log in home.rglob("*.log"):
        shutil.copy2(log, output / log.name)
    built = [p for p in (home / "versions").iterdir() if p.name.startswith("native-")]
    if code or not built:
        raise SystemExit(f"编译失败（{code}）")

    for folder in built:
        left = json.loads((folder / "native-mods.json").read_text("utf-8"))["left_out"]
        if left:
            raise SystemExit("这些模组没有编进去: " + "; ".join(f"{mod['id']} ({mod['why']}: {mod['with'][:300]})" for mod in left))

    step("收集结果")
    for folder in built:
        for path in sorted(folder.rglob("*")):
            inside = path.relative_to(folder)
            # .local 是 Mojang 的资源，不能带走。
            if path.is_file() and inside.parts[0] != ".local":
                if len(inside.parts) == 1:
                    print(f"   {inside} {path.stat().st_size / 1e6:.1f} MB")
                target = output / folder.name / inside
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, target)
    step("完成")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
