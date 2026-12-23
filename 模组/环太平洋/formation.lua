-- 队形跟随领行机甲实走的轨迹。只给前导下达远途指令，队员各自跟踪前方的队列位置。
local mobility = require("mobility")
local formation = {}
local spacing, gap = 2.65, 3.4

local function length(x, y)
  return math.sqrt(x*x + y*y)
end

local function offset(p, fx, fy, front, side)
  return {x = p.x + fx*front - fy*side, y = p.y + fy*front + fx*side}
end

-- 同排按原有横向位置分配，尽量不交叉。只在目标、队员或战斗状态变化时重编。
local function assemble(squad, tick)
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
  local guide = storage.robots[slots[1].key]
  local p = guide.entity.position
  local f = {slots = slots, guide = slots[1].key, speed = slow*.9, target = target, width = 1,
    fx = fx, fy = fy, trail = {{x = p.x, y = p.y, fx = fx, fy = fy, s = 0, width = 1}},
    probe = tick, extent = 0, step = 0}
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

local function station(f, slot, index, pos)
  -- 长队尾部出弯前保持纵列，不能提前向墙另一侧展开。
  local file_back = (index-1)*2.1
  local width = math.min(f.width, sample(f, slot.back).width, sample(f, file_back).width)
  local back = slot.back*width + file_back*(1-width)
  slot.width = width
  local base = sample(f,back)
  local along = (base.x-pos.x)*base.fx + (base.y-pos.y)*base.fy
  local aim = sample(f,back-4.5)
  local goal = offset(aim,aim.fx,aim.fy,0,slot.side*width)
  return goal, along, (goal.x-pos.x)*aim.fx + (goal.y-pos.y)*aim.fy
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
  local guide = storage.robots[f.guide]
  local pos = guide.entity.position
  local front = length(pos.x-target.position.x,pos.y-target.position.y)
  if front <= 32 then f.assault = true end
  local near, late = false, 0
  if not f.assault and #f.slots > 1 then record(f,guide,tick) end
  for i, slot in ipairs(f.slots) do
    local robot = storage.robots[slot.key]
    local p = robot.entity.position
    local d = length(p.x-target.position.x,p.y-target.position.y)
    if robot.braced or d <= 32 then near = true end
    if f.assault or d <= 32 then
      -- 接敌后各机型按自身射程展开，先进入射界者不回头集结。
      if mobility.pursue(robot,target,tick) and i == 1 then squad.progress_tick = tick end
    elseif i > 1 then
      local goal, lag, forward = station(f,slot,i,p)
      local pace = math.max(.22,math.min(1,(f.speed + lag*.009)/robot.cruise))
      if lag > 5 then late = late+1 end
      if forward < .7 or (slot.waiting and forward < 2) then
        slot.waiting = true
        mobility.stop(robot)
      else
        slot.waiting = nil
        if not mobility.follow(robot,target,goal,tick,pace) then
          -- 队位被建筑封住时允许独立绕行，不要求队员冲墙或让全队停住。
          f.narrow_until = tick+90
          mobility.pursue(robot,target,tick,pace)
        end
      end
    end
  end
  if not f.assault then
    local pace = #f.slots == 1 and 1 or f.speed/guide.cruise
    if late > #f.slots*.25 then pace = pace*.5 end
    if mobility.pursue(guide,target,tick,pace) then squad.progress_tick = tick end
  end
  return near
end

return formation
