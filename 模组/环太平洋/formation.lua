-- 队形跟随领行机甲实走的轨迹。只给前导下达远途指令，队员各自跟踪前方的队列位置。
local mobility = require("mobility")
local rescue = require("rescue")
local formation = {}
local spacing, gap = 2.65, 3.4

local function length(x, y)
  return math.sqrt(x*x + y*y)
end

local function recovering(robot)
  return robot.flight or (robot.watch and robot.watch.detached)
end

local function offset(p, fx, fy, front, side)
  return {x = p.x + fx*front - fy*side, y = p.y + fy*front + fx*side}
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
    if robot and robot.entity.valid then
      local p, bucket = robot.entity.position, rows[robot.type]
      bucket[#bucket+1] = {key = key, lateral = fx*p.y - fy*p.x, along = fx*p.x + fy*p.y}
      n, slow = n + 1, math.min(slow, robot.cruise)
    end
  end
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
  local f = {slots = slots, guide = slots[1].key, speed = slow*.9, target = target, width = 1,
    fx = fx, fy = fy, trail = {{x = p.x, y = p.y, fx = fx, fy = fy, s = 0, width = 1}},
    probe = tick, extent = 0, step = 0, anchor = p, moved = tick, advance = tick}
  for _, slot in ipairs(slots) do f.extent = math.max(f.extent, math.abs(slot.side)) end
  squad.formation = f
  return f
end

local function record(f, guide, tick)
  local trail, unit = f.trail, guide.entity
  local p, old = unit.position, trail[#trail]
  local x,y = p.x-old.x, p.y-old.y
  local d = length(x,y)
  if d > 0.3 then
    -- 依据实际行进方向缓转，目标在厂房背面时也沿路口的切线排队。
    local a, b = f.fx*.40+x/d*.60, f.fy*.40+y/d*.60
    local norm = length(a,b)
    f.fx, f.fy = a/norm, b/norm
  end
  if tick >= f.probe then
    f.probe = tick + 30
    local half = math.max(spacing, f.extent)
    local sides = half > spacing and {-half, half, -spacing, spacing} or {-half, half}
    for _, side in ipairs(sides) do
      local probe = offset(p, f.fx, f.fy, 4, side)
      if unit.surface.entity_prototype_collides(unit.name, probe, false) then
        f.narrow_until = tick + 90
        break
      end
    end
  end
  if tick < (f.narrow_until or 0) then f.width = math.max(0, f.width-.34)
  else f.width = math.min(1, f.width+.18) end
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

local function station(f, slot, index, pos)
  -- 长队尾部出弯前保持纵列，不能提前向墙另一侧展开。
  local file_back = ((slot.rank or index)-1)*2.1
  local width = math.min(f.width, sample(f, slot.back).width, sample(f, file_back).width)
  local back = slot.back*width + file_back*(1-width)
  slot.width = width
  local base = sample(f,back)
  local along = (base.x-pos.x)*base.fx + (base.y-pos.y)*base.fy
  local aim = sample(f, math.max(back-4.5, -4.5*width))
  local goal = offset(aim,aim.fx,aim.fy,0,slot.side*width)
  local dx,dy = goal.x-pos.x,goal.y-pos.y
  return goal, along, dx*aim.fx + dy*aim.fy, math.abs(dx*aim.fy-dy*aim.fx)
end

function formation.march(squad, tick)
  local target, f = squad.target, squad.formation
  if f then
    for _, slot in ipairs(f.slots) do
      local robot = storage.robots[slot.key]
      if not (squad.members[slot.key] and robot and robot.entity.valid) then f = nil break end
    end
  end
  if not f or f.target ~= target then f = assemble(squad,tick) end
  -- 统计真实战线推进。更换领队、重复途经同一路点和在墙边来回摇晃都不能刷新战略计时。
  local total, closest, best, score = 0, math.huge, nil, math.huge
  for _,slot in ipairs(f.slots) do
    local robot = storage.robots[slot.key]
    local p = robot.entity.position
    local d = length(p.x-target.position.x,p.y-target.position.y)
    total = total+d
    closest = math.min(closest,d)
    local rank = d + (robot.type=="gpt" and 0 or robot.type=="claude" and 6 or 10)
    if not recovering(robot) and rank < score then score,best = rank,slot.key end
  end
  local remaining = total/#f.slots
  if not f.best or remaining < f.best-.75 then f.best, f.advance = remaining, tick end
  if f.reform_at and tick >= f.reform_at then
    f = assemble(squad,tick,best)
  end
  local guide = storage.robots[f.guide]
  local pos = guide.entity.position
  local front = length(pos.x-target.position.x,pos.y-target.position.y)
  if front <= 32 then f.assault = true end
  local near, late = false, 0
  if not f.assault and #f.slots > 1 then
    if length(pos.x-f.anchor.x,pos.y-f.anchor.y) >= 1.5 then f.moved, f.anchor = tick, pos end
    -- 窄路死锁先分流，再由最先通过瓶颈者领行。允许暂时离开队位，战略目标不变。
    local jam = tick-f.moved >= 180 and ((f.waiting or 0)>=2 or f.width<.5)
    if not f.reform_at and (jam or tick-f.advance >= 900) then f.reform_at = tick+720 end
    if not f.reform_at then
      record(f,guide,tick)
      if f.width < .35 and not f.column then column(f) end
      if f.width == 1 and f.column then
        f.column = nil
        for _,slot in ipairs(f.slots) do slot.rank = nil end
      end
    end
  end
  f.waiting = 0
  for i, slot in ipairs(f.slots) do
    local robot = storage.robots[slot.key]
    local p = robot.entity.position
    local d = length(p.x-target.position.x,p.y-target.position.y)
    if robot.braced or d <= 32 then near = true end
    local nav = robot.nav
    local detour = nav and nav.target==target and (nav.request or nav.waypoints)
    local direct = f.assault or f.reform_at or d<=32 or (i>1 and detour)
    local goal,lag,forward,lateral
    if not direct and i>1 then goal,lag,forward,lateral=station(f,slot,i,p) end
    local wait = goal and lateral<2.4 and (forward<.7 or (slot.waiting and forward<2))
    local detached = rescue.check(robot,squad,tick,wait)
    slot.waiting = nil
    if robot.flight then
      -- 飞行结束前不发新行军命令，临时队位不影响其余队员。
    elseif direct or detached then
      mobility.pursue(robot,target,tick)
    elseif wait then
      f.waiting = f.waiting+1
      slot.waiting = true
      mobility.stop(robot)
    elseif goal then
      local pace = math.max(.22,math.min(1,(f.speed + lag*.009)/robot.cruise))
      if lag > 5 then late = late+1 end
      if not mobility.follow(robot,target,goal,tick,pace) then
        f.narrow_until = tick+90
        mobility.pursue(robot,target,tick,pace)
      end
    end
  end
  if not f.assault and not f.reform_at and not recovering(guide) then
    local pace = #f.slots == 1 and 1 or f.speed/guide.cruise
    if late > #f.slots*.25 then pace = pace*.5 end
    mobility.pursue(guide,target,tick,pace)
  end
  return near, remaining, closest
end

return formation
