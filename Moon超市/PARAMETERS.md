# V3参数调整说明

所有用户可调参数集中在主控和四种子组代码开头的 `local C = {...}`。从 V3.3.0 升级时保存同一主控下各个子组的 V3.4.0 代码。新版本自动重建状态，不需要操作任何信号。

## 主Moon

| 参数 | 默认 | 用途 |
|---|---|---|
| POLL_TICKS | 60 | 每秒检查；可改120降低频率，响应更慢 |
| START_RATIO | 0.50 | 低于目标此比例启动；1=任何缺口就补，0=不启动新补货 |
| REQUIRE_ENABLE | true | 要求目标绿E>0 |
| REQUIRE_STOCK_VALID | true | 要求库存红H>0；不想接H可改false |
| ENABLE_SIGNAL | @signal-E | 启用输入信号 |
| RESET_SIGNAL | @signal-R | 复位输入信号 |
| STOCK_VALID_SIGNAL | @signal-H | 库存线路标记 |
| MAX_TARGET_ITEMS | 200 | 超过允许品种数就停机 |
| MAX_TARGET_COUNT | 10000000 | 单物品目标上限 |
| STATE_VERSION | 300 | 状态结构版本，普通调参无需改 |

## 子组：设备与输入

| 参数 | 默认 | 用途 |
|---|---|---|
| GROUP_NAME | 普通组1 | 状态显示名；改名会清本组状态 |
| FORCE_NAME | player | 阵营内部名 |
| SURFACE_NAME | nauvis | 表面内部名 |
| MACHINE_NAME | 普通、润滑油组 assembling-machine-3，铸造厂 foundry，电磁工厂 electromagnetic-plant | 用于识别本组设备、检查工艺和决定优先级 |
| MACHINE_PRIORITIES | 组装机 0，铸造厂、电磁工厂、低温工厂和生物室 100 | 数字越大优先级越高。同级可并行，只有正优先级组对外声明 |
| SPECIALTY_PRIORITY | 100 | 未列入上表且原型自带正生产力时的优先级。插件不影响等级 |
| ROUTE_TTL_POLLS | 3 | 高级组最后一次声明超过多少个本组轮询周期后失效，至少 2 个周期。与等料、机器人配送、首件等待无关 |
| MACHINE_QUALITY | normal | 估算基础速度用，不改变产物品质 |
| POLL_TICKS | 60 | 每秒执行 |
| BLACKLIST_NONZERO | true | 正负非零都拉黑；false仅正数拉黑 |
| LOCAL_STOP_SIGNAL | @signal-S | 组输入绿线暂停信号 |
| LOCAL_RESET_SIGNAL | @signal-R | 组输入绿线复位信号 |
| MASTER_TIMEOUT_SECONDS | 10 | 主心跳停更多久后停机；应大于主检查间隔加传播余量 |

分工按同一主输入红线电路、阵营和表面匹配，使用每组自己公布的优先级。只要高级组仍在线且允许这张工艺，就不会因暂时缺料、运力紧张或已有任务而把单转给低级组。没有高级组时，普通组自行选单。

## 子组：切换与跳过

| 参数 | 默认 | 用途 |
|---|---|---|
| DRAIN_SECONDS | 2 | 新订单清请求、停料等待。读到主电路编号时至少保留两个轮询周期复核分工，包括同名配方重启 |
| MIN_RUN_SECONDS | 10 | 时间片轮换下限。未确认本组首件时禁止自动轮换 |
| STARTUP_GRACE_SECONDS | 30 | 运力或设备恢复后的交接保护，也用于计算何时收缩备料 |
| SHORTAGE_GRACE_SECONDS | 15 | 备料断供、已出货后断料或断油的确认期。已出货后至少保护一轮理论制作时间 |
| STALL_SECONDS | 30 | 停滞后收缩到一套请求的观察窗口，不会解锁首件或撤单 |
| SLOW_RECIPE_FACTOR | 3 | 慢配方的观察窗口至少覆盖几次理论制作 |
| COOLDOWN_SECONDS | 60 | 无法备齐或出货后缺油并实际让位的目标暂时避开多久 |
| MAX_RUN_SECONDS | 180 | 正常出货时间片。达到后仅在本组完工且运力可用时换单。设 0 关闭 |
| PEER_LIMIT | 128 | 只限制复核同物流网、同版本、尚未过期的首批请求所查的记录数。高级组分工另行判断 |
| ACTIVE_SAMPLE_SECONDS | 5 | 正常完工后隔几秒再读设备。临近轮换、缺料、未出首件等情况仍按轮询周期读取 |
| WIRE_LIMIT | 128 | 每种颜色检查的连接点上限，含 Moon 自身及内部连接。超限忽略该线设备反馈。高级组必须识别到请求箱及对应机器才能接单 |
| SPREAD_GROUPS | true | 首次从 uid 对应的位置开始轮询，减少多组同步抢料。false 从排序首项开始 |
| SELECTION_MODE | round_robin | 轮流挑；largest_deficit优先最大件数缺口，并非按价值或比例 |

