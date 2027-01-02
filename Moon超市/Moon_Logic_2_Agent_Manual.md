# Moon Logic 2：Agent 电路编程手册

目标：把本文件交给 Agent，再给需求，即可生成可粘贴到运算器的代码。优先读第 1 节；其他章节按需检索，不必每次全文加载。

适用：Factorio 2.1、模组 `Moon_Logic_2`，门户发布版 0.1.12；核查日期 2026-10-24。接口依据官方说明、FAQ 和仓库中标记 0.1.12 的源码。未在 Factorio 游戏内实测；文中模板经过独立 Lua 环境的逻辑验证，不等于游戏兼容性验证。安装包与说明不一致时，以安装包源码及游戏内 Quick Reference 为准。

## 1. Agent 必读：最小工作协议

你是 Moon Logic 2 电路程序员。用户要代码控制电路，不是控制台命令，不是开发完整模组。默认单人、Factorio 2.1、Moon Logic 2 0.1.12。

### 核心接口

| 接口 | 规则 |
|---|---|
| `red["iron-plate"]` / `green[...]` | 只读输入；有效但缺失的信号返回数字 0；无效或歧义名称可报错 |
| `out["signal-A"] = n` | 向两种颜色的输出线发送信号；输出跨执行保留 |
| `out["red/signal-A"] = n` | 仅红线；`green/` 同理；同色专用值覆盖通用值 |
| `out = {}` | 清除全部程序输出；不是清除输入，也不清除 `var` |
| `var.x` | 当前运算器的持久数据；首次通常为 nil；只保存可序列化数据 |
| `local x` | 本次执行的临时变量；下次重新创建 |
| `delay = 60` | 本次结束后等待 60 tick 再运行；每次执行前重置为 1，必须每次设置 |
| `irq = "signal-R"` | 非零输入触发提前运行；每次执行前重置，需重新设置；不是上升沿触发 |
| `irq_min_interval` | 限制 IRQ 触发频率；不替代普通 `delay`；需要时明确赋值 |
| `game.tick` | 游戏 tick；正常速度 60 tick = 1 游戏秒 |

### 必须遵守

1. 输出可直接粘贴的 Lua 代码，不加 `/c`。不使用 LuaComb++ 的 `get`、`g.set`、`self` 等接口。
2. 默认只用文档化沙箱，不用 `_api`、`game.player`、文件、网络、`require`、事件注册。
3. 按作者限制，不生成自定义函数，不保存函数/协程/游戏对象。用顶层局部变量、循环和数据表组织代码。这个限制是兼容性约束，不是 Lua 语言本身的限制。
4. Lua 的 **0 也是真值**！检测信号必须写 `~= 0`、`> 0` 或阈值比较，不能写 `if red["signal-A"] then`。
5. 用 `red["iron-plate"]` 方括号访问带连字符名称；中文显示名称不能直接当内部 ID。
6. 所有执行路径都设置合适的 `delay`。库存类可先取 30/60 tick；单 tick 脉冲采样取 1；不要为了等时间写忙循环。
7. 明确输出所有权：本程序独占全部输出时，先计算 `local result = {}`，成功后 `out = result`；需要保持的状态存进 `var`。不要无意保留旧输出。
8. 红绿输入是否相加由需求决定；两条线若重复携带同一库存，直接相加会双计。输入端、输出端分开接线，除非有意设计反馈。
9. 状态用 `var` 初始化，布尔值用 `if var.x == nil then ... end`；不要每次无条件重置。代码更新后旧状态可能仍在，必要时使用状态版本号。
10. 不承诺出错/断电自动归零；关键设备设计单独的有效信号或心跳检测。没有实测就说明“逻辑验证，待游戏验证”。

### 最少需求与交付格式

需要明确：输入信号与线色、输出信号与连接设备、阈值含等号规则、状态/复位、响应时间、品质范围。已有上下文足够就直接写；只对会改变结果的缺口提问。

每次交付：①信号与接线表；②一份完整代码；③执行间隔与状态复位方式；④3–6 个输入→预期输出测试，包含边界、首次运行、复位、断线/零值。不要重复本手册。

## 2. 安装、接线、应用

