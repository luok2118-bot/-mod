-- 在仓库根目录执行 lua 工具/环太平洋压力测试.lua。使用真实 control.lua 和模拟引擎。
-- 只对操作数、正确性断言，不以机器耗时判定通过。
package.path = "模组/环太平洋/?.lua;" .. package.path
local events = {}
defines = {
  events = setmetatable({}, {__index = function(_, k) return k end}),
  command = {attack = 1, stop = 2, go_to_location = 3}, group_state = {attacking_target = 2, attacking_distraction = 3},
  distraction = {by_anything = 1, none = 0}, inventory = {chest = 1}, build_check_type = {script = 1},
}
commands = {add_command = function() end}
script = {
  on_event = function(k, fn) events[k] = fn end,
  on_init = function(fn) events.init = fn end,
  on_configuration_changed = function(fn) events.change = fn end,
}
local creates, writes, live, charts, scans, visits, orders
local function draw(t)
  live, creates = live + 1, creates + 1
  t.valid, t.color = true, t.color or t.tint or {a = 1}
  t.destroy = function() assert(t.valid) t.valid, live = false, live - 1 end
  return setmetatable({}, {__index = t, __newindex = function(_, k, v)
    writes, t[k] = writes + 1, v
  end})
end
rendering = {draw_light = draw, draw_sprite = draw, draw_animation = draw}
local force = {
  index = 1, technologies = {}, chart = function() charts = charts + 1 end,
  get_friend = function(other) return other.friend end,
  get_cease_fire = function(other) return other.truce end,
}
local nests, enemy = {}, {}
local surface = {valid = true, index = 1, darkness = 0}
local paths = 0
surface.request_path = function(request) paths = paths + 1 return paths end
surface.entity_prototype_collides = function() return false end
surface.find_entities_filtered = function(filter)
  if filter.name or filter.radius then return {} end
  scans = scans + 1
  return nests
end
local player = {surface = surface, position = {x = 0, y = 0}}
game = {forces = {force, enemy}, surfaces = {surface}, connected_players = {player}, tick = 0}
require("control")
local updated = events.on_post_entity_died ~= nil
local function tick()
  game.tick = game.tick + 1
  events.on_tick{tick = game.tick}
end
local function reset(n)
  storage = {}
  creates, writes, live, charts, scans, visits, orders = 0, 0, 0, 0, 0, 0, 0
  surface.darkness, nests = 0, {}
  game.tick = game.tick + 600 - game.tick % 600
  events.init()
  local squad
  for i = 1, n do
    local j = (i - 1) % 10
    local pos = {x = j % 5 * 1.5, y = math.floor((i - 1) / 10) * 64 + math.floor(j / 5) * 2}
    if j == 0 then
      local group = {valid = true, position = pos, force = force, surface = surface, state = 1}
      group.set_command = function(t) group.command = t end
      squad = {members = {}, group = group, blacklist = {}, retry_at = game.tick + 99999}
      storage.squads[i] = squad
    end
    local command = {set_command = function() orders = orders + 1 end}
    local model = j < 4 and "gpt" or j < 7 and "claude" or "deepseek"
    local entity = {prototype = {}, name = "pacific-rim-" .. model .. "-mech", position = pos, valid = true, force = force, surface = surface, unit_number = i,
      health = 100, max_health = 100, commandable = command}
    storage.robots[i] = {entity = entity, type = model,
      next_vision = game.tick + (i % 4) * 15, last_vision_tick = game.tick, state = "in_squad"}
    squad.members[i] = true
  end
  -- 直接从旧版小队记录恢复，覆盖版本升级时重建轮转表的路径。
  events.change()
  -- 升级会清除旧档中异常的等待时间。灯光基准需隔离索敌，索敌场景会自行解开。
  for _, team in pairs(storage.squads) do
    assert(team.retry_at <= game.tick)
    team.retry_at = game.tick + 99999
  end
  orders = 0
  assert(n == 0 or storage.reports[1].total.alive == n)
end

