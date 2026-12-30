"""用隔离的 Factorio 进程验证 30 台机甲的实际朝向、位移和命中。"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import 工作台


TERRAINS = ("近墙", "远墙", "整墙", "短墙", "宽门", "改门", "错墙", "厂区实战")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--flight", action="store_true", help="测试跨水飞行、敌方机枪炮塔命中和改降")
    mode.add_argument("--terrain", choices=(*TERRAINS, "全部"), help="测试 30 台机甲在指定地形中的通过和接敌")
    parser.add_argument("--compare", type=Path, help="旧版模组源码目录，仅报告结果")
    args = parser.parse_args()
    for scene in TERRAINS if args.terrain == "全部" else [args.terrain]:
        run(args, scene)


def run(args, scene):
    script = Path(__file__).with_name("环太平洋飞行测试.lua") if args.flight else Path(__file__).with_suffix(".lua")
    ticks = "1700" if args.flight else "3900"
    settings = ""
    if scene:
        script = Path(__file__).with_name("环太平洋复杂地形测试.lua")
        travel = scene in ("整墙", "短墙", "宽门", "改门")
        ticks = "6000" if scene == "厂区实战" else "3150" if travel else "5100"
        settings = f'local scene,end_tick="{scene}",{int(ticks)-1}\n'
    source = args.compare or ROOT / "模组" / "环太平洋"
    info = 工作台.metadata(source)
    game = 工作台.executable()
    data = game.parents[2] / "data"
    version = json.loads((data / "base/info.json").read_text(encoding="utf-8"))["version"]
    if not version.startswith(info["factorio_version"] + "."):
        raise ValueError(f"游戏版本 {version} 与模组不匹配")
    print(f"Factorio {version}，环太平洋 {info['version']}", flush=True)
    工作台.STATE.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="pacific-rim-", dir=工作台.STATE) as temp:
        work = Path(temp)
        config = work / "config.ini"
        config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={work.as_posix()}\n", encoding="utf-8")
        mods = work / "mods"
        copy = mods / f"{info['name']}_{info['version']}"
        shutil.copytree(source, copy)
        names = ["base", *sorted(工作台.required_expansions(info)), info["name"]]
        enabled = [{"name": name, "enabled": True} for name in names]
        (mods / "mod-list.json").write_text(json.dumps({"mods": enabled}), encoding="utf-8")
        # 仅临时副本调用模组的出仓入口，不添加发布版控制台命令。
        with (copy / "control.lua").open("a", encoding="utf-8") as control:
            control.write("\n" + settings + script.read_text(encoding="utf-8"))
        save = work / "test.zip"
        cmd = [game, "--config", config, "--mod-directory", mods]
        for options in (["--create", save, "--map-gen-seed", "2052"],
                        ["--benchmark", save, "--benchmark-runs", "1", "--benchmark-ticks", ticks]):
            proc = subprocess.run(cmd + options, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if proc.returncode:
                raise RuntimeError(proc.stdout.decode("utf-8", errors="replace")[-2400:])
        text = (work / "script-output" / "result.txt").read_text(encoding="utf-8")
        print(text)
        if not args.compare and "未通过" in text:
            raise ValueError("机甲引擎测试未通过")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as exc:
        raise SystemExit(str(exc))