1. 游戏模组管理器搜索 **Moon Logic 2**，核对作者 Chilla55、内部名 `Moon_Logic_2`，安装匹配 2.1 的版本并启用。
2. 研究相应 Moon Logic 科技，制作并放置 Moon Logic Combinator（实体内部名 `mlc`），接通电力。源码配方为算术运算器×1、判断运算器×1、高级电路×5；其他模组可能修改配方。
3. 传感设备接**输入端**，受控设备接**输出端**。红、绿是两个独立输入网络；同色输入/输出也不是自动连通的。
4. 在输入设备启用读库存/读内容等选项；在执行设备配置条件，例如 `signal-A > 0` 才启用。运算器只发送信号，不会替你设置设备。
5. 打开运算器，在右侧确认实际输入名称和值；可点击信号查看/复制名称。长代码在外部编辑器写好，再粘贴。
6. 点击 **Save** 或 **Save & Close** 应用。仅关闭窗口不等于保存。快捷键以游戏“设置→控制→模组”为准；文本框聚焦时部分快捷键无效，先按 Esc 或直接点按钮。
7. 用常量运算器模拟输入，检查输出，再接入实际生产。完成保存→退出/重载→检查状态的验证。

### 界面与复用

- Quick Reference：查看当前安装版接口。变量窗口可查看持久变量；暂停后方便复制文本，但编辑该显示文本不会修改程序状态。
- 变量按钮右键清空持久环境；Shift+右键清空输出。清变量与清输出是不同动作，操作前确认按钮提示。
- 数字预设槽：空槽左键保存，已有槽左键载入，右键删除；载入代码后仍需应用。预设可在运算器之间复用。
- 常规 Shift+右键复制设置、Shift+左键粘贴设置可以复用；源码会复制环境数据，**不要假定得到的是全新状态**。
- 蓝图主要保存代码，别依赖蓝图携带运行状态。官方保留了“重新选择内容”可能漏代码的旧问题说明，是否仍存在需在安装版验证；蓝图落地后检查代码和初始状态。

## 3. 输入、信号名称、品质

### 输入读取

```lua
local stock = red["iron-plate"]
local target = green["iron-plate"]
local enabled = green["signal-E"] > 0
```

输入只读；不要写 `red.x = ...`。`pairs(red)`、`pairs(green)` 可遍历信号；不要用 `ipairs`，也不要用 `next(red)` 代替代理表的信号迭代。键名可能缩写，也可能包含类型/品质前缀；不能假定每个键都是物品名称。

缺失有效信号返回 0，意味着无法只靠该信号区分“库存为零”和“线路断开”。关键输入另设有效标记，并根据标记决定故障时停机或报警。固定有效标记能检测部分断线，不能证明数据持续更新；后者需要变化心跳及超时检查。

### 类型前缀

| 信号类型 | 示例 |
|---|---|
| 物品 | `red["#iron-plate"]` |
| 流体 | `red["=water"]` |
| 虚拟 | `red["@signal-A"]` |
| 配方 | `red["~iron-plate"]`（由该版本实现支持，先核实游戏中的信号） |

名称唯一时可以省略类型前缀。有同名物品/流体/配方时，使用前缀消除歧义。不存在的 ID 与“存在但当前数量为零”不是一回事；前者可能报错。

### 品质：必须明确，不能默认全品质汇总

该实现使用品质名称前缀，例如 `rare/#iron-plate`；单色输出示例为 `red/rare/#iron-plate`。无品质前缀不要理解成“所有品质相加”；按普通品质信号使用，并在目标安装版做对照测试。

品质解析代码较复杂，仓库和门户可能不一致。需要品质控制时：从输入面板复制实际名称，分别注入普通/稀有同种物品，确认读取和输出不串品质，再批量部署。不要套用 LuaComb++ 的 `.quality`、`.count` 接口。自定义品质名称也不能凭中文显示名称推断。

## 4. 输出与生命周期

### 保留、清除、分色

```lua
out["signal-A"] = 1          -- 两种输出线
out["red/signal-A"] = 2      -- 红线覆盖为 2，绿线仍为 1
out["red/signal-A"] = nil    -- 去掉覆盖，红线回到通用值 1
out["signal-A"] = 0          -- 不再发送非零 A
```

输出支持数值；实现会把 true/false 转换成 1/0。建议显式给整数，范围控制在 `-2147483648..2147483647`，避免非整数、NaN、无穷大。计算中间结果超界后再输出会出问题。

推荐完整重建输出表，避免分支遗漏：

```lua
delay = 60
local result = {}
if red["iron-plate"] < 1000 then
    result["signal-A"] = 1
end
out = result
```

