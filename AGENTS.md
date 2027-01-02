# AGENTS.md

本文件面向在本仓库工作的 AI 编程助手。开始修改前请先阅读本文件和 `README.md`。

## 语言约定

- 所有 AI 产物尽量使用简体中文：回复、文档、代码注释、提交信息、报错提示、脚本输出、Mod 元数据。除确有必要外不保留英文文案。
- 源码目录、工作台自有目录与脚本使用中文：`模组/画质修复`、`模组/环太平洋`、`模组/LK自定义模组系列`、`Moon超市/`、`归档/`、`发布/`、`.游戏状态/`、`工作台.py`。
- 仅以下内容保持英文（受 Factorio 或工具约束）：Mod 内部名称（`info.json` 的 `name`）、ZIP 产物名与包内路径、Factorio 固定文件名（`info.json`、`data.lua`、`data-final-fixes.lua`、`control.lua`、`locale/` 及语言代码目录）、命令名、代码标识符与 API、配置键、CLI 操作名、工具与平台识别的文件名（`AGENTS.md`、`CLAUDE.md`、`README.md`、`.gitignore`），以及 `locale/en/` 下面向英文界面的翻译。
- `info.json` 的 `title`、`description`、`author` 直接使用简体中文；`locale/zh-CN/` 与 `locale/en/` 两份翻译的键和 `__1__` 等占位符必须一一对应。

## 项目概览

- 目标平台：Windows 上的 Factorio 2.1（异星工场）Mod。
- `工作台.py`：Python 3 标准库实现的打包与试玩工具，不引入第三方依赖，支持 `模组/` 下的多个 Mod。
- `模组/`：Mod 源码根目录，子目录名可用中文。当前包含六个 Mod：
  - `模组/画质修复`：内部名称 `graphics-fix`，状态命令 `/graphics-fix-status`（预开发模板）。
  - `模组/环太平洋`：内部名称 `pacific-rim`，状态命令 `/pacific-rim-status`；在电磁工厂生产 GPT/CLAUDE/DEEPSEEK 机甲，经前线集结后自动进攻原版虫巢，设计见 `文档/环太平洋设计.md`。
  - `模组/燃料匣推进器`：内部名称 `NauvisCartridgeThruster`，显示名「母星补给 · 舰载动力与供电」。推进器和匣式发电机从本平台枢纽分别取用推进燃料匣与舰载电源匣。
  - `模组/LK自定义模组系列`：内部名称 `lk-custom-mod-series`，系列入口，本身不含原型，依赖下面两个 LK 子模组。
  - `模组/LK弹药喷火塔`：内部名称 `lk-flamethrower-ammo`，用机械臂装填火焰弹药。
  - `模组/LK资源分布自定义`：内部名称 `lk-resource-zero`，在启动设置中覆盖新地图/新地表的资源分布。
- `Moon超市/`：Moon Logic 信号超市 V3.4.0 的完整工程（Lua 源码、参数、手册、离线测试和校验文件），不是 Factorio Mod，不参与工作台打包。其离线测试需进入该目录运行 `python run_tests.py`，依赖 Lua 5.4 共享库。
- `归档/`：已停用但保留参考的 Mod 源码，不参与工作台的 `list`、`check`、`build`、`smoke`、`play` 扫描。当前存放 `LK数据属性自定义`（`lk-data-tweaks` 0.2.1）。
- 运行游戏时只启用 `base` 与选定的那一个 Mod；`quality`、`elevated-rails`、`space-age` 默认禁用，只有当 Mod 的 `info.json` 将其声明为必需依赖时才会启用（声明 `space-age` 会自动同时启用三者）。目标版本由 `info.json` 的 `factorio_version`（当前 `2.1`）决定，必须与本机 base 游戏主次版本一致。工作台不会自动装入 `模组/` 内的其他依赖 Mod，`模组/LK自定义模组系列` 单独 `smoke`/`play` 时会因缺少两个 LK 子模组失败；试玩子模组或把三个 ZIP 一起安装即可。
- `模组/环太平洋` 和 `模组/燃料匣推进器` 依赖太空 DLC（`space-age`），没有该 DLC 无法启用；`模组/画质修复` 仍只依赖 `base`。

## 常用命令

在仓库根目录的 PowerShell 中执行。`[mod]` 可填中文目录名或内部名称，省略时对全部 Mod 执行；`play` 必须指定 Mod。

| 命令 | 作用 | 需要游戏 |
| --- | --- | --- |
| `python 工作台.py list` | 列出 `模组/` 下的所有 Mod | 否 |
| `python 工作台.py check [mod]` | 校验 `info.json` 必填字段、内部名称格式（仅字母、数字、下划线、短横线）和版本格式 `x.y.z` | 否 |
| `python 工作台.py build [mod]` | 将 Mod 目录打包为 `发布/<name>_<version>.zip`，包内顶层目录为 `<name>_<version>/`，写入前做 CRC 校验 | 否 |
| `python 工作台.py smoke [mod]` | 重新打包，创建临时地图并运行 60 tick，结束后删除测试存档 | 是 |
| `python 工作台.py play <mod>` | 重新打包并启动游戏，进入地图后可手动试玩 | 是 |

