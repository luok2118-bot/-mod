"""在隔离的临时存档中验证燃料匣推进器安装包。"""
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from 燃料匣推进器打包 import ROOT, SOURCE, build_packages

sys.path.insert(0, str(ROOT))
import 工作台


def main():
    game = 工作台.executable()
    data = game.parents[2] / "data"
    version = json.loads((data / "base/info.json").read_text(encoding="utf-8"))["version"]
    branch = version.rsplit(".", 1)[0]
    package = build_packages().get(branch)
    if not package:
        raise ValueError(f"没有与 Factorio {version} 匹配的安装包")
    print(f"使用 Factorio {version} 测试 {package.name}", flush=True)
    info = 工作台.metadata(SOURCE)
    工作台.STATE.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="nct-", dir=工作台.STATE) as temp:
        work = Path(temp)
        config = work / "config.ini"
        config.write_text(f"[path]\nread-data={data.as_posix()}\nwrite-data={work.as_posix()}\n", encoding="utf-8")
        mods = work / "mods"
        # 将测试脚本作为独立模组加载，确保实际运行的是未经修改的 ZIP。
        tester = mods / "nct-check"
        tester.mkdir(parents=True)
        shutil.copyfile(package, mods / package.name)
        shutil.copyfile(Path(__file__).with_suffix(".lua"), tester / "control.lua")
        meta = {
            "name": tester.name, "version": "1.0.0", "title": "燃料匣推进器测试", "author": "工作台",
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
        for options in (["--create", save, "--map-gen-seed", "2052"],
                        ["--benchmark", save, "--benchmark-runs", "1", "--benchmark-ticks", "15000"]):
            proc = subprocess.run(cmd + options, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            log = work / "factorio-current.log"
            text = log.read_text(encoding="utf-8", errors="replace") if log.is_file() else proc.stdout.decode("utf-8", errors="replace")
            if proc.returncode:
                raise RuntimeError(f"Factorio 运行失败\n{text[-2400:]}")
        messages = [line.split("NCT: ", 1)[1] for line in text.splitlines() if "NCT: " in line]
        print("\n".join(messages))
        if not any("往返通过" in msg for msg in messages):
            raise ValueError("未检测到成功返航的记录，请检查测试模组是否已加载")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as exc:
        raise SystemExit(str(exc))