`out = result` 替换全部输出内容，因此此模式要求本脚本拥有该运算器所有输出。先算完再提交能避免计算途中改了一半输出，但不是数据库事务：`var` 的更改不会自动回滚，输出提交阶段也可能报错。

### 持久状态

```lua
if var.schema ~= 1 then
    var = {schema = 1, active = false, count = 0}
end
```

`var` 和普通脚本全局变量会保留；推荐统一把业务状态放进 `var`，配置与中间量用 `local`。保存/重载应保留合法数据；普通保存/重新应用代码不要假定会清空状态。修改数据结构时增加 `schema`。每个运算器的变量不是全局共享总线。

只存数字、字符串、布尔值和这些数据组成的简单表。不要保存函数、输入代理表引用、完整游戏对象或不断增长的历史。复制输入快照用 `for k,v in pairs(red) do snapshot[k]=v end`，不要依赖版本特定的代理自动转换。

### 函数限制的准确用法

作者明确“不支持自定义函数”，因此交付代码默认完全不写 `function`。源码可解释为什么全局函数会有风险：非 local 变量存进持久环境，函数不能随存档序列化。**这不等于所有临时 local function 必然失败**，但未获得当前安装版保存/重载测试前，不把它作为受支持接口。数学函数、字符串函数等已有内置函数可以正常调用。

## 5. 调度、计时与脉冲

- 默认每 tick 执行整个脚本一次，不是每 tick 只执行一行。脚本应每次尽快结束。
- `delay` 只设置下一次运行，执行前恢复默认 1。把它放在代码开头，避免早退分支遗漏。它不暂停当前脚本。
- `irq` 不是边沿：输入信号持续非零，可以不断唤醒。源码按红绿输入合计检查，反号信号可能互相抵消。`irq_min_interval` 是触发节流，不是“只触发一次”。
- 输入只在脚本执行时被业务代码采样；每 60 tick 执行一次可能漏掉持续 1 tick 的脉冲。重要脉冲改用每 tick 采样，或上游锁存后握手清除。
- **输出也会在等待期间保留。** 写入 A=1 后设 `delay=60`，通常得到持续约 60 tick 的电平，不是 1 tick 脉冲。
- 时间用 `game.tick` 差值；别假定每次执行间隔固定，IRQ、断电、编辑均会影响。UPS 不足时，游戏秒与现实秒不等长。

IRQ 示例（仅展示调度；每次仍需生成业务输出）：

```lua
delay = 600
irq = "signal-R"
irq_min_interval = 60
-- 普通轮询约每 10 游戏秒；R 非零时允许提前检查。
```

## 6. 可复用模板（互相独立，按需使用）

### A. 带回差的库存启停

红线铁板库存；绿线 R>0 强制复位停机；输出 A=1 表示供料。严格小于 1000 开、大于 5000 关，等号处保持。每 30 tick 检查；首次中间库存默认停机。

```lua
delay = 30
local LOW, HIGH = 1000, 5000
if var.schema ~= 1 then var = {schema = 1, active = false} end
local stock = red["iron-plate"]
if green["signal-R"] > 0 then
    var.active = false
elseif stock < LOW then
    var.active = true
elseif stock > HIGH then
    var.active = false
end
out = {["signal-A"] = var.active and 1 or 0}
```

### B. 多物料缺口清单

绿线=目标量，红线=当前量；输出各物品的正缺口。只遍历目标信号；虚拟信号/其他用途不要混入目标线。同名信号必须使用双方一致的标识。

```lua
delay = 60
local result = {}
for signal, target in pairs(green) do
    local deficit = math.floor(target - red[signal])
    if deficit > 0 then
        result[signal] = math.min(deficit, 2147483647)
    end
end
out = result
```

### C. 上升沿计数与单 tick 输出

红线 A>0 为高电平；绿线 R>0 复位，优先级最高。每 tick 采样；输出 C 为累计次数，P 为检测到上升沿时的 1 tick 脉冲。首次读到高电平算一次；要忽略首次高电平，应改成初始化时记录输入并跳过该次计数。

```lua
delay = 1
if var.schema ~= 1 then
    var = {schema = 1, prev = false, count = 0}
end
local high = red["signal-A"] > 0
local pulse = 0
if green["signal-R"] > 0 then
    var.count = 0
elseif high and not var.prev then
    var.count = math.min(var.count + 1, 2147483647)
    pulse = 1
end
var.prev = high
out = {["signal-C"] = var.count, ["signal-P"] = pulse}
```

