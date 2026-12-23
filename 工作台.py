import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from uuid import uuid4
import zipfile


ROOT = Path(__file__).resolve().parent
MODS = ROOT / "模组"
DIST = ROOT / "发布"
STATE = ROOT / ".游戏状态"


def metadata(source):
    info = json.loads((source / "info.json").read_text(encoding="utf-8"))
    for field in ("name", "version", "title", "author", "factorio_version"):
        if not isinstance(info.get(field), str) or not info[field].strip():
            raise ValueError(f"{source.name}/info.json 缺少有效字段 {field}")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", info["name"]):
        raise ValueError("工作台要求 Mod 内部名称仅使用英文字母、数字、下划线或短横线")
    if not re.fullmatch(r"\d+\.\d+\.\d+", info["version"], re.ASCII):
        raise ValueError("Mod 版本格式应为 x.y.z")
    return info


def sources():
    if not MODS.is_dir():
        raise ValueError("找不到模组目录")
    found = [path for path in sorted(MODS.iterdir()) if path.is_dir() and (path / "info.json").is_file()]
    if not found:
        raise ValueError("模组目录下没有可用的 Mod")
    return found


def targets(name):
    if not name:
        return sources()
    candidates = sources()
    for source in candidates:
        if source.name == name or metadata(source)["name"] == name:
            return [source]
    raise ValueError(f"找不到 Mod {name}。可用 Mod：{'、'.join(path.name for path in candidates)}")


def build(source, info):
    stem = f"{info['name']}_{info['version']}"
    output = DIST / f"{stem}.zip"
    output.parent.mkdir(exist_ok=True)
    archive = output.with_suffix(f".{uuid4().hex}.tmp")
    try:
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as package:
            for path in sorted(source.rglob("*")):
                if path.is_file():
                    package.write(path, (Path(stem) / path.relative_to(source)).as_posix())
        with zipfile.ZipFile(archive) as package:
            if package.testzip():
                raise ValueError("压缩包 CRC 校验失败")
        archive.replace(output)
    finally:
        archive.unlink(missing_ok=True)
    print(output, flush=True)
    return output


def executable():
    override = os.environ.get("FACTORIO_EXE")
    if override:
        candidates = [Path(override)]
    else:
        on_path = shutil.which("factorio")
        candidates = [Path(on_path)] if on_path else []
        steam = Path(os.environ.get("ProgramFiles(x86)", "C:/Program Files (x86)")) / "Steam"
        libraries = [steam, Path("D:/SteamLibrary")]
        manifest = steam / "steamapps/libraryfolders.vdf"
        if manifest.is_file():
            for entry in re.findall(r'"path"\s+"([^"]+)"', manifest.read_text(encoding="utf-8")):
                libraries.append(Path(entry.replace("\\\\", "\\")))
        candidates.extend(lib / "steamapps/common/Factorio/bin/x64/factorio.exe" for lib in libraries)
        candidates.append(Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Factorio/bin/x64/factorio.exe")
    for path in candidates:
        if path.is_file():
            return path.resolve()
    raise ValueError("找不到 Factorio。请将 FACTORIO_EXE 设为游戏可执行文件的完整路径。")


def required_expansions(info):
    names = set()
    for dependency in info.get("dependencies", []):
        if not isinstance(dependency, str):
            continue
        text = dependency.strip()
        if text.startswith("?") or text.startswith("(?)"):
            continue
        parts = text.split()
        if parts and parts[0] in ("quality", "elevated-rails", "space-age"):
            names.add(parts[0])
    if "space-age" in names:
        names.update(("quality", "elevated-rails"))
    return names


def run_game(action, info, archive):
    game = executable()
    data = game.parents[2] / "data"
    base = json.loads((data / "base/info.json").read_text(encoding="utf-8"))
    if ".".join(base["version"].split(".")[:2]) != info["factorio_version"]:
        raise ValueError(f"游戏版本 {base['version']} 与目标 {info['factorio_version']} 不符")
    mods = STATE / "packages" / archive.stem
    mods.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(archive, mods / archive.name)
    required = required_expansions(info)
    enabled = [{"name": "base", "enabled": True}]
    for expansion in ("quality", "elevated-rails", "space-age"):
        enabled.append({"name": expansion, "enabled": expansion in required})
    enabled.append({"name": info["name"], "enabled": True})
    (mods / "mod-list.json").write_text(json.dumps({"mods": enabled}), encoding="utf-8")
    config = STATE / "config.ini"
    if not config.exists():
        config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={STATE.as_posix()}\n", encoding="utf-8")
    args = [str(game), "--config", str(config), "--mod-directory", str(mods)]
    if action == "smoke":
        save = STATE / f"smoke-{uuid4().hex}.zip"
        try:
            subprocess.run([*args, "--create", str(save)], check=True)
            if not zipfile.is_zipfile(save):
                raise ValueError("游戏未生成有效测试存档")
            subprocess.run([*args, "--benchmark", str(save), "--benchmark-ticks", "60"], check=True)
        finally:
            save.unlink(missing_ok=True)
    else:
        subprocess.run(args, check=True)


def main():
    parser = argparse.ArgumentParser(
        description="异星工场 Mod 工作台",
        epilog="操作：list 列出 Mod；check 检查元数据；build 打包；smoke 冒烟测试；play 试玩。",
    )
    parser.add_argument("action", choices=("list", "check", "build", "smoke", "play"), help="要执行的操作")
    parser.add_argument("mod", nargs="?", help="Mod 目录名或内部名称；省略时对全部 Mod 执行")
    args = parser.parse_args()
    if args.action == "list":
        for source in sources():
            info = metadata(source)
            print(f"{source.name}（{info['name']}） {info['version']}")
        return
    entries = [(source, metadata(source)) for source in targets(args.mod)]
    if args.action == "check":
        for source, info in entries:
            print(f"{source.name}（{info['name']}） {info['version']} / Factorio {info['factorio_version']}")
        return
    if args.action == "play" and len(entries) > 1:
        raise ValueError("试玩一次只能启动一个 Mod，请指定 Mod 名称：" + "、".join(source.name for source, _ in entries))
    for source, info in entries:
        archive = build(source, info)
        if args.action != "build":
            run_game(args.action, info, archive)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