- 找不到游戏时可指定可执行文件路径后重试：`$env:FACTORIO_EXE = 'E:\Games\Factorio\bin\x64\factorio.exe'`。
- 查找顺序：环境变量 `FACTORIO_EXE` → PATH → Steam 库（含 `libraryfolders.vdf` 与 `D:/SteamLibrary`）→ 默认安装目录。
- 测试配置、日志、试玩存档和按版本区分的测试包都在 `.游戏状态/` 下；启动失败时先看 `.游戏状态/factorio-current.log`。
- 退出试玩后再开始下一轮 `smoke` 或 `play`，避免两个游戏进程同时读写 `.游戏状态/`。
- `Moon超市/` 的离线测试：进入该目录运行 `python run_tests.py`（依赖 Lua 5.4 共享库），不要在工作台根目录直接运行。

## 目录说明

```
工作台.py               打包、校验与启动游戏的工具脚本
模组/                   Mod 源码根目录；每个子目录是一个 Mod，目录名可用中文
  画质修复/             内部名称 graphics-fix
    info.json           Mod 元数据（name 为 ASCII 内部名称）
    data.lua            数据阶段入口（注册新原型）
    data-final-fixes.lua 最终修正阶段入口（覆盖现有原型）
    control.lua         运行时脚本与事件
    locale/zh-CN/*.cfg  简体中文文本
    locale/en/*.cfg     英文文本
  环太平洋/             内部名称 pacific-rim（结构与 画质修复 相同）
  燃料匣推进器/          内部名称 NauvisCartridgeThruster
  LK自定义模组系列/      内部名称 lk-custom-mod-series（系列入口，依赖下面两个子模组）
  LK弹药喷火塔/          内部名称 lk-flamethrower-ammo
  LK资源分布自定义/      内部名称 lk-resource-zero
Moon超市/               Moon Logic 信号超市 V3.4.0（源码、参数、手册、离线测试；不参与打包）
归档/                   已停用 Mod 源码（不参与工作台扫描）
  LK数据属性自定义/      内部名称 lk-data-tweaks
发布/                   构建产物（已 gitignore）
.游戏状态/              运行状态、日志、测试存档（已 gitignore）
文档/                   设计与说明文档（不打包进 Mod）
工具/                   辅助脚本（如程序占位图生成脚本，不打包进 Mod）
```

- 不要把草稿、备份、临时文件放进 `模组/<目录名>/`，该目录下所有文件都会被原样打包发布。
- 新增物品、配方、科技等原型时，在 `模组/<目录名>/data.lua` 中用 `data:extend` 注册（或从该文件加载拆分的原型文件）；覆盖现有或其它 Mod 的原型（画质修复的主要手段）写在 `模组/<目录名>/data-final-fixes.lua`；`control.lua` 只放运行时逻辑。
- `info.json` 的 `name` 是 Factorio 内部名称，只能使用英文字母、数字、下划线和短横线，并决定 `发布/<name>_<version>.zip` 与包内顶层目录名；修改时要同步更新两份 locale 中 `[mod-name]`、`[mod-description]` 的键以及 `README.md`、`AGENTS.md` 中的相关描述。
- 源码目录名可自由使用中文或重命名，不影响打包结果，但需同步更新 `README.md` 与 `AGENTS.md` 的 Mod 列表。
- 新增 Mod 时，新建 `模组/<目录名>/`，复制现有模板的 `info.json`、`data.lua`、`data-final-fixes.lua`、`control.lua` 和两份 locale 文件，按需修改内部名称、标题、描述与状态命令，并同步更新 `README.md` 与 `AGENTS.md` 的 Mod 列表。
- `发布/`、`.游戏状态/` 为生成目录，禁止手改，也不要提交到 Git。
- `Moon超市/` 保留原仓库内部结构与 `SHA256SUMS.txt`，不要为了工作台打包移动或改名其中的文件；修改后在该目录运行离线测试，并同步更新校验和。
- LK 系列入口模组只用 `info.json` 的 `dependencies` 聚合子模组，修改子模组时同步更新入口依赖与版本号。停用模组移入 `归档/`，不要留在 `模组/`。

## 编码约定

- Lua 按 Factorio 2.1 API 编写，避免使用旧版本的废弃接口。
- `commands.add_command` 必须在 `control.lua` 顶层调用，不能放进事件回调；命令名使用小写字母和连字符，并以 Mod 内部名称为前缀（如 `pacific-rim-status`）。
- 玩家可见文本一律使用本地化键（如 `pacific-rim.status`），不要在 Lua 中硬编码字符串。
- 修改 `control.lua` 不会作用于已有存档中的脚本状态，验证改动请用 `smoke` 或 `play` 新建地图。
- 文件使用 UTF-8 编码（无 BOM）。Python 代码保持标准库实现，命令行输出与异常信息使用简体中文。
- 发布前更新 `info.json` 的 `version`（`x.y.z`），构建产物随之变为 `发布/<name>_<version>.zip`。

## 修改后的验证

1. 运行 `python 工作台.py check`。
2. 运行 `python 工作台.py build`，确认 `发布/` 下生成的 ZIP 包含预期文件。
3. 本机装有 Factorio 2.1 时运行 `python 工作台.py smoke <mod>`；失败时结合终端输出与 `.游戏状态/factorio-current.log` 排查。
4. 涉及玩家可见文本或命令时，确认 `zh-CN` 与 `en` 两份 locale 已同步，`README.md` 已更新。
5. 改动 `Moon超市/` 时，在该目录运行 `python run_tests.py`，并核对/更新 `SHA256SUMS.txt`。

## Git 约定

- 提交信息使用简体中文，除非用户另有要求。
- 未经用户明确要求不要执行 `git commit` 或 `git push`。
