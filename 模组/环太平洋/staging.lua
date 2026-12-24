-- 机甲最大碰撞框宽 1 格。按加宽后的外甲间隔出仓，防止初始阵形叠成一团。
local spacing = require("bay").spacing
local ground = require("ground")
local staging = {}
local slots = {}
for y = -22, 17 do
  for x = -19, 19 do
    local dx, dy = x * spacing, 3.1 + y * spacing
    if dx * dx + dy * dy <= 24 * 24 then
      slots[#slots + 1] = {dx, dy, dx * dx + (dy - 3.1) ^ 2}
    end
  end
end
table.sort(slots, function(a, b)
  if a[3] ~= b[3] then return a[3] < b[3] end
  if a[2] ~= b[2] then return a[2] > b[2] end
  return a[1] < b[1]
end)

-- 堵塞后平移采样格，重试时覆盖窄通道边缘。坡道上的领队始终保持与出仓动画对齐。
local offsets = {{0, 0}, {0.5, 0}, {0, 0.5}, {0.5, 0.5}, {-0.5, -0.5}}

-- 大队优先用仓门附近、朝目标能走出九格的空位。只在最近的几圈中排序，
-- 按出仓清单让近战在前、火力在后，固定坡道优先权和最终放置检查不变。
local function launch_order(entity, batch, names, target)
  if not (target and target.valid and target.type == "unit-spawner") then return slots end
  local n = 0
  for _,stack in ipairs(batch) do n = n + stack.count end
  local a,b = entity.position,target.position
  local x,y = b.x-a.x,b.y-a.y
  if n < 12 or x*x+y*y < 55^2 then return slots end
  local probe = {surface=entity.surface, force=entity.force, prototype=prototypes.entity[names.gpt]}
  local view = ground.view(probe,a,36)
  if not view then return slots end
  local limit = (spacing * (math.ceil(math.sqrt((n+8)/math.pi))+1))^2
  local clear,order = {},{}
  for i,s in ipairs(slots) do
    if s[3] <= limit and not ground.barrier(probe,b,{x=a.x+s[1], y=a.y+s[2]},9,view) then
      clear[#clear+1] = {index=i, along=s[1]*x+s[2]*y}
      if #clear == n then limit = s[3] end
    else
      order[#order+1] = s
    end
  end
  table.sort(clear,function(u,v)
    if u.along == v.along then return u.index < v.index end
    return u.along > v.along
  end)
  local result = {}
  for _,item in ipairs(clear) do result[#result+1] = slots[item.index] end
  for _,s in ipairs(order) do result[#result+1] = s end
  return result
end

function staging.plan(entity, batch, lanes, names, phase, enclosed, target)
  local candidates = launch_order(entity,batch,names,target)
  local offset = offsets[(phase or 0) % #offsets + 1]
  local surface, origin, force = entity.surface, entity.position, entity.force
  local used, cursor, plan, exits, areas = {}, {}, {}, {}, {}
  local function place(stack, lane)
    local kind = stack.name:sub(#"pacific-rim-" + 1)
    local name = names[kind]
    local shape = kind == "gpt" and 1 or 2
    areas[shape] = areas[shape] or ground.outlet(entity,name,enclosed)
    local function reserve(i, x, y, leader)
      if used[i] then return false end
      if not leader and offset ~= offsets[1] then
        x, y = x + offset[1], y + offset[2]
        if math.abs(y - 3.1) <= 1 then
          for _, exit in ipairs(exits) do
            if math.abs(x - exit) <= 1 then return false end
          end
        end
      end
      if x*x + y*y > 24*24 then return false end
      local pos = {x = origin.x + x, y = origin.y + y}
      if leader and offset ~= offsets[1] then
        for _, item in ipairs(plan) do
          if math.abs(pos.x - item.position.x) <= 1 and math.abs(pos.y - item.position.y) <= 1 then return false end
        end
      end
      if not areas[shape](pos) or surface.entity_prototype_collides(name,pos,false) then return false end
      if not surface.can_place_entity{name = name, position = pos, force = force,
        build_check_type = defines.build_check_type.script} then return false end
      used[i] = true
      if leader then exits[#exits + 1] = x end
      plan[#plan + 1] = {kind = kind, quality = stack.quality, position = pos}
      return true
    end
    if lane then
      for i, slot in ipairs(candidates) do
        if slot[1] == lane.x and slot[2] == 3.1 then
          if reserve(i, slot[1], slot[2], true) then return true end
          break
        end
      end
    end
    -- 每种碰撞尺寸只向外扫一遍。窄机型可以使用宽机型跳过的位置。
    for i = cursor[shape] or 1, #candidates do
      cursor[shape] = i + 1
      if reserve(i, candidates[i][1], candidates[i][2]) then return true end
    end
    return false
  end
  local leaders, placed = {}, {}
  for _, lane in ipairs(lanes) do leaders[lane.name] = lane end
  for i, stack in ipairs(batch) do
    if leaders[stack.name] then
      if not place(stack, leaders[stack.name]) then return end
      leaders[stack.name], placed[i] = nil, true
    end
  end
  for i, stack in ipairs(batch) do
    for _ = placed[i] and 2 or 1, stack.count do
      if not place(stack) then return end
    end
  end
  return plan
end

return staging
