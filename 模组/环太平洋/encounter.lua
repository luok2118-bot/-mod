-- 战术目标只存在于本队，绝不覆盖前线派发的虫巢、战区和占用名额。
local sectors = require("sectors")
local mobility = require("mobility")
local balance = require("prototypes.balance")
local assignment = require("assignment")
local flight = require("flight")
local rescue = require("rescue")
local ground = require("ground")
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
  squad.ignored, squad.cells, squad.supporting = nil, nil, nil
  squad.crossing = nil
  for id in pairs(squad.members) do
    local r = storage.robots[id]
    if r then
      r.engaged, r.cell, r.last_response = nil, nil, nil
      r.isolated, r.solo, r.boost, r.stranded = nil, nil, nil, nil
      r.crossing, r.obstacle_at, r.clearing = nil, nil, nil
      r.kite_retry = nil
    end
  end
end

local function describe(squad, e, tick)
  local p, closest, rear, origin, nearest_robot = e.position, math.huge, math.huge, nil, nil
  local firing, in_range = false, false
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then
      local pos = robot.entity.position
      local d = dist(pos, p)
      if d <= balance[robot.type].range+.5 then
        in_range = true
        if robot.nav and robot.nav.target == e and robot.nav.attack then firing = true end
      end
      if d < closest then closest, origin, nearest_robot = d, pos, robot end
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
  -- 总攻追击以仍在交换火力为准。直接受击可在原交战范围外开辟新火力点。
  local locked = sectors.assault(squad.zone) and (hit or firing)
  if not locked and battle and dist(battle.origin, p) > LEASH then
    -- 离开首次接敌点后不立刻追着同一只虫重新建立战场。
    squad.ignored = squad.ignored or {}
    squad.ignored[e.unit_number] = tick + CLEAR * 2
    return
  end
  if not locked and squad.ignored and (squad.ignored[e.unit_number] or 0) > tick then return end
  -- 水面另一侧、封闭墙后的敌人不能一直冻结行军。受击、目标掉血和实际接近均算进展。
  local progress = tracked or {tick = tick, hp = e.health, best = closest}
  if hit or e.health < progress.hp or closest < progress.best - 0.5 then
    progress.tick, progress.best, progress.blocked = tick, closest, nil
  end
  -- 用相邻观察计算敌人接近火力线的速度，紧急受击事件不重复积分。
  if progress.seen and tick > progress.seen and rear < math.huge and progress.rear < math.huge then
    local speed = (progress.rear-rear)/(tick-progress.seen)
    progress.closing = .55*(progress.closing or 0)+.45*math.max(-.25,math.min(.25,speed))
  end
  progress.hp,progress.seen,progress.rear = e.health,tick,rear
  -- 可达性：没有成员能打到它，且最近成员前方被墙、水面或建筑挡住时，提前放弃。
  if not hit and not locked and not in_range and nearest_robot then
    local block = ground.barrier(nearest_robot.entity, e.position)
    if block and not block.clear then
      progress.blocked = progress.blocked or tick
    else
      progress.blocked = nil
    end
  else
    progress.blocked = nil
  end
  if not locked and progress.blocked and tick - progress.blocked >= 240 then
    squad.ignored = squad.ignored or {}
    squad.ignored[e.unit_number] = tick + 600
    return
  end
  if not locked and tick - progress.tick >= 900 then
    squad.ignored = squad.ignored or {}
    squad.ignored[e.unit_number] = tick + 600
    return
  end
  return {e = e, progress = progress, pos = p, origin = origin, closest = closest, rear = rear,
    hit = hit, locked = locked, ranged = e.type == "turret" or e.name:find("spitter", 1, true),
    heavy = e.type == "spider-unit" or e.health >= 300}
end

