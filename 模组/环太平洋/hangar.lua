-- 前线的动画只读取批次和生产进度，不创建单位或推进生产。
local bay = require("bay")
local hangar = {}
local OPEN_AT = 0.76

function hangar.clear(fl)
  for _, object in pairs(fl.visuals or {}) do
    if object.valid then object.destroy() end
  end
  fl.visuals, fl.phase, fl.last_progress, fl.lanes = nil, nil, nil, nil
end

-- 每种机型展示一台，前两台向两侧分流，最后一台走中间。
-- 同一机型的不同品质共用出口，编制取自已扣料的清单。
function hangar.lanes(batch)
  local lanes, seen = {}, {}
  for _, stack in ipairs(batch) do
    if not seen[stack.name] then
      seen[stack.name] = true
      lanes[#lanes + 1] = {name = stack.name, x = 0}
    end
  end
  if #lanes > 1 then
    lanes[1].x, lanes[2].x = -bay.spacing, bay.spacing
  end
  return lanes
end

local function frame(fl, name, index, offset, scale, light)
  local obj = fl.visuals[name]
  if not offset and obj and obj.valid and obj.animation_frame == index then return end
  local target = {type = "entity", entity = fl.entity, offset = offset or {0, 0}}
  if not (obj and obj.valid) then
    obj = rendering.draw_animation{
      animation = "pacific-rim-" .. name, target = target, surface = fl.entity.surface,
      render_layer = offset and "higher-object-above" or "higher-object-under",
      animation_speed = 0, animation_frame = index, x_scale = scale, y_scale = scale,
    }
    fl.visuals[name] = obj
  else
    if obj.animation_frame ~= index then obj.animation_frame = index end
    if offset then
      obj.target = target
      if obj.x_scale ~= scale then obj.x_scale, obj.y_scale = scale, scale end
    end
  end
  if light and (not obj.color or obj.color.a ~= light) then obj.color = {r = light, g = light, b = light, a = light} end
end

local function clamp(t)
  return math.max(0, math.min(1, t))
end

-- 只响应进度越过阈值的瞬间。画面重建、暂停和阻塞重试都不会重播。
local function cue(fl, name)
  local entity = fl.entity
  entity.surface.play_sound{path = "pacific-rim-frontline-" .. name, position = entity.position}
end

function hangar.finish(fl)
  if not fl.lock_played then
    cue(fl, "lock")
    fl.lock_played = true
  end
end

function hangar.update(fl)
  if not fl.batch or not (fl.core and fl.core.valid)
    or (fl.finished and fl.state == "standby") then
    if fl.visuals then hangar.clear(fl) end
    return
  end
  -- 配方完成后进度会回零，等待下一次整队部署检查时停在出口。
  local complete = fl.finished or fl.core.products_finished ~= fl.previous_count
  local p = complete and 1 or fl.core.crafting_progress
  local phase = fl.finished and "blocked" or (p < OPEN_AT and "work" or "gate")
  if fl.last_progress and fl.last_progress < OPEN_AT and p >= OPEN_AT and not fl.finished then
    cue(fl, "gate")
  end
  if not fl.finished and p >= 0.98 then hangar.finish(fl) end
  if fl.phase ~= phase or (fl.last_progress and p < fl.last_progress) then
    hangar.clear(fl)
    fl.phase, fl.visuals = phase, {}
  elseif fl.last_progress == p then
    local intact = true
    for _, obj in pairs(fl.visuals) do
      if not obj.valid then intact = false break end
    end
    if intact then return end
  end
  fl.last_progress = p
  if phase == "blocked" then
    frame(fl, phase, 0)
  elseif phase == "work" then
    frame(fl, phase, math.floor(p / OPEN_AT * 4 * bay.work_frames) % bay.work_frames)
  else
    local q = (p - OPEN_AT) / (1 - OPEN_AT)
    frame(fl, phase, math.min(bay.gate_frames - 1, math.floor(q * bay.gate_frames)))
    fl.lanes = fl.lanes or hangar.lanes(fl.batch)
    for i, lane in ipairs(fl.lanes) do
      local start = 0.17 + (i - 1) * 0.16
      if q > start then
        local t = clamp((q - start) / (1 - start))
        local x = lane.x * t
        local travel = 3.1 + bay.shift - 0.32
        local y = 0.32 + travel * t
        local size = 0.57 + 0.43 * t
        -- 从机库深处走出时逐渐放大，脚底的里程也要按当前缩放反推。
        local forward = travel - 0.43 * bay.shift
        local distance = math.sqrt(lane.x * lane.x + forward * forward) * math.log(size / 0.57) / 0.43
        local path = lane.x < 0 and "-left" or lane.x > 0 and "-right" or ""
        -- 保留逐 tick 的位移和帧号，缩放按约两像素的差异量化。
        size = math.floor(size * 64 + 0.5) / 64
        local model = lane.name:sub(#"pacific-rim-" + 1)
        local light = clamp((q - start) / 0.075)
        frame(fl, "exit-" .. model .. path, math.floor(distance * bay.walk_frames / (2 * bay.step)) % bay.walk_frames, {x, y}, size, light)
      end
    end
  end
end

return hangar
