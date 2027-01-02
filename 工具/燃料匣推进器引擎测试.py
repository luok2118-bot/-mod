"""在隔离的临时存档中验证舰载动力与供电安装包。"""
import argparse
import json
from pathlib import Path
import shutil
from statistics import mean, quantiles
import subprocess
import sys
from tempfile import TemporaryDirectory

from 燃料匣推进器打包 import ROOT, SOURCE, build_packages

sys.path.insert(0, str(ROOT))
import 工作台


def timings(text):
    # 去掉建图、离站、采样点与日志输出，只计稳定停靠和飞行的脚本时间。
    dock, flight = [], []
    for line in text.splitlines():
        if line.startswith("tick,"):
            column = line.split(",").index("scriptUpdate")
        elif line.startswith("t") and line[1:2].isdigit() and "," in line:
            row = line.split(",")
            tick = int(row[0][1:])
            if 300 <= tick < 1500:
                dock.append(int(row[column]) / 1e6)
            elif 1800 <= tick < 4200:
                flight.append(int(row[column]) / 1e6)
    if len(dock) != 2400 or len(flight) != 4800:
        raise ValueError("两轮性能记录不完整")
    for name, values in (("停靠", dock), ("飞行", flight)):
        print(f"{name}脚本耗时（毫秒/刻）  平均 {mean(values):.4f}  P99 {quantiles(values, n=100)[98]:.4f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fleet", type=int, help="改为压力测试，每艘装四台推进器，指定船数")
    parser.add_argument("--power", action="store_true", help="压力测试时每艘增加一台发电机和 2 MW 负载")
    parser.add_argument("--package", type=Path, help="直接测试指定的同版本分支安装包")
    args = parser.parse_args()
    if args.fleet is not None and args.fleet < 1:
        parser.error("船数须大于零")
    if args.power and not args.fleet:
        parser.error("--power 需要指定 --fleet")
    game = 工作台.executable()
    data = game.parents[2] / "data"
    version = json.loads((data / "base/info.json").read_text(encoding="utf-8"))["version"]
    branch = version.rsplit(".", 1)[0]
    package = args.package or build_packages().get(branch)
    info = 工作台.metadata(SOURCE)
    if not package or not package.name.startswith(f"{info['name']}_{branch}."):
        raise ValueError(f"没有与 Factorio {version} 匹配的安装包")
    print(f"使用 Factorio {version} 测试 {package.name}", flush=True)
    工作台.STATE.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="nct-", dir=工作台.STATE) as temp:
        work = Path(temp)
        config = work / "config.ini"
        config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={work.as_posix()}\n", encoding="utf-8")
        mods = work / "mods"
        tester = mods / "nct-check"
        tester.mkdir(parents=True)
        shutil.copyfile(package, mods / package.name)
        shutil.copyfile(Path(__file__).with_suffix(".data.lua"), tester / "data.lua")
        if args.fleet:
            start = f"local ship_count, with_power = {args.fleet}, {str(args.power).lower()}\n"
            lua = Path(__file__).with_name("舰载动力压力测试.lua").read_text(encoding="utf-8")
            (tester / "control.lua").write_text(start + lua, encoding="utf-8")
            (tester / "data-final-fixes.lua").write_text(
                'for _,kind in ipairs{"planet","space-connection","space-location"} do\n'
                '  for _,p in pairs(data.raw[kind] or {}) do p.asteroid_spawn_definitions=nil end\n'
                'end\n', encoding="utf-8")
            bench = ["--benchmark-runs", "2", "--benchmark-ticks", "4271", "--benchmark-verbose", "scriptUpdate"]
        else:
            shutil.copyfile(Path(__file__).with_suffix(".lua"), tester / "control.lua")
            bench = ["--benchmark-runs", "1", "--benchmark-ticks", "15000"]
        meta = {
            "name": tester.name, "version": "1.0.0", "title": "舰载动力与供电测试", "author": "工作台",
            "factorio_version": branch, "dependencies": [info["name"], "space-age"],
        }
        (tester / "info.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        names = ["base", *sorted(工作台.required_expansions(info)), info["name"], tester.name]
        if (data / "recycler/info.json").is_file():
            names.append("recycler")
        enabled = [{"name": name, "enabled": True} for name in names]
        (mods / "mod-list.json").write_text(json.dumps({"mods": enabled}), encoding="utf-8")

        save = work / "test.zip"
        cmd = [game, "--config", config, "--mod-directory", mods]
        for options in (["--create", save, "--map-gen-seed", "2052"], ["--benchmark", save, *bench]):
            proc = subprocess.run(cmd + options, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            text = proc.stdout.decode("utf-8", errors="replace")
            if proc.returncode:
                raise RuntimeError(f"Factorio 运行失败\n{text[-2400:]}")
        messages = [line.split("NCT: ", 1)[1] for line in text.splitlines() if "NCT: " in line]
        print("\n".join(messages))
        if args.fleet:
            if sum("船队通过" in line for line in messages) != 2:
                raise ValueError("未检测到两轮船队检查记录")
            timings(text)
        elif not all(any(check in msg for msg in messages) for check in ("往返通过", "供电通过")):
            raise ValueError("未检测到往返和供电验证记录，请检查测试模组是否已加载")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as exc:
        raise SystemExit(str(exc))