机器人排队、派送和等待首件无强制换单时间上限。旧版的 DELIVERY_SECONDS、PICKUP_SECONDS 和 MAX_RETRY_FACTOR 已移除。没有本组完工证据时，不使用公共缺口下降解锁轮换。目标取消、补足、停机和拉黑仍优先。

## 子组：请求缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| REQUEST_BOXES | 1 | 优先自动计数。读不到现有请求箱时使用这个备用值。需求向上取整，原料向下取整，每箱都够一套才接新单 |
| NORMAL_ROUNDS | 3 | 多箱组每箱少于这个轮数时降低选单优先级，并先预备一套 |
| PLENTY_ROUNDS | 10 | 每箱达到此轮数时优先选单 |
| MAX_SUPPLY_SKIPS | 3 | 可做订单实际被跳过的次数上限，达到时提高优先级 |
| PRIME_SECONDS | 5 | 只有无法识别请求箱且多箱低储备时使用。可读取箱子时始终等同箱实物齐套，不受此值影响 |
| REQUEST_MODE | seconds | 按秒备料；crafts按固定次数备料 |
| BUFFER_SECONDS | 10 | 约覆盖多少秒理论产能 |
| FIXED_CRAFTS | 20 | crafts模式的固定备料轮数 |
| SPEED_MULTIPLIER | 1.0 | 实际速度除以该品质基础速度；插件/塔加速请估计填写 |
| MIN_REQUEST_CRAFTS | 5 | 产能缓存下限；余量、库存或单项限额不足时可降到一轮 |
| MAX_REQUEST_CRAFTS | 200 | 缓存最多几轮，可自行调大 |
| MAX_REQUEST_PER_ITEM | 2000 | 每种原料请求上限，但至少满足一轮配方；总物品仍需放得进箱子 |

想简单固定备50轮：REQUEST_MODE="crafts"，FIXED_CRAFTS=50。想按15秒产能备料：保持seconds，BUFFER_SECONDS=15。

同一组各箱收到相同数量。脚本会按从红线上识别到的请求箱数分摊，不会主动改箱子或接线。对于需要大量原料的配方，注意物品堆叠大小与箱子容量。

## 子组：配方兼容与缓存

| 参数 | 默认 | 用途 |
|---|---|---|
| FLUID_INPUTS | 普通、铸造厂、电磁工厂组 {}，润滑油组 {["lubricant"]=true} | 真正接好的输入流体名称->true |
| FLUID_OUTPUTS | {} | 真正接好的输出流体名称->true |
| FLUID_RECIPE_ALLOWLIST | {} | 空表按流体名称筛选；非空时额外限制流体配方 |
| RECIPE_OVERRIDES | {} | 目标物品内部名->指定配方内部名，只影响该目标 |
| RECIPE_BLOCKLIST | {} | 不允许使用的配方内部名->true |
| ALLOW_ALTERNATE_SEARCH | false | 默认不扫描全配方；开启后同名配方不适用时查替代配方并缓存 |
| ALLOW_MULTI_PRODUCT | false | 是否允许多产物配方；开启后自行处理副产物 |
| CACHE_SECONDS | 60 | 配方缓存秒数，至少覆盖扫描一轮的时间；R立即清缓存 |
| MAX_CHECKED_TARGETS | 200 | 子组接受目标品种数上限 |
| MAX_NEW_LOOKUPS_PER_POLL | 4 | 每轮最多新查几种配方；品种多时分轮处理 |
| STATE_VERSION | 340 | 升级时自动重建任务、设备快照与计时，避免沿用旧逻辑状态 |

`RECIPE_OVERRIDES`例如 `{["某物品内部名"]="某配方内部名"}`，不写#或~。黑名单是物品级；配方黑名单是工艺级，不要混淆。

## 默认行为

正常首单按约 10 秒产能请求。低储备多箱或发单前确认机器人全忙时先领一套。备料阶段保持旧配方且 A 为零，确认至少有一箱实际齐料后才切换并启用。等待运力不触发轮换。普通生产时间片从真正开机时开始计算。所有计时使用游戏 tick。
