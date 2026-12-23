-- 战术目标只存在于本队，绝不覆盖前线派发的虫巢、战区和占用名额。
local sectors = require("sectors")
local mobility = require("mobility")
local balance = require("prototypes.balance")
local encounter = {}
local SIGHT, LEASH, CLEAR = 32, 48, 180
local function dist(a, b)
  return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2)
end

local function threat(squad, e, hostile)
  if not (e and e.valid and e.unit_number) then return false end
  local t = e.type
  return (t == "unit" or t == "spider-unit" or t == "turret")
    and e.surface == squad.leader.surface and hostile(squad.leader.force, e.force)
    and sectors.inside(squad.zone, e.position)
end

-- 同一队共享查询，绕厂房分散后为远离主队的成员补一块局部视野。
-- 查询外圈只为覆盖队形宽度，后续仍按每台机甲的真实位置筛选。
local function scan(squad, hostile)
  local leader = squad.leader
  local forces, found = {}, {}
  for _, f in pairs(game.forces) do
    if hostile(leader.force, f) then forces[#forces+1] = f end
  end
  if #forces == 0 then return found end
  local areas = {{pos = leader.position, spread = 0}}
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then
      local p, covered = robot.entity.position, false
      for _, area in ipairs(areas) do
        local d = dist(p, area.pos)
        if d <= 20 then
          area.spread, covered = math.max(area.spread, d), true
          break
        end
      end
      if not covered then areas[#areas+1] = {pos = p, spread = 0} end
    end
  end
  for _, area in ipairs(areas) do
    for _, e in ipairs(leader.surface.find_entities_filtered{
      type = {"unit", "spider-unit", "turret"}, force = forces,
      position = area.pos, radius = SIGHT + area.spread,
    }) do
      if e.valid and e.unit_number then found[e.unit_number] = e end
    end
  end
  return found
end

function encounter.reset(squad)
  squad.battle, squad.incoming, squad.contacts, squad.scan_at = nil, nil, nil, nil
  squad.ignored, squad.last_response = nil, nil
end

local function describe(squad, e, tick)
  local p, closest, rear, origin = e.position, math.huge, math.huge
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then
      local pos = robot.entity.position
      local d = dist(pos, p)
      if d < closest then closest, origin = d, pos end
      if robot.type ~= "gpt" then rear = math.min(rear, d) end
    end
  end
  local hit = squad.incoming and squad.incoming[e.unit_number]
  if hit and hit.until_tick < tick then
    squad.incoming[e.unit_number], hit = nil, nil
  end
  local battle = squad.battle
  local tracked = battle and battle.tracked[e.unit_number]
  if closest > (hit and LEASH or tracked and 38 or SIGHT) then return end
  if battle and dist(battle.origin, p) > LEASH then
    -- 离开首次接敌点后不立刻追着同一只虫重新建立战场。
    squad.ignored = squad.ignored or {}
    squad.ignored[e.unit_number] = tick + CLEAR * 2
    return
  end
  if squad.ignored and (squad.ignored[e.unit_number] or 0) > tick then return end
  -- 水面另一侧、封闭墙后的敌人不能一直冻结行军。受击、目标掉血和实际接近均算进展。
  local progress = tracked or {tick = tick, hp = e.health, best = closest}
  if hit or e.health < progress.hp or closest < progress.best - 0.5 then
    progress.tick, progress.best = tick, closest
  end
  progress.hp = e.health
  if tick - progress.tick >= 900 then
    squad.ignored = squad.ignored or {}
    squad.ignored[e.unit_number] = tick + 600
    return
  end
  return {e = e, progress = progress, pos = p, origin = origin, closest = closest, rear = rear,
    hit = hit, ranged = e.type == "turret" or e.name:find("spitter", 1, true),
    heavy = e.type == "spider-unit" or e.health >= 300}
end

local function score(robot, t, d)
  local model = robot.type
  local range = balance[model].range
  local weight = -d
  if d <= range then weight = weight + 40 end
  if model == "gpt" then
    if t.rear <= 7 then weight = weight + 38 end
    if t.hit and t.hit.rear then weight = weight + 45 end
    if d <= range then weight = weight + 27 end
  elseif model == "claude" then
    if t.closest <= 7 then weight = weight + 23 end
    if t.hit then weight = weight + 16 end
    if t.e.health <= 45 then weight = weight + 8 end
  else
    if t.heavy then weight = weight + 45 end
    if t.ranged then weight = weight + 36 end
    if t.e.health < 80 then weight = weight - 40 end
    weight = weight - math.min(75, 60 * (t.rockets or 0) / math.max(1, math.ceil(t.e.health / 200)))
  end
  if t.hit then weight = weight + 12 end
  -- 现有火线有切换成本，距离细微变化不会让两台机甲交替调头。
  if robot.nav and robot.nav.target == t.e then weight = weight + 17 end
  return weight
end

local function fight(robot, squad, threats, tick)
  local pos, model = robot.entity.position, robot.type
  local best, points, chosen = nil, -math.huge
  local range = balance[model].range
  local target = squad.target
  if target and target.valid and target.type == "unit-spawner" then
    local d = dist(pos, target.position)
    if d <= range then
      best, points = target, model == "deepseek" and 36 or 0
      if target.health < 80 then points = points - 35 end
    end
  end
  for _, t in ipairs(threats) do
    local d = dist(pos, t.pos)
    if d <= LEASH and (dist(squad.battle.origin, pos) <= LEASH or d <= range) then
      -- 有能打到的目标时保持火线，不为另一侧的高价值目标放弃射界。
      local value = score(robot, t, d)
      if model ~= "gpt" and d > range then value = value - 150 end
      if value > points then best, points, chosen = t.e, value, t end
    end
  end
  if best then
    if chosen and model == "deepseek" and dist(pos, chosen.pos) <= range then
      chosen.rockets = (chosen.rockets or 0) + 1
    end
    mobility.pursue(robot, best, tick)
  else
    mobility.stop(robot)
  end
end

function encounter.update(squad, tick, hostile, immediate)
  if not immediate and tick >= (squad.scan_at or 0) then
    squad.contacts = scan(squad, hostile)
    squad.scan_at = tick + 30
    if squad.ignored then
      for id, expiry in pairs(squad.ignored) do
        if tick >= expiry then squad.ignored[id] = nil end
      end
    end
  end
  local contacts = squad.contacts or {}
  if squad.incoming then
    for id, hit in pairs(squad.incoming) do
      if tick <= hit.until_tick and hit.source.valid then contacts[id] = hit.source
      else squad.incoming[id] = nil end
    end
  end
  local threats, nearest, tracked = {}, nil, {}
  for id, e in pairs(contacts) do
    if threat(squad, e, hostile) then
      local t = describe(squad, e, tick)
      if t then
        if not nearest or nearest.closest > t.closest then nearest = t end
        threats[#threats+1] = t
      end
    end
  end
  local battle = squad.battle
  if nearest then
    if not battle then
      battle = {origin = nearest.origin}
      squad.battle = battle
    end
    -- 同一轮首次发现的两群敌人可能分处队伍两端，追击边界同样适用于首轮。
    for i = #threats, 1, -1 do
      local t = threats[i]
      if dist(battle.origin, t.pos) > LEASH then table.remove(threats, i)
      else tracked[t.e.unit_number] = t.progress end
    end
    battle.last, battle.tracked = tick, tracked
  elseif not battle then
    return false
  elseif tick - battle.last >= CLEAR then
    squad.battle = nil
    squad.last_dist, squad.progress_tick = nil, tick
    return false
  end
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then fight(robot, squad, threats, tick) end
  end
  -- 交战、收尾期间，战略目标没有掉血不能作为行军受阻的证据。
  squad.progress_tick = tick
  return true
end

function encounter.hit(squad, robot, source, tick, hostile)
  if not (squad.leader and squad.leader.valid and squad.revision == squad.zone.revision
    and threat(squad, source, hostile)) then return end
  local id = source.unit_number
  squad.incoming = squad.incoming or {}
  local prior = squad.incoming[id]
  if squad.ignored and dist(source.position, robot.entity.position) <= SIGHT then
    squad.ignored[id] = nil
  end
  squad.incoming[id] = {source = source, until_tick = tick + 60,
    rear = robot.type ~= "gpt" or (prior and prior.rear)}
  if squad.last_response == tick then return end
  squad.last_response = tick
  if encounter.update(squad, tick, hostile, true) then
    squad.searching, squad.sleeping = nil, nil
  end
end

return encounter