local function lighting(n)
  reset(n)
  for _ = 1, 60 do tick() end
  if updated then assert(orders == 0) end
  local day_orders = orders
  local peak = 0
  surface.darkness = 0.85
  for _ = 1, 60 do
    creates = 0
    tick()
    peak = math.max(peak, creates)
  end
  local night = live
  writes = 0
  for _ = 1, 60 do tick() end
  local idle = writes
  for _, robot in pairs(storage.robots) do robot.entity.health = 35 end
  for _ = 1, 60 do tick() end
  writes = 0
  for step = 1, 60 do
    if step % 15 == 0 then
      for i, robot in pairs(storage.robots) do robot.entity.health = 31 + (i + step / 15) % 8 end
    end
    tick()
  end
  print(("机甲 %d，待机每秒重发指令 %d 次，入夜单 tick 最多创建 %d 个，夜间灯光 %d 个，待机 / 持续受损每秒写入 %d / %d 次")
    :format(n, day_orders, peak, night, idle, writes))
  if updated then
    assert(peak <= math.ceil(n / 15) * 3 and night == 103 and idle < 400)
    assert(live == n + night and writes < 12 * n)
    local last = storage.robots[n]
    assert(not last.lights and last.damage_fx)
    game.connected_players[2] = {surface = surface, position = last.entity.position}
    for _ = 1, 15 do tick() end
    assert(last.lights and last.lights.pool and last.lights.pilot)
    game.connected_players[2] = {surface = surface, position = {x = 180, y = last.entity.position.y}}
    for _ = 1, 15 do tick() end
    assert(last.lights and not last.lights.pool and last.lights.beam)
    game.connected_players[2] = nil
    for _ = 1, 15 do tick() end
    assert(not last.lights)
    -- 所有机甲靠近玩家时也必须分批点灯，不能靠距离剔除来掩盖入夜峰值。
    for i, robot in pairs(storage.robots) do robot.entity.position = {x = i % 60, y = math.floor(i / 60)} end
    for _ = 1, 15 do
      creates = 0
      tick()
      assert(creates <= math.ceil(n / 15) * 3)
    end
    assert(live == n * 4)
    surface.darkness = 0
    for _, robot in pairs(storage.robots) do robot.entity.health = 100 end
    for _ = 1, 15 do tick() end
    assert(live == 0)
  end
end

local function clustered(n)
  reset(n)
  for i, robot in pairs(storage.robots) do
    robot.entity.position = {x = i % 60, y = math.floor(i / 60)}
  end
  surface.darkness = 0.85
  local peak = 0
  for _ = 1, 15 do
    creates = 0
    tick()
    peak = math.max(peak, creates)
  end
  assert(live == n * 3)
  if updated then assert(peak == math.ceil(n / 15) * 3) end
  print(("近景集中 %d 台，单 tick 新增灯光峰值 %d，全部点亮后保留 %d 个"):format(n, peak, live))
end

local function distant(n, count)
  reset(n)
  for i = 1, count do
    local point = {x = 500 + i * 5, y = 0}
    nests[i] = setmetatable({type = "unit-spawner", unit_number = i + 100000, force = enemy, health = 100, position = point},
      {__index = function(_, key)
        assert(key == "valid")
        visits = visits + 1
        return true
      end})
  end
  for _, squad in pairs(storage.squads) do squad.retry_at = 0 end
  local peak, duration, max_time = 0, 0, 0
  repeat
    visits = 0
    local start = os.clock()
    tick()
    max_time = math.max(max_time, os.clock() - start)
    peak, duration = math.max(peak, visits), duration + 1
    assert(duration < 600, "索敌队列未清空")
    local done = true
    for _, squad in pairs(storage.squads) do if not squad.target then done = false break end end
  until done
  if storage.commitments then
    local assigned, occupied = 0, 0
    for _, count in pairs(storage.commitments[1]) do
      assert(count <= 3)
      assigned, occupied = assigned + count, occupied + 1
    end
    assert(assigned == n / 10 and occupied == math.ceil(n / 30))
  else
    for _, squad in pairs(storage.squads) do assert(squad.target == nests[1]) end
  end
  print(("小队 %d，虫巢 %d，全图查询 %d 次，候选有效性读取峰值 %d，最后一队在第 %d tick 获令，模拟峰值 %.3f ms")
    :format(n / 10, count, scans, peak, duration, max_time * 1000))
  if updated then assert(scans == 1 and peak < 500) end
