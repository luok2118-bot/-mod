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
SOURCE = ROOT / "mod"
STATE = ROOT / ".factorio"


def metadata():
    info = json.loads((SOURCE / "info.json").read_text(encoding="utf-8"))
    for field in ("name", "version", "title", "author", "factorio_version"):
        if not isinstance(info.get(field), str) or not info[field].strip():
            raise ValueError(f"info.json 缺少有效字段 {field}")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", info["name"]):
        raise ValueError("工作台要求 Mod 名称仅使用英文字母、数字、下划线或短横线")
    if not re.fullmatch(r"\d+\.\d+\.\d+", info["version"], re.ASCII):
        raise ValueError("Mod 版本格式应为 x.y.z")
    return info


def build(info):
    stem = f"{info['name']}_{info['version']}"
    output = ROOT / "dist" / f"{stem}.zip"
    output.parent.mkdir(exist_ok=True)
    archive = output.with_suffix(f".{uuid4().hex}.tmp")
    try:
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as package:
            for path in sorted(SOURCE.rglob("*")):
                if path.is_file():
                    package.write(path, (Path(stem) / path.relative_to(SOURCE)).as_posix())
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


def run_game(action, info, archive):
    game = executable()
    data = game.parents[2] / "data"
    base = json.loads((data / "base/info.json").read_text(encoding="utf-8"))
    if ".".join(base["version"].split(".")[:2]) != info["factorio_version"]:
        raise ValueError(f"游戏版本 {base['version']} 与目标 {info['factorio_version']} 不符")
    mods = STATE / "packages" / archive.stem
    mods.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(archive, mods / archive.name)
    enabled = [{"name": name, "enabled": True} for name in ("base", info["name"])]
    for expansion in ("quality", "elevated-rails", "space-age"):
        enabled.append({"name": expansion, "enabled": False})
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
    parser = argparse.ArgumentParser(description="异星工场 Mod 工作台")
    parser.add_argument("action", choices=("check", "build", "smoke", "play"))
    action = parser.parse_args().action
    info = metadata()
    if action == "check":
        print(f"{info['name']} {info['version']} / Factorio {info['factorio_version']}")
        return
    archive = build(info)
    if action != "build":
        run_game(action, info, archive)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
