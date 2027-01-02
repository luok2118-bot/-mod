-- V3.0.1：目标库存广播器。整段粘贴到主 Moon，不加 /c。
-- 输入红：机器人指令平台库存；输入绿：目标常量。
-- 输出红：成品正缺口、可用原料负数 + E/R/T/V/N 协议信号。没有递归，没有组间派工。

-- ==================== 可调整参数 ====================
local C = {
    POLL_TICKS = 60,              -- 检查间隔，60 tick约1游戏秒
    START_RATIO = 0.50,           -- 库存严格低于目标的此比例才启动；启动后补到目标
    REQUIRE_ENABLE = true,       -- true：目标绿线必须有E>0；false：默认运行
    REQUIRE_STOCK_VALID = true,  -- true：库存红线必须有H>0，H只证明标记存在，不能判断平台读数是否正确
    ENABLE_SIGNAL = "@signal-E",
    RESET_SIGNAL = "@signal-R",  -- 目标绿线R>0：复位并广播停机；撤销后重新规划
    STOCK_VALID_SIGNAL = "@signal-H",
    MAX_TARGET_ITEMS = 200,      -- 最多处理的目标品种，超限停机而非静默丢目标
    MAX_TARGET_COUNT = 10000000, -- 单个目标上限，防止异常数值
    STATE_VERSION = 300,         -- 改状态结构时增加；普通调参不必改
}
-- ==================== 以下为程序 ====================
-- Moon 每次执行都会重置 delay。先设轮询间隔，故障返回时也不会每 tick 重试。
-- 升级时丢弃旧锁存，防止旧目标在新广播协议下继续补货。
delay = math.max(1, math.floor(C.POLL_TICKS))
if var.schema ~= C.STATE_VERSION then
    var={schema=C.STATE_VERSION, active={}, status="初始化"}
end

local p=_api and _api.prototypes
local resetting=green[C.RESET_SIGNAL]>0
local enabled=(not C.REQUIRE_ENABLE or green[C.ENABLE_SIGNAL]>0)
-- 两条线各先按类型读取一次，促使 Moon 刷新本 tick 的原始信号表。
local stock_ok=red[C.STOCK_VALID_SIGNAL]>0 or not C.REQUIRE_STOCK_VALID
-- 每轮重建整份输出，撤销的目标/耗尽的库存自然消失。T 避开 0，断线时子组能立即识别。
local result={
    ["red/@signal-V"]=3,
    ["red/@signal-T"]=game.tick % 2000000000 + 1,
}
-- 停机仍发版本和心跳，子组可以区分正常暂停与主控失联；R 还会要求子组清缓存。
if not p or not p.item or resetting or not enabled or not stock_ok then
    var.active={}
    if not p or not p.item then var.status="缺少_api.prototypes接口"
    elseif resetting then var.status="复位停机"
    elseif not enabled then var.status="E未启用"
    else var.status="库存线H缺失" end
    result["red/@signal-E"]=0
    result["red/@signal-R"]=resetting and 1 or 0
    out=result
    return
end

-- Moon 0.1.12 的 pairs(输入线) 会先缩写整条线，物品与配方重名时可能在过滤前报错。
-- next 仅检查代理自身的缓存字段。原始键保留 #/~/@，只读本 tick 数据，不将代理保存到 var。
local registry=_api.global and _api.global.signals
local inputs={}
var.skipped_targets={}
for index,wire in ipairs({green,red}) do
    local cache,stamp
    if registry then
        for field,value in next,wire do
            if field=="_cache" then cache=value end
            if field=="_cache_tick" then stamp=value end
        end
    end
    if stamp==game.tick and type(cache)=="table" then
        inputs[index]=cache
    else
        -- 其他构建不一定公开缓存。只在能完整枚举时继续，避免把读取失败误判为空库存。
        local ok,iter,state,first=pcall(pairs,wire)
        if not ok then
            var.status=(index==1 and "目标绿线" or "库存红线").."信号解析失败"
            result["red/@signal-E"]=0
            out=result
            return
        end
        local snapshot={}
        for key,value in iter,state,first do snapshot[key]=value end
        inputs[index]=snapshot
    end
end

local targets={}
local keys={}
for signal,value in pairs(inputs[1]) do
    -- 同一物品可能带 normal/ 或 # 前缀，统一成 #内部名，避免重复计数。
    local key=signal
    if string.sub(key,1,7)=="normal/" then key=string.sub(key,8) end
    local name=nil
    if string.sub(key,1,1)=="#" then name=string.sub(key,2)
    elseif not string.match(key,"/") then name=key end
    if name and p.item[name] and value>0 then
        local canonical="#"..name
        -- 隐藏物品可能只有同名配方登记。不能按物品读取或广播，也不能改发配方信号。
        if registry and not registry[canonical] then
            var.skipped_targets[canonical]="Moon 未登记该物品信号"
        else
            if not targets[canonical] then keys[#keys+1]=canonical end
            targets[canonical]=math.min(C.MAX_TARGET_COUNT,math.floor(value))
        end
    end
end
-- 超限整批停机。按遍历顺序截断可能让不同组看到不同的任务集合。
if #keys>C.MAX_TARGET_ITEMS then
    var.active={}
    var.status="目标品种超过MAX_TARGET_ITEMS，已停机"
    result["red/@signal-E"]=0
    out=result
    return
end
-- 每轮仅继承仍存在的目标。目标删除后再加回时按启动阈值重新判断。
local active={}
local active_count=0
local ratio=math.max(0,math.min(1,C.START_RATIO))
for _,key in ipairs(keys) do
    local target=targets[key]
    -- 负库存可能来自物流预订，按零计算，避免把预订量重复加入缺口。
    local stock=math.max(0,red[key])
    local running=var.active[key]==true
    -- 严格低于阈值才启动，一旦启动就补满。这样阈值附近小幅波动不会反复切配方。
    if stock>=target then running=false
    elseif not running and stock<target*ratio then running=true end
    if running then
        active[key]=true
        result["red/"..key]=target-stock
        active_count=active_count+1
    end
end
-- 物品信号不能同时表示缺口和库存。补库期间保护该物品，补足后才允许下游领取。
-- 仅有需求时扫描一次库存，供所有组共享。负库存、其他品质、流体都不参与备料。
if active_count>0 then
    for signal,count in pairs(inputs[2]) do
        if count>0 then
            local key=signal
            if string.sub(key,1,7)=="normal/" then key=string.sub(key,8) end
            if string.sub(key,1,1)~="#" then key="#"..key end
            -- 只认普通物品原型，跳过其他品质前缀和虚拟信号；数量限制在有符号信号范围。
            if not active[key] and (not registry or registry[key]) and p.item[string.sub(key,2)] then
                result["red/"..key]=-math.min(2147483647,math.floor(count))
            end
        end
    end
end
-- N 只计缺口品种。稳定生产时子组凭 N 和本配方几个输入即可决定是否需要重选。
result["red/@signal-N"]=active_count
var.active=active
var.status="运行：目标"..tostring(#keys).."项，待补"..tostring(active_count).."项"
if next(var.skipped_targets) then var.status=var.status.."，有未登记物品，见 skipped_targets" end
result["red/@signal-E"]=1
result["red/@signal-R"]=0
out=result
