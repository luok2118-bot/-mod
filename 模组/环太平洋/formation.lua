-- 队形跟随领行机甲实走的轨迹。只给前导下达远途指令，队员各自跟踪前方的队列位置。
-- 队员队位先做碰撞检查，不可达时回中；前导验证过的路线和受阻重规划路线可在全队共享。
local mobility = require("mobility")
local rescue = require("rescue")
local flight = require("flight")
local sectors = require("sectors")
local navigation = require("navigation")
local positions = require("positions")
local corridor = require("corridor")
local traffic = require("traffic")
local ground = require("ground")
local frontage = require("frontage")
local passage = require("passage")
local formation = {}
local spacing, gap = 2.65, 3.4

local function length(x, y)
  return math.sqrt(x*x + y*y)
end

local function recovering(robot)
  return robot.flight or robot.crossing or (robot.watch and robot.watch.detached)
end

local function offset(p, fx, fy, front, side)
  return {x = p.x + fx*front - fy*side, y = p.y + fy*front + fx*side}
end

local function blocked(robot, point)
  local unit = robot and robot.entity
  local surface = unit and unit.surface
  if not (surface and surface.entity_prototype_collides) then return false end
  return surface.entity_prototype_collides(unit.name, point, false)
end

-- 同排按原有横向位置分配，尽量不交叉。只在目标、队员或战斗状态变化时重编。
local function assemble(squad, tick, replacement)
  local target, center = squad.target, squad.leader.position
  local dx, dy = target.position.x-center.x, target.position.y-center.y
  local d = math.max(0.01, length(dx, dy))
  local fx, fy = dx/d, dy/d
  local rows = {gpt = {}, claude = {}, deepseek = {}}
  local n, slow = 0, math.huge
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid and not robot.engaged then
      local p, bucket = robot.entity.position, rows[robot.type]
      bucket[#bucket+1] = {key = key, lateral = fx*p.y - fy*p.x, along = fx*p.x + fy*p.y}
      n, slow = n + 1, math.min(slow, robot.cruise)
    end
  end
  if n == 0 then squad.formation=nil return end
  local columns = math.max(3, math.ceil(math.sqrt(n)))
  local slots, depth, center_offset = {}, 0, 0
  for _, kind in ipairs({"gpt", "claude", "deepseek"}) do
    local list = rows[kind]
    table.sort(list, function(a, b)
      if a.along == b.along then return a.key < b.key end
      return a.along > b.along
    end)
    for first = 1, #list, columns do
      local line = {}
      for i = first, math.min(#list, first+columns-1) do line[#line+1] = list[i] end
      table.sort(line, function(a, b)
        if a.lateral == b.lateral then return a.key < b.key end
        return a.lateral < b.lateral
      end)
      -- 偶数排由中间靠左的一台领行。所有排共用中线，奇偶不同的两排错开半个身位。
      local middle = (#line+1)/2
      local half = middle-math.floor(middle)
      if depth == 0 then center_offset = half end
      for index, slot in ipairs(line) do
        slot.side = (index-middle+center_offset)*spacing
        slot.back = depth + (math.abs(index-middle)-half)*spacing*0.26
      end
      table.sort(line, function(a,b)
        if a.back == b.back then return a.side < b.side end
        return a.back < b.back
      end)
      for _, slot in ipairs(line) do slots[#slots+1] = slot end
      depth = depth + gap
    end
  end
  local rows_count=frontage.pack(slots)
  local wings={}
  local depth_count=#slots>=6 and slots[#slots].row or nil
  for _,slot in ipairs(slots) do
    storage.robots[slot.key].crowded=depth_count~=nil
    storage.robots[slot.key].wide=rows_count~=nil
    local index=slot.side>=0 and slot.row or -slot.row
    if math.abs(slot.side)>math.abs(wings[index] or 0) then wings[index]=slot.side end
  end
  if not replacement and recovering(storage.robots[slots[1].key]) then
    for _,slot in ipairs(slots) do
      if not recovering(storage.robots[slot.key]) then replacement=slot.key break end
    end
  end
  if replacement then
    for _, slot in ipairs(slots) do
      if slot.key == replacement then
        slot.key, slots[1].key = slots[1].key, slot.key
        break
      end
    end
  end
  local guide = storage.robots[slots[1].key]
  local p = guide.entity.position
  local f = {slots = slots, rows=rows_count, depth=depth_count, wings=wings, guide = slots[1].key, speed = slow*.98, target = target, width = 1,
    fx = fx, fy = fy, trail = {{x = p.x, y = p.y, fx = fx, fy = fy, s = 0, width = 1}},
    probe = tick, extent = 0, step = 0, anchor = p, moved = tick, advance = tick}
  for _, slot in ipairs(slots) do f.extent = math.max(f.extent, math.abs(slot.side)) end
  positions.assign(f)
  squad.formation = f
  return f
end

local function record(f, guide, tick,view)
  local trail, unit = f.trail, guide.entity
  local p, old = unit.position, trail[#trail]
  local x,y = p.x-old.x, p.y-old.y
  local d = length(x,y)
  if guide.nav and guide.nav.line==f.axis and f.width==1 then
    f.fx,f.fy=f.axis.x,f.axis.y
  elseif d > 0.3 then
    -- 依据实际行进方向缓转，目标在厂房背面时也沿路口的切线排队。
    local a, b = f.fx*.40+x/d*.60, f.fy*.40+y/d*.60
    local norm = length(a,b)
    f.fx, f.fy = a/norm, b/norm
  end
  if not f.rows and tick >= f.probe then
    f.probe = tick + 30
    local left=offset(p,f.fx,f.fy,4,-spacing)
    local right=offset(p,f.fx,f.fy,4,spacing)
    if ground.blocked(unit,left,view) and ground.blocked(unit,right,view) then
      f.narrow_until=tick+45
    end
  end
  if tick < (f.narrow_until or 0) then f.width = math.max(0, f.width-.34)
  else f.width = math.min(1, f.width+.26) end
  if f.width<1 then f.open_at=f.step end
  if d > 0.3 then
    f.step = f.step+d
    trail[#trail+1] = {x = p.x, y = p.y, s = f.step, fx = f.fx, fy = f.fy, width = f.width}
    while #trail > 2 and f.step-trail[2].s > #f.slots*2.25+8 do table.remove(trail, 1) end
  end
end

-- 按累计弧长插值，每一排到路口时才跟着转弯。尚未走过的路径只用于短距离预瞄。
local function sample(f, back)
  local trail, s = f.trail, f.step - back
  local lo, hi = 1, #trail
  while lo < hi do
    local mid = math.ceil((lo+hi)/2)
    if trail[mid].s <= s then lo = mid else hi = mid-1 end
  end
  local a,b = trail[lo],trail[lo+1]
  if b and s > a.s then
    local t = (s-a.s)/(b.s-a.s)
    return {x = a.x+(b.x-a.x)*t, y = a.y+(b.y-a.y)*t, fx = b.fx, fy = b.fy, width = a.width}
  end
  local p = offset(a,a.fx,a.fy,s-a.s,0)
  p.fx,p.fy,p.width = a.fx,a.fy,a.width
  return p
end

-- 纵列按机甲在已走折线上的投影排序，防止后排要穿过前排才能抵达自己的队位。
local function column(f)
  local order = {}
  for i = 2,#f.slots do
    local slot = f.slots[i]
    local p = storage.robots[slot.key].entity.position
    local nearest, mark = math.huge, 0
    for j = 2,#f.trail do
      local a,b = f.trail[j-1],f.trail[j]
      local dx,dy = b.x-a.x,b.y-a.y
      local t = math.max(0, math.min(1, ((p.x-a.x)*dx+(p.y-a.y)*dy)/(dx*dx+dy*dy)))
      local d = (p.x-a.x-dx*t)^2+(p.y-a.y-dy*t)^2
      if d < nearest then nearest, mark = d, a.s+(b.s-a.s)*t end
    end
    order[#order+1] = {slot=slot, mark=mark, index=i}
  end
  table.sort(order,function(a,b)
    if a.mark == b.mark then return a.index < b.index end
    return a.mark > b.mark
  end)
  for i,row in ipairs(order) do row.slot.rank = i+1 end
  f.column = true
end

local function station(f, slot, index, pos, robot,view,straight)
  -- 长队尾部出弯前保持纵列，不能提前向墙另一侧展开。
  local file_back = f.rows and slot.back or ((slot.rank or index)-1)*2.1
  local width = math.min(f.width, sample(f, slot.back).width, sample(f, file_back).width)
  local back = slot.back*width + file_back*(1-width)-f.virtual.lead*width
  slot.width = width
  local base = sample(f,back)
  local along = (base.x-pos.x)*base.fx + (base.y-pos.y)*base.fy
  local look=straight and width==1 and 19 or (f.rows and 6.5 or 4.5)
  local aim = sample(f, math.max(back-look, -look*width))
  local side = slot.side*width
  local goal = offset(aim,aim.fx,aim.fy,0,side)
  if f.rows then goal=frontage.station(f,slot,aim,robot,view) or goal end
  if f.double and width<.35 then
    local rank=(slot.rank or index)-1
    local pair=sample(f,math.max(0,math.floor(rank/2)*2.4-3))
    local q=offset(pair,pair.fx,pair.fy,0,rank%2==1 and 1.6 or 0)
    if not blocked(robot,q) then
      local row=sample(f,math.floor(rank/2)*2.4)
      along=(row.x-pos.x)*row.fx+(row.y-pos.y)*row.fy
      goal=q
    end
  end
  -- 队位落点落在墙、水面或建筑内时向轨迹中线收缩，避免反复寻路失败后整台单飞。
  if not f.rows and robot and side ~= 0 and ground.blocked(robot.entity,goal,view) then
    local half = offset(aim,aim.fx,aim.fy,0,side*.5)
    if not ground.blocked(robot.entity,half,view) then
      goal = half
    else
      goal = offset(aim,aim.fx,aim.fy,0,0)
    end
  end
  local dx,dy = goal.x-pos.x,goal.y-pos.y
  return goal, along, dx*aim.fx + dy*aim.fy, math.abs(dx*aim.fy-dy*aim.fx)
end

local function route_valid(f, target)
  if not f.route or f.route_target ~= target then return nil end
  if f.route_goal and target.position then
    local dx, dy = f.route_goal.x-target.position.x, f.route_goal.y-target.position.y
    if dx*dx + dy*dy > 64 then
      f.route, f.route_target, f.route_goal = nil, nil, nil
      return nil
    end
  end
  return f.route
end

-- 前导通过原生路径回调或局部 A* 拿到的已验证路线，提供给走失或跟随失败的队员共用。
local function sync_route(f, target, tick)
  local route = route_valid(f, target)
  local guide = storage.robots[f.guide]
  local nav = guide and guide.nav
  if route and (tick-(f.route_at or tick)>600 or guide.exhausted==route) then
    f.route,route,f.corridor=nil,nil,nil
  end
  if nav and not nav.shared and nav.target == target and nav.waypoints and #nav.waypoints > 0 and nav.waypoints ~= route then
    f.corridor=nil
    f.route, f.route_target = nav.waypoints, target
    f.route_goal = target.position and {x = target.position.x, y = target.position.y} or nil
    f.route_at = tick
    return f.route
  end
  return route
end

-- 仅在前方确有地形阻挡时建立局部通行图。短绕行沿地面走，代价过高时
-- 把接近和越障交给单机控制。目标没变也要检测新墙，保留原路点对象避免重启游标。
local function preview(f,guide,tick)
  if f.assault or f.reform_at or recovering(guide) then return end
  local nav,unit=guide.nav,guide.entity
  if not unit.surface.find_tiles_filtered or nav and (nav.request or nav.planning or nav.attack
    or nav.waypoints and not nav.shared) then return end
  local goal=f.target.position
  if tick<(f.preview_at or 0) and not (nav and nav.shared and nav.failed) then return end
  f.preview_at=tick+45
  local block=ground.barrier(unit,goal,nil,16)
  local function forget()
    if f.corridor then f.corridor,f.route=nil,nil end
  end
  if not block or block.clear then forget() return end
  if block.entry<=4.5 and not f.corridor then return end
  if nav and nav.shared and nav.failed then
    guide.exhausted=nav.shared
    forget()
    f.preview_at=tick+150
    return
  end
  local prior=f.graph
  local points,cost=corridor.plan(f,unit,goal)
  local p=unit.position
  local d=length(goal.x-p.x,goal.y-p.y)
  if not points or cost>5*(d+10) or ground.barrier(unit,points[1],nil,48) then
    forget()
    return
  end
  if not f.corridor or f.graph~=prior or f.route_revision~=f.graph.revision or not f.route then
    f.route,f.route_revision,f.route_target=points,f.graph.revision,f.target
    f.route_goal,f.route_at,f.corridor=goal,tick,true
  end
end

-- 全队卡住时先为整队重新规划一条共享路线；仍不通则在后续 tick 拆成子队各自绕行。
local function plan_route(squad, f, tick, target)
  if f.plan_at and tick - f.plan_at < 120 then return false end
  local guide = storage.robots[f.guide]
  local unit = guide and guide.entity
  if not (unit and unit.valid and unit.surface and unit.surface.find_tiles_filtered) then return false end
  f.plan_attempt = (f.plan_attempt or 0) + 1
  f.plan_at = tick
  if f.plan_attempt > 1 then
    f.avoid = f.avoid or {}
    if #f.avoid >= 4 then table.remove(f.avoid, 1) end
    local p = unit.position
    f.avoid[#f.avoid+1] = {x = p.x, y = p.y}
  end
  if f.depth then return mobility.detour(guide,target,tick,f.plan_attempt,f.avoid) end
  local points = navigation.plan(unit, target.position, 3, f.plan_attempt,
    f.plan_attempt > 1 and f.avoid or nil)
  if not points then return false end
  f.corridor=nil
  f.route, f.route_target = points, target
  f.route_goal = {x = target.position.x, y = target.position.y}
  f.route_at = tick
  return true
end

local function split_teams(squad, f, tick, target)
  local items = {}
  for _, slot in ipairs(f.slots) do
    local r = storage.robots[slot.key]
    if r and r.entity.valid and not r.engaged then
      local p = r.entity.position
      items[#items+1] = {key = slot.key, x = p.x, y = p.y}
    end
  end
  if #items < 2 then return end
  local clusters = {}
  for _, item in ipairs(items) do
    local best, best_d
    for _, c in ipairs(clusters) do
      local d = length(item.x-c.x, item.y-c.y)
      if d <= 10 and (not best_d or d < best_d) then best, best_d = c, d end
    end
    if not best then
      best = {x = item.x, y = item.y, n = 1, members = {}}
      clusters[#clusters+1] = best
    else
      best.n = best.n + 1
      best.x = best.x + (item.x-best.x)/best.n
      best.y = best.y + (item.y-best.y)/best.n
    end
    best.members[#best.members+1] = item.key
  end
  if #clusters < 2 then return end
  local teams, team_of = {}, {}
  for _, c in ipairs(clusters) do
    local guide_key, guide_score
    for _, key in ipairs(c.members) do
      local r = storage.robots[key]
      local p = r.entity.position
      local rank = length(p.x-target.position.x, p.y-target.position.y)
        + (r.type == "gpt" and 0 or r.type == "claude" and 6 or 10)
      if not guide_score or rank < guide_score then guide_key, guide_score = key, rank end
    end
    local team = {guide = guide_key, members = {}, route = nil}
    for _, key in ipairs(c.members) do
      team.members[key], team_of[key] = true, team
    end
    local guide = storage.robots[guide_key]
    local unit = guide and guide.entity
    if unit and unit.valid and unit.surface and unit.surface.find_tiles_filtered then
      local points
      if f.depth then mobility.detour(guide,target,tick,1,f.avoid)
      else points=navigation.plan(unit,target.position,3,1,f.avoid) end
      if points then
        team.route = points
        team.route_target = target
        team.route_goal = {x = target.position.x, y = target.position.y}
      end
    end
    teams[#teams+1] = team
  end
  f.teams, f.team_of = teams, team_of
end

function formation.march(squad, tick)
  local target, f = squad.target, squad.formation
  if f then
    for _, slot in ipairs(f.slots) do
      local robot = storage.robots[slot.key]
      if not (squad.members[slot.key] and robot and robot.entity.valid and not robot.engaged) then f = nil break end
    end
  end
  -- 大批越障后，仍可领行的原前导继续带队，避免每过一道墙就把中线移向另一列。
  local prior=squad.landing and storage.robots[squad.landing]
  local resume=prior and squad.members[squad.landing] and prior.entity.valid and not prior.engaged
    and not recovering(prior) and squad.landing or nil
  local fresh=not f or f.target~=target or not f.virtual
  if fresh then f=assemble(squad,tick,resume) end
  if not f then return true,0,0 end
  sync_route(f, target, tick)
  -- 统计真实战线推进。更换领队、重复途经同一路点和在墙边来回摇晃都不能刷新战略计时。
  local distances, closest, best, score = {}, math.huge, nil, math.huge
  local stationary,flying=0,0
  for _,slot in ipairs(f.slots) do
    local robot = storage.robots[slot.key]
    local p = robot.entity.position
    local d = length(p.x-target.position.x,p.y-target.position.y)
    if robot.flight then flying=flying+1
    elseif robot.watch and tick-(robot.watch.moved or tick)>=180 then stationary=stationary+1 end
    distances[#distances+1] = d
    closest = math.min(closest,d)
    local rank = d + (robot.type=="gpt" and 0 or robot.type=="claude" and 6 or 10)
    if not recovering(robot) and rank < score then score,best = rank,slot.key end
  end
  -- 用靠前一半的分界位置判断推进，一台失速或侧向绕道不会改变多数成员的节奏。
  table.sort(distances)
  local remaining = distances[math.ceil(#distances/2)]
  if flying*2>=#f.slots and not squad.landing then squad.landing=f.guide end
  if flying==#f.slots then
    squad.progress_tick=tick
    return false,remaining,closest
  end
  -- 主力全部接敌时，唯一仍在行军的队尾也是自己的前导。用全队位置判断
  -- 它是否还在掉队，不能因临时只剩一个行军队位就清除独立突击和脱困计时。
  local combat_front
  if squad.battle or squad.supporting then
    for id in pairs(squad.members) do
      local r=storage.robots[id]
      if r and r.engaged and r.entity.valid then
        local p=r.entity.position
        distances[#distances+1]=length(p.x-target.position.x,p.y-target.position.y)
      end
    end
    table.sort(distances)
    combat_front=distances[math.ceil(#distances/2)]
  end
  if not f.best or remaining < f.best-.75 then f.best, f.advance = remaining, tick end
  local pilot=storage.robots[f.guide]
  local head=pilot.entity.position
  local behind=length(head.x-target.position.x,head.y-target.position.y)-remaining
  -- 先落地的临时领队可能在后排。主力落稳后按真实位置一次性重排。
  if flying==0 and squad.landing then
    squad.landing=nil
    if not fresh then f=assemble(squad,tick,resume) end
  elseif (best and best~=f.guide and (behind>10 or recovering(pilot)))
    or (f.reform_at and tick >= f.reform_at) then
    f = assemble(squad,tick,best)
  end
  local guide = storage.robots[f.guide]
  local pos = guide.entity.position
  local front = length(pos.x-target.position.x,pos.y-target.position.y)
  frontage.align(f,guide.entity)
  local view=frontage.view(f,guide.entity)
  if front <= 32 then f.assault = true end
  local limit=frontage.prepare(f,squad,distances,closest,tick)
  local records,wave=frontage.observe(f,view)
  passage.plan(f,squad,records,wave,view,tick)
  if front<=48 and not f.staging then positions.deploy(squad,f,tick,view) end
  local near, airborne, guiding_gate = false, 0, false
  if not f.assault and #f.slots > 1 then
    if length(pos.x-f.anchor.x,pos.y-f.anchor.y) >= 1.5 then f.moved, f.anchor = tick, pos end
    -- 窄路死锁先为整队重规划共享路线，仍无进展再拆成子队，最后由最先通过者领行。
    local jam = tick-f.moved >= 180 and ((f.waiting or 0)>=2 or f.width<.5 or f.depth and stationary*2>=#f.slots)
    if not f.reform_at and not (wave or f.staging) and (jam or tick-f.advance >= 900) then
      plan_route(squad, f, tick, target)
      f.reform_at = tick+720
      f.split_at = tick+180
    end
    if not f.reform_at then
      record(f,guide,tick,view)
      positions.advance(f)
      if f.width<.35 and tick>=(f.double_at or 0) then
        local left=offset(pos,f.fx,f.fy,4,1.6)
        local right=offset(pos,f.fx,f.fy,4,-1.6)
        f.double=not blocked(guide,left) and not blocked(guide,right)
        f.double_at=tick+30
      elseif f.width>=.35 then f.double=nil end
      if f.width < .35 and not f.column then column(f) end
      if f.width == 1 and f.column then
        f.column = nil
        for _,slot in ipairs(f.slots) do slot.rank = nil end
      end
    end
  end
  -- 六台起使用全队扫掠、原生远途和分帧局部搜索，避免集体阻塞时同步重建大图。
  if not wave and not f.depth then preview(f,guide,tick) end
  if not f.assault and f.split_at and not f.teams and tick >= f.split_at then
    split_teams(squad, f, tick, target)
  end
  local schedule=traffic.begin(squad,tick)
  local lanes=view and not (f.assault or f.reform_at) and traffic.lanes(f,records)
  f.pattern=wave and "cross" or f.staging and "rally" or f.assault and "siege" or f.teams and "split" or f.rows and "front" or f.width<.35
    and (f.double and "pair" or "file") or "wedge"
  if not f.assault and not f.reform_at then
    local first=guide.nav and guide.nav.goal or f.corridor and f.route and f.route[1] or target.position
    traffic.lead(schedule,guide,first,math.min(1,f.speed/guide.cruise))
  end
  f.waiting = 0
  for i, slot in ipairs(f.slots) do
    local robot = storage.robots[slot.key]
    -- 前一台撞击产生的同步事件可能移除了本轮尚未处理的成员。
    if not (robot and robot.entity.valid) then squad.formation=nil return near,remaining,closest end
    local p = robot.entity.position
    local d = length(p.x-target.position.x,p.y-target.position.y)
    if robot.braced or d <= 32 then near = true end
    local nav = robot.nav
    local detour = nav and nav.target==target and (nav.request or nav.planning or nav.waypoints)
    local direct = f.assault or f.reform_at or d<=32 or (i>1 and detour)
    local team = f.team_of and f.team_of[slot.key]
    local obs=records and records[slot.key]
    local runway=frontage.runup(f,obs,robot,d)
    local line,spacing_error=frontage.line(f,slot,robot,obs,d,view,pos)
    local path=obs and obs.path
    local gate=path and path.point or line or runway or positions.gate(f,robot,d,view)
    if gate then direct=true end
    local goal,forward,lateral
    local lag=spacing_error
    local straight=f.depth and f.width==1 and d>65 and not (obs and obs.block or f.corridor)
    if not direct and i>1 then
      goal,lag,forward,lateral=station(f,slot,i,p,robot,view,straight)
      straight=straight and slot.width==1 and forward>6
    end
    -- 有实际队位时以队位误差为准，分流期间以中位距离为准。单独突击后不再等队形。
    local deficit = lag or d-remaining
    if combat_front then deficit=math.max(deficit,d-combat_front) end
    if sectors.assault(squad.zone) and deficit>16 and (not f.rows or d-remaining>12) then
      robot.isolated = robot.isolated or tick
      if tick-robot.isolated >= 600 then robot.solo = true end
    elseif deficit<6 and (#distances>1 or d<=32) then
      robot.isolated,robot.solo=nil,nil
    end
    -- 脱离队速约束后沿原方向独立突击，避免所有掉队者挤向同一个点。
    if robot.solo then goal,direct,gate=nil,true,line end
    if goal and lag>10 then
      -- 预判领队在追赶期间的位置。队列收窄时仍沿实走轨迹跟随。
      goal=offset(goal,f.fx,f.fy,math.min(6,lag*.2)*slot.width,0)
    end
    local wait = goal and lateral<2.4 and (forward<.7 or (slot.waiting and forward<2))
    local detached=rescue.check(robot,squad,tick,wait,view,obs,slot)
    if not (robot.entity.valid and target.valid) then squad.formation=nil return near,remaining,closest end
    local cap=frontage.pace(d,limit)
    slot.waiting,slot.yielding = nil,nil
    local pace = math.max(.22, math.min(1, (f.speed + (lag or 0)*.0045)/(robot.cruise or 1)))
    if f.rows then pace=math.min(cap,pace) end
    if robot.flight or robot.crossing then
      airborne=airborne+1
    elseif robot.stranded then
      -- 等待阵亡结算。
    elseif gate and not detached then
      local rate=cap
      if path then rate=traffic.spacing(lanes,robot,cap)
      elseif line then rate=traffic.spacing(lanes,robot,robot.solo and 1 or math.min(cap,pace))
      elseif runway then rate=math.min(cap,f.speed/robot.cruise) end
      if mobility.follow(robot,target,gate,tick,rate,false,nil,path or line and f.axis) then
        if i==1 then guiding_gate=true end
      else
        mobility.pursue(robot,target,tick)
      end
    elseif direct or detached then
      local route
      if not f.assault and d > 32 then
        if f.teams and team and team.route and team.route_target == target then
          route = team.route
        elseif f.reform_at and f.route and f.route_target == target then
          route = f.route
        end
      end
      if robot.solo or detached or nav and nav.request then route=nil end
      if route and mobility.shared(robot, target, route, tick, pace) then
        -- 沿全队或子队共享路线推进。
      else
        local rate=robot.solo and traffic.spacing(lanes,robot,1) or 1
        mobility.pursue(robot,target,tick,rate)
      end
    elseif wait then
      f.waiting = f.waiting+1
      slot.waiting = true
      mobility.stop(robot)
    elseif goal then
      local yielding,side
      if straight then
        -- 开阔地按各自队位平行推进，交叉和瓶颈才需要逐条比对让路时隙。
        robot.yielded=nil
        traffic.lead(schedule,robot,goal,pace)
      else
        goal,pace,yielding,side=traffic.route(schedule,robot,goal,pace,slot.width,view)
      end
      if yielding then
        slot.yielding=true
        mobility.stop(robot)
      elseif not mobility.follow(robot,target,goal,tick,pace,false,side) then
        if not f.assault and d > 32 and f.route and f.route_target == target
          and mobility.shared(robot,target,f.route,tick,pace) then
          -- 队位跟随失败时先沿前导已验证的共享路线绕行。
        else
          mobility.pursue(robot,target,tick,pace)
        end
      end
    end
  end
  flight.synchronize(wave)
  if not guiding_gate and not f.assault and not f.reform_at and not recovering(guide)
    and not guide.stranded and not guide.solo then
    local pace = #f.slots == 1 and 1 or f.speed/(guide.cruise or 1)
    pace=math.min(pace,frontage.pace(front,limit))
    if not (f.corridor and f.route and mobility.shared(guide,target,f.route,tick,pace)) then
      mobility.pursue(guide,target,tick,pace)
    end
  end
  -- 长航段与改降期间不能误触防御和清剿模式的行军超时。
  if airborne*2>=#f.slots then squad.progress_tick=tick end
  return near, remaining, closest
end

return formation
