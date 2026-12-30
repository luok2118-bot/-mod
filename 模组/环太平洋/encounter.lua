-- 战术目标只存在于本队，绝不覆盖前线派发的虫巢、战区和占用名额。
local sectors = require("sectors")
local mobility = require("mobility")
local balance = require("prototypes.balance")
local tactics = require("tactics")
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
  local forces, found, pools = {}, {}, {}
  squad.acid=pools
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
      type = {"unit", "spider-unit", "turret", "fire"}, force = forces,
      position = area.pos, radius = SIGHT + area.spread,
    }) do
      if e.valid and e.type=="fire" then
        -- 同一滩酸可能在相邻观测圈中出现多次，按半格合并，不作为攻击目标。
        if e.name:find("acid",1,true) then
          local p=e.position
          pools[math.floor(p.x*2).."/"..math.floor(p.y*2)]=e
        end
      elseif e.valid and e.unit_number then found[e.unit_number] = e end
    end
  end
  return found
end

function encounter.reset(squad)
  squad.battle, squad.incoming, squad.contacts, squad.scan_at = nil, nil, nil, nil
  squad.ignored, squad.cells, squad.supporting, squad.responded = nil, nil, nil, nil
  squad.crossing, squad.tactics, squad.traffic, squad.acid, squad.landing = nil, nil, nil, nil, nil
  for id in pairs(squad.members) do
    local r = storage.robots[id]
    if r then
      mobility.release(r)
      r.engaged, r.cell, r.last_response, r.salvo_at = nil, nil, nil, nil
      r.isolated, r.solo, r.boost, r.stranded = nil, nil, nil, nil
      r.crossing, r.obstacle_at, r.clearing = nil, nil, nil
    end
  end
end

local function same_barrier(e,front,block)
  return front and block and math.abs(front.entry-block.entry)<4 and front.dx*block.dx+front.dy*block.dy>.8
    and ground.connected(e,front,block)
end