### D. 固定容量滑动平均

每 60 tick 读取红线 X；最多保存 10 个样本，输出 M=floor(平均值)。开始阶段按已有样本平均；这是“采样值平均”，不是精确吞吐量统计。

```lua
delay = 60
local N = 10
if var.schema ~= 1 or var.capacity ~= N then
    var = {schema = 1, capacity = N, buf = {}, pos = 1, n = 0, sum = 0}
end
local sample = red["signal-X"]
local old = var.buf[var.pos] or 0
var.sum = var.sum - old + sample
var.buf[var.pos] = sample
var.pos = var.pos % N + 1
var.n = math.min(var.n + 1, N)
out = {["signal-M"] = math.floor(var.sum / var.n)}
```

### E. 三阶段状态机与超时报警

红线 S>0 启动，D>0 完成，绿线 R>0 复位。状态 0=等待、1=运行、2=故障；输出 A=运行、F=故障、T=状态。启动采用电平，完成后 S 若仍高会再次启动；需要单次任务就接上游脉冲/增加边沿状态。

```lua
delay = 6
local TIMEOUT = 30 * 60
if var.schema ~= 1 then
    var = {schema = 1, state = 0, started = 0}
end
if green["signal-R"] > 0 then
    var.state = 0
elseif var.state == 0 then
    if red["signal-S"] > 0 then
        var.state, var.started = 1, game.tick
    end
elseif var.state == 1 then
    if red["signal-D"] > 0 then
        var.state = 0
    elseif game.tick - var.started >= TIMEOUT then
        var.state = 2
    end
end
out = {
    ["signal-A"] = var.state == 1 and 1 or 0,
    ["signal-F"] = var.state == 2 and 1 or 0,
    ["signal-T"] = var.state
}
```

多个模板组合时统一初始化一次、统一计算输出、最后提交一次；不能直接拼接多个 `out = ...` 或多个互相覆盖的 `var.schema` 初始化块。

## 7. 可用内置库与高级能力边界

核查的沙箱提供：`pairs, ipairs, next, pcall, tonumber, tostring, type, assert, error, select`；`math`、`string`、`table`、`bit32` 的部分函数；`serpent.line/block`；`game.tick/log/print/print_color`。**不是完整 Lua 标准库或完整 Factorio API。**

常用已核实项：`math.floor/ceil/min/max/abs/sqrt`，`string.format/match/gmatch/gsub/sub`，`table.insert/remove/sort/concat/pack/unpack`，`bit32.band/bor/bxor/bnot/lshift/rshift`。不要默认有 `table.deepcopy`、`os`、`io`、`load`、`require`、`coroutine`；按 Lua 5.2 风格使用 `bit32`，不要直接用 Lua 5.3 的位运算语法。

- `uid`：该运算器唯一编号，可在窗口标题看到。
- `debug = true`：请求下一次执行的详细日志；执行前会重置，不是无限打印开关。调试后删除，避免日志膨胀。
- `game.print(...)`：向游戏聊天/控制台输出；`game.log(...)` 写日志；限制频率。聊天 AI 不会自动收到这些内容。
- `ota_update_from_uid = 123`：执行结束后从指定参考运算器复制代码，随后清空该请求；旧变量与输出保留。升级逻辑必须兼容旧状态，注意批量更新范围。
- `_api`：内部逃逸接口，能接触更多游戏 API；不属于本手册默认支持范围。普通电路任务禁用，避免扩大存档与兼容风险。

## 8. 性能、故障与验证

### 性能策略

总开销由运算器数量、运行频率、每次计算量、信号规模和界面刷新决定，不能用一个固定数量保证不卡。

- 单纯阈值、加减法优先原版；复杂状态管理用脚本。一个脚本替代多个原版运算器不保证更快。
- 不必实时的任务降低频率；将大计算分批，保留进度，每次执行有明确上限。严禁无界循环或无限增长的表。
- 固定目标清单优先直接读取，不在每 tick 排序/遍历整个库存。相同输入一次读入 local 后复用；统计用固定容量环形缓冲。
- 很多运算器同时醒来可造成尖峰；大型部署按组错开执行。即使用 delay，模组仍有逐 tick 管理开销，不能视为零成本。
- 打开大量输入的 GUI 会卡时，提高 `GUI Signals Update Interval`（如 17/31 tick，按需要选择）；关闭不需看的变量窗口。编辑卡可关闭 `Enable Code Editing History`。