end

local function factory()
  reset(0)
  surface.darkness = 0.85
  for i = 1, 20 do
    local e = {valid = true, unit_number = i, force = force, surface = surface, health = 2000, max_health = 2000}
    storage.frontlines[i] = {entity = e, zone = {blacklist = {}}, state = "deploying", previous_count = 0,
      core = {products_finished = 0, energy = 1, valid = true},
      batch = {{name = "pacific-rim-gpt"}, {name = "pacific-rim-claude"}, {name = "pacific-rim-deepseek"}}}
  end
  surface.play_sound = function() end
  for i = 1, 597 do
    for _, fl in pairs(storage.frontlines) do fl.core.crafting_progress = i / 600 end
    tick()
  end
  print(("20 座前线，夜间生产前 597 tick 动画与灯光写入 %d 次"):format(writes))
  if updated then
    assert(writes < 40000)
    writes = 0
    for _ = 1, 60 do tick() end
    assert(writes == 0, "暂停时仍在反复写入固定帧")
  end
end
for _, n in ipairs({1000, 3000}) do
  lighting(n)
  clustered(n)
  distant(n, n == 1000 and 1000 or 5000)
end
factory()

if not updated then return end
-- 交错分布、不同外交关系和排除表。逐队与穷举的最近距离比较。
reset(1000)
local friendly, truce = {friend = true}, {truce = true}
for i = 1, 3000 do
  nests[i] = {valid = i % 11 ~= 0, unit_number = i + 30000, health = 100,
    force = i % 5 == 0 and friendly or i % 7 == 0 and truce or enemy,
    position = {x = (i * 509) % 8009 - 4000, y = (i * 733) % 8209 - 4100}}
end
local function nearest(squad)
  local best, d
  local p = squad.leader.position
  for _, target in ipairs(nests) do
    if target.valid and target.force == enemy and not squad.blacklist[target.unit_number]
      and (not storage.commitments or squad.target == target or ((storage.commitments[1] or {})[target.unit_number] or 0) < 3) then
      local r = (target.position.x - p.x)^2 + (target.position.y - p.y)^2
      if not d or r < d then best, d = target, r end
    end
  end
  return best, d
end
for i, squad in pairs(storage.squads) do
  for id in pairs(squad.members) do
    storage.robots[id].entity.position = {x = (i * 67) % 7001 - 3500, y = (i * 131) % 6007 - 3000}
  end
  squad.retry_at = 0
  squad.blacklist[nearest(squad).unit_number] = game.tick + 1800
end
for _ = 1, 5 do tick() end
assert(storage.search.far.first <= storage.search.far.last)
-- 正在建树时销毁已登记的虫巢，后续必须跳过无效实体。
for i = 1, 300 do nests[i].valid = false end
for _ = 1, 240 do tick() end
for _, squad in pairs(storage.squads) do
  local _, d = nearest(squad)
  local p, t = squad.leader.position, assert(squad.target)
  assert(t.valid and t.force == enemy and not squad.blacklist[t.unit_number])
  assert(d == (t.position.x - p.x)^2 + (t.position.y - p.y)^2)
end
assert(scans == 1)
print("通过：四象限 3000 个候选下 100 队逐队对照穷举，失效目标、友军、停火与排除表均正确")

-- 无目标地表的休眠基准。旧档无法关联前线的小队共享全面进攻战区。
if storage.commitments then
  reset(3000)
  game.connected_players = {}
  local local_queries, original = 0, surface.find_entities_filtered
  surface.find_entities_filtered = function(spec)
    if spec.radius then local_queries = local_queries + 1 end
    return original(spec)
  end
  for _, squad in pairs(storage.squads) do squad.retry_at = 0 end
  for _ = 1, 3600 do tick() end
  for _, squad in pairs(storage.squads) do assert(squad.sleeping and not squad.target) end
  assert(charts == 0 and scans <= 6 and local_queries < 30 and orders == 0)
  print(("3000 台无目标待命 60 秒，重发指令 %d 次、近距查询 %d 次、全图查询 %d 次、探图 %d 次")
    :format(orders, local_queries, scans, charts))
end