local function describe(squad, e, tick)
  local p, closest, rear, origin, nearest_robot = squad.tactics.tracks[e.unit_number].pos, math.huge, math.huge, nil, nil
  local firing, in_range = false, false
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot then
      local pos = squad.positions[key]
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
  -- 最近的实际受击信号、仍在射程内的攻击优先于中心点和历史排除记录。
  if closest > (hit and LEASH or tracked and 38 or SIGHT) and not
    (hit and sectors.assault(squad.zone) and squad.members[hit.victim]) then return end
  -- 已在交换火力的成员不受旧交战锚点限制。总攻中直接接纳刚进入射程的威胁。
  local locked = hit or firing or (sectors.assault(squad.zone) and in_range)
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
    -- 首次看见对岸守军时，若全组都够不着且去虫巢也要越过同一道障碍，
    -- 继续越障。已有交战、射程内、近身或受击均不走此分支，每次观察重新判断。
    local beyond=not battle and closest>12 and sectors.assault(squad.zone)
      and squad.target and squad.target.valid and squad.target.type=="unit-spawner"
      and not (nearest_robot.nav and nearest_robot.nav.attack)
    local block=ground.barrier(nearest_robot.entity,e.position,nil,beyond and SIGHT or 4.5)
    if block and not block.clear then
      if beyond then
        local front=ground.barrier(nearest_robot.entity,squad.target.position,nil,SIGHT)
        if same_barrier(nearest_robot.entity,front,block) then return end
      end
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
  return {e = e, id=e.unit_number, hp=e.health, progress = progress, pos = p, origin = origin, closest = closest, rear = rear,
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
end

-- 本地战斗始终由攻击指令驱动，护卫、换敌和协射不能降级成移动。
local function issue(robot,order,tick)
  if flight.cancel(robot,order) then return end
  robot.watch,robot.combat_until=nil,tick+300
  robot.crossing,robot.clearing,robot.stranded=nil,nil,nil
  robot.intercept,robot.yielded=order.intercept,nil
  if dist(robot.entity.position,order.target.position)>balance[robot.type].range then
    rescue.breach(robot,order.target.position,tick)
    if not (robot.entity.valid and order.target.valid) then return end
  end
  mobility.engage(robot,order.target,tick,order.role)
end

-- 同一局部战斗组也可能横跨河道。只有尚未交战、完全够不到敌人且
-- 进攻同一虫巢必经障碍的成员可以继续越障。任何真实火力或受击都优先。
local function across(cell,r,threats,tick)
  local e,goal=r.entity,cell.target
  if r.engaged or r.flight or r.braced or r.nav and r.nav.attack or tick<(r.combat_until or 0)
    or cell.assist and cell.assist[e.unit_number] or #threats==0
    or not (goal and goal.valid and goal.type=="unit-spawner" and sectors.assault(cell.zone)) then return false end
  local p,range=e.position,balance[r.type].range
  if mobility.range_distance(p,goal)<=range then return false end
  local front=ground.barrier(e,goal.position,p,SIGHT)
  if not front or front.clear then return false end
  for _,t in ipairs(threats) do
    if t.hit and t.hit.victim==e.unit_number or mobility.range_distance(p,t.e)<=math.max(12,range+.5)
      or not same_barrier(e,front,ground.barrier(e,t.pos,p,SIGHT)) then return false end
  end
  return true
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
    -- 首次触发也可能同时遇到两侧攻击。边界只约束主动追击。
    for i=#threats,1,-1 do
      local t=threats[i]
      if not t.locked and dist(battle.origin,t.pos)>LEASH then table.remove(threats,i)
      else tracked[t.e.unit_number]=t.progress end
    end
    battle.last, battle.tracked = tick, tracked
  elseif not battle then
    return false
  elseif sectors.assault(squad.zone) or tick - battle.last >= CLEAR then
    squad.battle = nil
    squad.last_dist, squad.progress_tick = nil, tick
    return false
  end
  local members,ready=squad.members,{}
  for key in pairs(members) do
    if across(squad,storage.robots[key],threats,tick) then
      squad.approaching=squad.approaching or {}
      squad.approaching[key]=true
    else ready[key]=true end
  end
  if not next(ready) then return false end
  local fighters={members=ready,battle=squad.battle,tactics=squad.tactics,contacts=squad.contacts,
    assist=squad.assist,target=squad.target}
  coordinate(fighters, threats, tick)
  local orders=tactics.plan(fighters,threats,tick)
  for key in pairs(ready) do
    local robot=storage.robots[key]
    if orders[key] then
      issue(robot,orders[key],tick)
    else
      -- 防御和清剿的收尾观察期。已能攻击目标巢时无须停火等待。
      local target=squad.target
      if target and target.valid and mobility.range_distance(robot.entity.position,target)<=balance[robot.type].range then
        issue(robot,{target=target,role="siege"},tick)
      else
        mobility.release(robot)
        mobility.stop(robot)
      end
    end
  end
  return true
end

-- 按固定半径围绕真实成员分区。固定锚点避免一长串掉队者把两个战场串成一个。
-- 上一轮的锚点优先保留，加入半径小于离开半径，防止边缘队员反复重编。
local function partition(squad)
  local ids, cells, by_id, positions = {}, {}, {}, {}
  for id in pairs(squad.members) do
    local r = storage.robots[id]
    if r and r.entity.valid then ids[#ids+1],positions[id] = id,r.entity.position end
  end
  table.sort(ids)
  local function create(id, battle)
    local e = storage.robots[id].entity
    local c = {id=id, leader=e, members={}, positions=positions, zone=squad.zone, target=squad.target,
      incoming=squad.incoming, battle=battle, ignored=squad.ignored, tactics=squad.tactics}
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
  return ids, cells, by_id, positions
end

-- 同队后排有时越过局部战斗分组的边界。只接力已交战成员确认的正面敌人，
-- 不能从后卫遇袭反向召回主力，也不能跨墙发攻击命令锁死仍需越障的成员。
local function reinforce(squad, r, p, fronts)
  local nest = squad.target
  if not (nest and nest.valid and nest.type=="unit-spawner") or r.flight or r.crossing then return end
  local goal = nest.position
  local dx,dy = goal.x-p.x,goal.y-p.y
  local remaining = dist(p,goal)
  if remaining<=balance[r.type].range then return nest end
  local best,cost
  for _,e in ipairs(fronts) do
    if e.valid then
      local q = e.position
      local d = dist(p,q)
      local current = r.nav and r.nav.target==e and r.nav.fight
      local score = d-(current and 8 or 0)
      local dot = (q.x-p.x)*dx+(q.y-p.y)*dy
      -- 一次观测半径加一段队内间距。支援者不再向后转发，远处掉队者仍独立赶路。
      if d<=SIGHT+24 and dot>=.65*d*remaining and dist(q,goal)<remaining
        and (not cost or score<cost) then
        local block = ground.barrier(r.entity,q,p,d)
        if not block or block.clear then best,cost=e,score end
      end
    end
  end
  return best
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
  -- 距离边缘的一次漏扫不能让机甲收枪回队。离开视野且不再交火的目标自然释放。
  for id in pairs(squad.members) do
    local r=storage.robots[id]
    if r and r.entity.valid and mobility.locked(r) then
      local e=r.nav.target
      if threat(squad,e,hostile) and dist(r.entity.position,e.position)<=balance[r.type].range+.5 then
        contacts[e.unit_number]=e
      end
    end
  end
  if not squad.battle and not squad.supporting and not next(contacts) then
    if squad.tactics or squad.acid and next(squad.acid) then tactics.observe(squad,contacts,tick,hostile) end
    return false
  end
  tactics.observe(squad,contacts,tick,hostile)
  local ids, cells, by_id, positions = partition(squad)
  local active, assist, count, primary = {}, {}, 0
  -- 先分配本地交战和射程内协射，最后让尚未接敌的后排跟进正面战斗。
  for _,cell in ipairs(cells) do cell.contacts={} end
  for id,e in pairs(contacts) do
    if #cells==1 then
      cells[1].contacts[id]=e
    elseif #cells>1 and threat(squad,e,hostile) then
      local pos=squad.tactics.tracks[id].pos
      local nearest, best = nil, math.huge
      local hit = squad.incoming and squad.incoming[id]
      for _,key in ipairs(ids) do
        local r = storage.robots[key]
        local d = dist(positions[key],pos)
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
  local fronts={}
  for _,c in ipairs(cells) do
    c.assist=assist
    local busy=engage(c,c.contacts,tick,hostile)
    if c.ignored then squad.ignored=c.ignored end
    if busy then
      active[c.id]=c.battle
      if not primary or c.members[squad.leader.unit_number] then primary=c.battle end
      local e=c.battle.focus
      if e and e.valid and c.battle.tracked[e.unit_number] then fronts[#fronts+1]=e end
    end
  end
  for _,c in ipairs(cells) do
    local busy=active[c.id]~=nil
    for key in pairs(c.members) do
      local r=storage.robots[key]
      local supporting=not busy and assist[key] and not c.contacts[assist[key].e.unit_number]
      if supporting then
        issue(r,{target=assist[key].e,role="cover"},tick)
      elseif not busy and #fronts>0 then
        local target=reinforce(squad,r,positions[key],fronts)
        if target then
          issue(r,{target=target,role=target==squad.target and "siege" or "reinforce"},tick)
          supporting=true
        end
      end
      local engaged=busy and not (c.approaching and c.approaching[key]) or supporting or false
      if engaged then count=count+1 end
      if not engaged then
        mobility.release(r)
        if r.engaged and not squad.target then mobility.stop(r) end
      end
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
  -- 同一交战组的密集伤害合并到下一轮决策。新遇袭的分组仍立刻还击。
  if robot.engaged and mobility.locked(robot) and tick-(squad.responded or -60)<10 then
    local p=robot.entity.position
    local range=balance[robot.type].range
    if dist(p,source.position)<=range and mobility.range_distance(p,robot.nav.target)>range then
      issue(robot,{target=source,role="cover"},tick)
    end
    return
  end
  squad.responded=tick
  encounter.update(squad, tick, hostile, true)
  if squad.battle or squad.supporting then
    squad.sleeping = nil
    if squad.target then squad.searching = nil end
  end
end

return encounter