### 故障语义

语法错误在应用时报告；运行错误会报警并定位代码，`mlc-error` 为内部错误信号，不作为普通业务信号使用。错误不保证回滚状态或自动撤销全部输出。源码断电分支会暂缓执行，没有主动清空程序输出；**不要把失电等同于输出归零**，在目标安装版测试。

失效停机应由受控设备侧验证：业务允许信号与独立的有效/心跳检测同时通过才运行。超时检测必须依赖仍在运行的独立逻辑，不能让已停机的脚本自己证明它还活着。

### 最小测试矩阵

| 场景 | 检查 |
|---|---|
| 首次执行/无输入 | 初始化、默认输出、无除零 |
| 阈值下方/等于/上方 | `<` 与 `<=` 是否符合要求 |
| 状态往返/复位保持高电平 | 锁存是否正确、是否意外重启 |
| 脉冲持续 1 tick / 持续高 | 是否漏采、是否重复计数、输出脉宽 |
| 缺线/断电/恢复 | 是否出现旧输出保持、是否按需求故障停机 |
| 保存并重载/重新应用代码 | 状态保留与迁移、无函数序列化错误 |
| 普通与其他品质混合 | 信号名称正确、不串品质、不重复计数 |
| 部署多份后 | UPS、模组耗时、复制状态是否符合预期 |

性能测量：F4 调试选项中的耗时统计（如 `show-time-usage`，以当前界面为准）看模组更新耗时；对比相同存档、相同负载和 GUI 状态。官方还提供 `/measured-command remote.call('mlc', 'run', UID, COUNT)`，把 UID 换成实际编号。**此调用会真实重复执行代码并修改状态，不是只读测试，也不模拟正常 tick/输出调度**；只在备份测试存档使用，小次数开始，可能影响成就规则。

常见排错：Unknown signal→核对内部 ID/前缀；输入写入错误→改写 var；输出范围错误→限幅/取整；一直开→检查旧输出与 0 真值；计数过快→检查电平重复触发；保存失败→查全局/表内函数与对象；降频后漏事件→提高采样或加锁存。

## 9. 可直接发给 Agent 的任务格式

```text
按附件 Moon Logic 2 手册写代码，目标 Factorio 2.1 / Moon_Logic_2 0.1.12。
需求：……
红线输入：内部信号 ID、含义、是否脉冲……
绿线输入：……
输出：信号、线色、设备条件……
阈值及等号规则：……
状态与复位：……
首次运行/断线/断电行为：……
响应时间和品质范围：……
交付：接线表 + 完整 Lua + 复位说明 + 边界测试。
缺失信息请优先合理假设并注明；会实质改变结果的再问。
```

上下文节省：首次提供本文件；后续只给需求、当前代码、接线和报错。若 Agent 能按章节读取文件，先只加载第 1 节，遇到品质、IRQ、状态机等需求再检索对应章节。会话切换后附上当前代码与信号表，别只说“照之前的”。

## 10. 来源与核查范围（仅需要追溯时读取）

- [官方模组页](https://mods.factorio.com/mod/Moon_Logic_2)：兼容性、函数/联机限制、示例、错误提示。
- [官方 FAQ](https://mods.factorio.com/mod/Moon_Logic_2/faq)：性能、编辑、蓝图、测量、内部 API。
- [下载列表](https://mods.factorio.com/mod/Moon_Logic_2/downloads) 与 [更新日志](https://mods.factorio.com/mod/Moon_Logic_2/changelog)：门户发布版本。
- [0.1.12 源码快照](https://github.com/chilla55/Moon-Logic-2/tree/b4a42c81cc4f542ef19ff12e0d1b2a503fa1209a)：核查 `control.lua`、`gui.lua`、`data.lua`、`info.json`。快照标记版本不能证明与门户 ZIP 字节完全相同；未下载门户 ZIP 对比。
- 仓库 master 的 `info.json` 标记 0.1.13，不能把开发分支版本号当成门户已发布版本。
- 本文件为独立编写的接口摘要与原创模板；5 个模板通过 Lua 5.3 模拟环境的 58 项断言，覆盖阈值回差、复位、缺失输入、限幅、边沿计数、环形缓冲和超时优先级。模板使用 Lua 5.2 兼容语法；模拟测试没有运行 Factorio，也未验证游戏 API、保存/重载或真实 UPS。旧 FAQ 中蓝图等历史问题按“需验证”处理，不声称全部仍存在。
