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

function staging.plan(entity, batch, lanes, names, phase, enclosed)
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
      for i, slot in ipairs(slots) do
        if slot[1] == lane.x and slot[2] == 3.1 then
          if reserve(i, slot[1], slot[2], true) then return true end
          break
        end
      end
    end
    -- 每种碰撞尺寸只向外扫一遍。窄机型可以使用宽机型跳过的位置。
    for i = cursor[shape] or 1, #slots do
      cursor[shape] = i + 1
      if reserve(i, slots[i][1], slots[i][2]) then return true end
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
