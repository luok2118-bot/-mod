"""从同一份舰载动力与供电源码生成 2.1 和 2.0 安装包。"""
import configparser
import json
from pathlib import Path
import re
import runpy
import shutil
import struct
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "模组" / "燃料匣推进器"


def translation_keys(language):
    path = SOURCE / "locale" / language / "nct.cfg"
    config = configparser.ConfigParser(interpolation=None)
    config.optionxform = str
    with path.open(encoding="utf-8") as file:
        config.read_file(file)
    keys = {}
    for section in config.sections():
        for name, value in config[section].items():
            key = f"{section}.{name}"
            if not value.strip() or "\ufffd" in value:
                raise ValueError(f"{path} 中的 {key} 为空或包含乱码")
            keys[key] = sorted(re.findall(r"__(\d+)__", value))
    return keys


def check_graphics():
    # 无界面游戏不会渲染贴图，单独核对 Lua 切片要求的图集尺寸。
    sizes = {
        "thumbnail.png": (256, 256),
        "graphics/entity/cabinet.png": (200, 212),
        "graphics/entity/shadow.png": (228, 152),
        "graphics/entity/rotor.png": (80 * 8, 80 * 8),
        "graphics/entity/indicator.png": (88, 32 * 4),
        "graphics/entity/full.png": (88, 32),
    }
    for icon in ("cartridge", "thruster", "generator", "power-cell"):
        sizes[f"graphics/icons/{icon}.png"] = (128, 128)
    for tech in ("propulsion", "power"):
        sizes[f"graphics/technology/{tech}.png"] = (256, 256)
    for path, expected in sizes.items():
        with (SOURCE / path).open("rb") as file:
            header = file.read(24)
        if (len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n"
                or struct.unpack(">II", header[16:24]) != expected):
            raise ValueError(f"{path} 必须为 {expected[0]}×{expected[1]} 的 PNG")


def build_packages():
    check_graphics()
    chinese = translation_keys("zh-CN")
    english = translation_keys("en")
    for key in sorted(chinese.keys() | english.keys()):
        if chinese.get(key) != english.get(key):
            raise ValueError(f"中英文翻译缺少对应项或占位符不一致，检查 {key}")

    workbench = runpy.run_path(str(ROOT / "工作台.py"))
    metadata, build = workbench["metadata"], workbench["build"]
    info = metadata(SOURCE)
    current = build(SOURCE, info)

    # 仅在临时目录改写兼容包的版本和依赖，两版共用 Lua 实现。
    with tempfile.TemporaryDirectory() as temp:
        legacy = shutil.copytree(SOURCE, Path(temp) / SOURCE.name)
        info.update(
            version="2.0." + info["version"].split(".")[-1],
            factorio_version="2.0",
            dependencies=["base >= 2.0.25", "space-age >= 2.0.25"],
        )
        (legacy / "info.json").write_text(
            json.dumps(info, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        compatible = build(legacy, metadata(legacy))
    return {"2.1": current, "2.0": compatible}


if __name__ == "__main__":
    build_packages()
