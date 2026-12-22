# 异星工场 Mod 工作台

目标为 Windows 上的 Factorio 2.0 基础游戏。打包工具使用 Python 3 标准库。示例 Mod 提供中英文界面，可在游戏控制台输入 `/workbench-status` 查看当前加载的版本。

## 开发与试玩

在本目录打开 PowerShell，按需执行下列命令。

| 命令 | 用途 |
| --- | --- |
| `python workbench.py check` | 检查 Mod 元数据必填字段、内部名称和版本格式 |
| `python workbench.py build` | 将 mod 目录打成 Factorio 格式的 ZIP，校验后写入 dist |
| `python workbench.py smoke` | 重新打包，用本机游戏创建临时地图，再加载并运行 60 tick |
| `python workbench.py play` | 重新打包并打开游戏，进入地图后可使用示例命令 |

试玩和建图需要完整的 Factorio 2.0 游戏安装。工具查找 PATH、Steam 库和常见安装位置。也可以在当前 PowerShell 窗口指定实际路径后重试。

```powershell
$env:FACTORIO_EXE = 'E:\Games\Factorio\bin\x64\factorio.exe'
python workbench.py smoke
```

测试配置、日志、试玩存档和按版本区分的测试包保存在项目的 `.factorio/` 下。游戏启动失败时查看 `.factorio/factorio-current.log`。退出试玩后再开始下一轮建图或试玩。

## 修改示例

- 在 `mod/control.lua` 编写运行时命令和事件。修改后退出游戏并重新运行 play。
- 在 `mod/locale/zh-CN/` 和 `mod/locale/en/` 维护玩家可见文本。
- 新增物品、配方、科技等原型时，在 `mod/data.lua` 中用 `data:extend` 注册，或从该文件加载拆分的原型文件。
- 在 `mod/info.json` 设置内部名称、标题、作者、版本和依赖。修改内部名称时同步更新两份翻译中的 Mod 名称键与描述键。当前作者为模板占位名 Workbench。
- 构建产物为 `dist/<内部名称>_<版本>.zip`。手动安装时将 ZIP 复制到目标游戏的 mods 目录，在游戏内启用并重启。