-- 多台近战时留一台靠近火力线，直到后排受到威胁。遭遇多路突袭时分派不同拦截者。
local function coordinate(squad, threats, tick)
  local battle = squad.battle
  local infantry, x, y, rear = {}, 0, 0, 0
  for key in pairs(squad.members) do
    local r = storage.robots[key]
    if r and r.entity.valid then
      if r.type == "gpt" then infantry[#infantry+1] = r
      else
        local p = r.entity.position
        x, y, rear = x+p.x, y+p.y, rear+1
      end
    end
  end
  if #infantry >= 3 and rear > 0 then
    local center = {x=x/rear,y=y/rear}
    -- 动态护卫：始终由离后排中心最近、未在前方缠斗且血量健康的 GPT 掩护。轻微滞留减少频繁换人。
    local guard, guard_score = nil, math.huge
    for _, r in ipairs(infantry) do
      local p = r.entity.position
      local value = dist(center, p)
      if battle.guard == r.entity.unit_number then value = value - 3 end
      if r.engaged and r.nav and r.nav.target and r.nav.target.valid
        and dist(center, r.nav.target.position) > 16 then
        value = value + 10
      end
      local hp = r.entity.health and r.entity.max_health and r.entity.max_health > 0
        and r.entity.health / r.entity.max_health or nil
      if hp and hp < .4 then value = value + 6 end
      if value < guard_score then guard, guard_score = r.entity.unit_number, value end
    end
    battle.guard, battle.rear = guard, center
  else
    battle.guard, battle.rear = nil, nil
  end
  local focus, best = nil, -math.huge
  for _, t in ipairs(threats) do
    local priority = (t.hit and t.hit.rear and 75 or 0) + (t.rear <= 6 and 35 or 0)
      + (t.ranged and 18 or 0) + (t.heavy and 12 or 0) - t.closest
    if t.rear < 20 and (t.progress.closing or 0) > .03 then
      priority = priority + math.max(0, 24-t.rear/(t.progress.closing*6))
    end
    if t.e == battle.focus and tick < battle.focus_until then priority = priority+20 end
    if priority > best then focus,best = t,priority end
  end
  if focus then
    if battle.focus ~= focus.e then battle.focus_until = tick+60 end
    battle.focus,focus.primary = focus.e,true
  end
  return infantry
end

local function score(robot, t, d)
  local model = robot.type
  local range = balance[model].range
  local weight = -d
  if d <= range then weight = weight + 40 end
  if model == "gpt" then
    if t.covered then weight = weight - 57*t.covered end
    if t.rear <= 7 then weight = weight + 38 end
    if t.hit and t.hit.rear then weight = weight + 45 end
    if d <= range then weight = weight + 27 end
  elseif model == "claude" then
    if t.primary then weight = weight + 7 end
    if t.closest <= 7 then weight = weight + 23 end
    if t.hit then weight = weight + 16 end
    if t.e.health <= 45 then weight = weight + 14 end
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

local expected = {gpt = 60, claude = 24, deepseek = 200}

-- 队伍级分配使用的武器效率与弹药浪费修正，与单机 score 叠加。
local function efficiency(robot, t)
  local model, value = robot.type, 0
  if model == "gpt" then
    if t.ranged then value = value + 18 end
    if t.rear <= 8 then value = value + 22 end
    if t.heavy then value = value - 10 end
    if t.hit and t.hit.rear then value = value + 12 end
  elseif model == "claude" then
    if t.heavy then value = value - 20 end
    if t.e.health <= 60 then value = value + 14 end
    if t.covered then value = value - 12 * t.covered end
    if t.closest <= 7 then value = value + 10 end
  else
    if t.heavy then value = value + 28 end
    if t.ranged then value = value + 18 end
    if t.e.health < 80 then value = value - 30 end
    if t.primary then value = value + 8 end
    local waste = math.max(0, expected.deepseek - t.e.health) / expected.deepseek
    value = value - waste * 45
  end
  return value
end

-- 先分配不同方向的威胁，再为重型或高价值目标增加协同席位。
-- 所有机型参与匹配，兼顾距离、火力效率、过度击杀和换敌成本。
local function assign_targets(battle, fighters, threats)
  if #threats < 2 then return {} end
  local units, cost, plan = {}, {}, {}
  for _, r in ipairs(fighters) do
    if r.entity.unit_number ~= battle.guard then units[#units+1] = r end
  end
  if #units < 2 then return plan end
  table.sort(units, function(a, b) return a.entity.unit_number < b.entity.unit_number end)
  local count = #threats
  local cols = math.ceil(#units/count)*count
  for i,r in ipairs(units) do
    local p, row = r.entity.position, {}
    local range = balance[r.type].range
    local inside = dist(battle.origin,p) <= LEASH
    for j=1,cols do
      local t = threats[(j-1)%count+1]
      local d = dist(p,t.pos)
      local cost_here = 100000
      if d<=LEASH and dist(battle.origin,t.pos)<=LEASH and (t.locked or inside or d<=range) then
        local urgent = t.rear<20 and math.max(0,t.progress.closing or 0)*65 or 0
        cost_here = d - score(r,t,d) - efficiency(r,t) - urgent + math.floor((j-1)/count)*60
      end
      row[j]=cost_here
    end
    cost[i]=row
  end
  for i,j in pairs(assignment.solve(cost)) do
    if cost[i][j]<100000 then plan[units[i].entity.unit_number]=threats[(j-1)%count+1] end
  end
  return plan
end

local function ally_near(squad, robot, point, radius)
  local id = robot.entity.unit_number
  for key in pairs(squad.members) do
    if key ~= id then
      local r = storage.robots[key]
      if r and r.entity.valid and dist(r.entity.position, point) < radius then return true end
    end
  end
  return false
end

-- 远程机甲后撤落点：背离威胁并略向队伍后方靠拢，避开碰撞和队友占位。
local function retreat_point(robot, danger, squad, battle)
  local e = robot.entity
  local p, tp = e.position, danger.position
  local dx, dy = p.x - tp.x, p.y - tp.y
  local d = math.sqrt(dx*dx + dy*dy)
  if d < .01 then dx, dy, d = 0, 1, 1 end
  dx, dy = dx/d, dy/d
  if battle and battle.rear then
    local rx, ry = battle.rear.x - p.x, battle.rear.y - p.y
    local rl = math.sqrt(rx*rx + ry*ry)
    if rl > .5 then
      dx, dy = dx + rx/rl*.8, dy + ry/rl*.8
      local l = math.sqrt(dx*dx + dy*dy)
      if l > .01 then dx, dy = dx/l, dy/l end
    end
  end
  local surface = e.surface
  local function collides(q)
    if not (surface and surface.entity_prototype_collides) then return false end
    return surface.entity_prototype_collides(e.name, q, false)
  end
  local steps = {6, 4.5, 3}
  local angles = {0,.5,-.5,1,-1,1.5,-1.5,2,-2,2.6,-2.6}
  for _, step in ipairs(steps) do
    for _, a in ipairs(angles) do
      local ca, sa = math.cos(a), math.sin(a)
      local q = {x=p.x+(dx*ca-dy*sa)*step, y=p.y+(dx*sa+dy*ca)*step}
      local ok = not collides(q) and not ally_near(squad, robot, q, 1.8)
      if ok and battle and not sectors.assault(squad.zone) and dist(battle.origin, q) > LEASH then
        ok = false
      end
      if ok then return q end
    end
  end
end

local function fight(robot, squad, threats, tick, assigned)
  local pos, model = robot.entity.position, robot.type
  local nav = robot.nav
  if nav and nav.kite_until and tick < nav.kite_until then return end
  local best, points, chosen = nil, -math.huge
  local range = balance[model].range
  local target = squad.target
  if target and target.valid and target.type == "unit-spawner" then
    local d = dist(pos, target.position)
    if d <= range then
      best, points = target, model == "deepseek" and 36 or 0
      if sectors.assault(squad.zone) then points = points + 400 end
      if target.health < 80 then points = points - 35 end
    end
  end
  local anchor = squad.battle.origin
  local from_anchor = dist(anchor, pos)
  for _, t in ipairs(threats) do
    local d = dist(pos, t.pos)
    local in_chase = from_anchor <= LEASH + (t.locked and 8 or 0)
    if d <= LEASH and dist(anchor, t.pos) <= LEASH and in_chase
      and (t.locked or from_anchor <= LEASH or d <= range) then
      -- 有能打到的目标时保持火线，不为另一侧的高价值目标放弃射界。
      local value = score(robot, t, d)
      if t.hit and t.hit.rear and squad.battle.guard == robot.entity.unit_number then
        value = value + 130
      end
      if t == assigned then value = value + 250 end
      if model == "claude" and t.guns then
        value = value - math.min(45, 25*t.guns/math.max(1,math.ceil(t.e.health/24)))
      end
      if model ~= "gpt" and d > range then value = value - 150 end
      if sectors.assault(squad.zone) and d <= range then value = value + 400 end
      if value > points then best, points, chosen = t.e, value, t end
    end
  end
  if chosen and model == "gpt" then
    local battle = squad.battle
    if not sectors.assault(squad.zone) and battle.guard == robot.entity.unit_number and chosen.rear > 11 and not chosen.hit
      and dist(pos,chosen.pos) > 5 then
      if dist(pos,battle.rear) <= 7 or not mobility.follow(robot,best,battle.rear,tick,.85,true) then
        mobility.stop(robot)
      end
      return
    end
    chosen.covered = (chosen.covered or 0) + 1
  end
  if best then
    if chosen and model == "claude" and dist(pos, chosen.pos) <= range then
      chosen.guns = (chosen.guns or 0) + 1
    end
    if chosen and model == "deepseek" and dist(pos, chosen.pos) <= range then
      chosen.rockets = (chosen.rockets or 0) + 1
    end
    -- 远程机甲保持射程带：敌人贴近时先短距后撤，再恢复射击。
    if chosen and model ~= "gpt" and dist(pos, chosen.pos) < (model == "deepseek" and 8 or 5)
      and tick >= (robot.kite_retry or 0) then
      local point = retreat_point(robot, best, squad, squad.battle)
      if point then
        mobility.kite(robot, best, point, tick, 24)
        robot.kite_retry = tick + 45
        return
      end
    end
    if dist(pos,best.position)>range then rescue.breach(robot,best.position,tick) end
    mobility.pursue(robot, best, tick)
  elseif sectors.assault(squad.zone) and target and target.valid then
    mobility.pursue(robot, target, tick)
  elseif #threats > 0 and dist(pos,squad.battle.origin)>LEASH then
    -- 落在战圈外的队员沿战友方向接近，进入射界后再切换为攻击命令。
    if not mobility.follow(robot,squad.battle.focus,squad.battle.origin,tick,1,true) then mobility.stop(robot) end
  else
    mobility.stop(robot)
  end
end

local function engage(squad, contacts, tick, hostile)
  local battle = squad.battle
  -- 全面进攻会在交火中继续推进，交战锚点随队伍重心缓慢前移，追击边界随之推进。
  if battle and sectors.assault(squad.zone) then
    local cx, cy, n = 0, 0, 0
    for key in pairs(squad.members) do
      local r = storage.robots[key]
      if r and r.entity.valid then
        local p = r.entity.position
        cx, cy, n = cx + p.x, cy + p.y, n + 1
      end
    end
    if n > 0 then
      local ax, ay = cx/n, cy/n
      local ox, oy = battle.origin.x, battle.origin.y
      battle.origin = {x = ox + (ax - ox)*.25, y = oy + (ay - oy)*.25}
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
  if nearest then
    if not battle then
      battle = {origin = {x = nearest.origin.x, y = nearest.origin.y}}
      squad.battle, squad.formation = battle, nil
    end
    -- 同一轮首次发现的两群敌人可能分处队伍两端，追击边界同样适用于首轮。
    -- 随锚点移动后仍超出边界的敌人（含已锁定目标）不再牵走全队。
    for i = #threats, 1, -1 do
      local t = threats[i]
      if dist(battle.origin, t.pos) > LEASH then table.remove(threats, i)
      else tracked[t.e.unit_number] = t.progress end
    end
    battle.last, battle.tracked = tick, tracked
  elseif not battle then
    return false
  elseif sectors.assault(squad.zone) or tick - battle.last >= CLEAR then
    squad.battle = nil
    squad.last_dist, squad.progress_tick = nil, tick
    return false
  end
  coordinate(squad, threats, tick)
  local fighters = {}
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then fighters[#fighters+1] = robot end
  end
  local plan = assign_targets(battle, fighters, threats)
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then
      flight.cancel(robot)
      robot.watch,robot.combat_until=nil,tick+300
      robot.crossing,robot.clearing,robot.boost,robot.stranded=nil,nil,nil,nil
      fight(robot, squad, threats, tick, plan[key])
    end
  end
  return true
end

-- 按固定半径围绕真实成员分区。固定锚点避免一长串掉队者把两个战场串成一个。
-- 上一轮的锚点优先保留，加入半径小于离开半径，防止边缘队员反复重编。
local function partition(squad)
  local ids, cells, by_id = {}, {}, {}
  for id in pairs(squad.members) do
    local r = storage.robots[id]
    if r and r.entity.valid then ids[#ids+1] = id end
  end
  table.sort(ids)
  local function create(id, battle)
    local e = storage.robots[id].entity
    local c = {id=id, leader=e, members={}, zone=squad.zone, target=squad.target,
      incoming=squad.incoming, battle=battle, ignored=squad.ignored}
    cells[#cells+1], by_id[id] = c, c
    return c
  end
  for _,id in ipairs(ids) do
    if squad.cells and squad.cells[id] then create(id,squad.cells[id]) end
  end
  for _,id in ipairs(ids) do
    local r = storage.robots[id]
    local p = r.entity.position
    local winner, best = by_id[r.cell], 20
    if not winner or dist(p,winner.leader.position)>24 then
      winner = nil
      for _,c in ipairs(cells) do
        local d = dist(p,c.leader.position)
        if d<=best then winner,best=c,d end
      end
    end
    local c = winner or create(id)
    c.members[id], r.cell = true,c.id
  end
  return ids, cells, by_id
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
  if not squad.battle and not squad.supporting and not next(contacts) then return false end
  local ids, cells, by_id = partition(squad)
  local active, assist, count, primary = {}, {}, 0
  -- 每个敌人只牵动离它最近的一组，其他组仅在自己射程内协助开火。
  for _,cell in ipairs(cells) do cell.contacts={} end
  for id,e in pairs(contacts) do
    if threat(squad,e,hostile) then
      local nearest, best = nil, math.huge
      local hit = squad.incoming and squad.incoming[id]
      for _,key in ipairs(ids) do
        local r = storage.robots[key]
        local d = dist(r.entity.position,e.position)
        if d < best then nearest, best = r.cell,d end
        if hit and hit.victim==key then by_id[r.cell].contacts[id] = e end
        if d <= balance[r.type].range and not r.flight then
          local cost=d-(r.nav and r.nav.target==e and 8 or 0)
          if not assist[key] or cost<assist[key].cost then assist[key]={e=e,cost=cost} end
        end
      end
      if nearest then by_id[nearest].contacts[id] = e end
    end
  end
  for _,c in ipairs(cells) do
    local busy=engage(c,c.contacts,tick,hostile)
    if c.ignored then squad.ignored=c.ignored end
    if busy then
      active[c.id]=c.battle
      if not primary or c.members[squad.leader.unit_number] then primary=c.battle end
    end
    for key in pairs(c.members) do
      local r=storage.robots[key]
      -- 侧翼仅由已在射程内的成员协射，不能让它身旁的整排近战倒着跑。
      local supporting=not busy and assist[key] and not c.contacts[assist[key].e.unit_number]
      if supporting then
        r.watch,r.crossing,r.clearing,r.boost,r.stranded=nil,nil,nil,nil,nil
        r.combat_until=tick+300
        mobility.pursue(r,assist[key].e,tick)
      end
      local engaged=busy or supporting or false
      if engaged then count=count+1 end
      if r.engaged and not engaged and not squad.target then mobility.stop(r) end
      if engaged ~= (r.engaged or false) then squad.formation=nil end
      r.engaged=engaged or nil
      if not busy then r.cell=nil end
    end
  end
  squad.cells, squad.battle, squad.supporting = active, primary, count>0 and not primary or nil
  -- 后卫的战斗不能重置主力前进计时，也不能覆盖主力命令。
  if count>0 and count==#ids then squad.progress_tick=tick return true end
  return false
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
  squad.incoming[id] = {source = source, victim = robot.entity.unit_number, until_tick = tick + 60,
    rear = robot.type ~= "gpt" or (prior and prior.rear)}
  if robot.last_response == tick then return end
  robot.last_response = tick
  encounter.update(squad, tick, hostile, true)
  if squad.battle or squad.supporting then
    squad.sleeping = nil
    if squad.target then squad.searching = nil end
  end
end

return encounter
