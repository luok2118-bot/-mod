-- 光照不参与供能、寻路或视野计算。夜间复用渲染对象，白天全部释放。
local bay = require("bay")
local lighting = {}
local dusk = 0.16
local ice = {r = 0.22, g = 0.87, b = 1}
local amber = {r = 1, g = 0.45, b = 0.09}
local red = {r = 1, g = 0.09, b = 0.025}
local green = {r = 0.20, g = 1, b = 0.56}
local white = {r = 1, g = 1, b = 1}
local optics = {
  gpt = {r = 0.50, g = 0.94, b = 1},
  claude = {r = 1, g = 0.63, b = 0.28},
  deepseek = {r = 0.32, g = 0.69, b = 1},
}

local function remove(lights, key)
  local obj = lights[key]
  if obj and obj.valid then obj.destroy() end
  lights[key] = nil
end

function lighting.clear(state)
  if not state.lights then return end
  for key in pairs(state.lights) do remove(state.lights, key) end
  state.lights, state.light_position, state.light_cache = nil, nil, nil
  state.light_power, state.light_output, state.light_hp = nil, nil, nil
end

local function night(state, tick, ratio)
  local entity = state.entity
  local darkness = entity.surface.darkness
  if darkness <= dusk or (ratio or entity.health) <= 0 then
    lighting.clear(state)
    return
  end
  state.lights = state.lights or {}
  local hp = math.min(1, ratio or entity.health / entity.max_health)
  local phase = tick + entity.unit_number * 17
  local output = math.min(1, (darkness - dusk) / 0.5) * (0.28 + 0.72 * hp)
  -- 与火花、起火和危急三档对应。按编号错开掉电时刻，避免全队同时闪烁。
  if hp <= 0.20 then
    if phase % 75 < 30 then output = output * 0.16 end
  elseif hp <= 0.40 then
    if phase % 120 < 15 then output = output * 0.38 end
  elseif hp <= 0.70 then
    output = output * (0.90 + 0.1 * math.sin(phase * 0.10))
  end
  return output, hp, phase
end

local function illuminate(state, key, color, intensity, scale, y, intensity_only)
  local entity, lights = state.entity, state.lights
  local obj = lights[key]
  if obj and obj.valid then
    if not intensity_only then obj.color, obj.scale = color, scale end
    obj.intensity = intensity
    return
  end
  local beam = key == "beam"
  lights[key] = rendering.draw_light{
    sprite = beam and "pacific-rim-beam-light" or "pacific-rim-pool-light",
    surface = entity.surface, oriented = beam, minimum_darkness = dusk,
    target = y and {type = "entity", entity = entity, offset = {0, y}} or entity,
    color = color, intensity = intensity, scale = scale,
  }
end

local function tint(color, level)
  return {r = color.r * level, g = color.g * level, b = color.b * level, a = level}
end

local function panel(state, key, color, level)
  local obj = state.lights[key]
  if obj and obj.valid then
    obj.color = tint(color, level)
  else
    local pilot = key == "pilot"
    local entity = state.entity
    state.lights[key] = rendering.draw_sprite{
      sprite = pilot and "pacific-rim-pilot-light" or "pacific-rim-frontline-" .. key .. "-light",
      target = pilot and {type = "entity", entity = entity, offset = {0, -0.46}} or entity,
      surface = entity.surface, render_layer = pilot and "higher-object-above" or "higher-object-under",
      light_mode = "light", tint = tint(color, level),
    }
  end
end

function lighting.robot(robot, tick, ratio, position, tier)
  local output, hp, phase = night(robot, tick, ratio)
  if not output then return end
  local unit, last = robot.entity, robot.light_position
  local pos = position or unit.position
  robot.light_position = pos
  local moving = last and (last.x ~= pos.x or last.y ~= pos.y)
  local command = unit.commandable
  local group = command and command.parent_group
  local attacking = group and group.valid and
    (group.state == defines.group_state.attacking_target or group.state == defines.group_state.attacking_distraction)
  local color = optics[robot.type]
  local power = attacking and 1 or moving and 0.78 or 0.30
  -- 灯光跟随实体移动。只在亮度、姿态或血量变化时重写固定属性，失效的对象随时重建。
  local changed = power ~= robot.light_power or output ~= robot.light_output or hp ~= robot.light_hp
  local beam, pilot = robot.lights.beam, robot.lights.pilot
  if changed or not (beam and beam.valid) then
    local reach = attacking and 1.48 or moving and 1.18 or 0.66
    illuminate(robot, "beam", color, power * output, reach * (0.56 + 0.44 * hp))
  end
  local pulse = 0.5 + 0.5 * math.cos(phase * math.pi / 60)
  local alert = hp <= 0.40
  if changed or alert or not (pilot and pilot.valid) then
    panel(robot, "pilot", alert and red or color, output * (alert and (0.36 + 0.64 * pulse) or power))
  end
  local fill = alert and (0.34 + 0.48 * pulse) or (0.20 + power * 0.32 + 0.09 * pulse)
  if tier == 1 then
    if robot.lights.pool then remove(robot.lights, "pool") end
  else
    local same_color = robot.light_hp and (robot.light_hp <= 0.40) == alert
    illuminate(robot, "pool", alert and red or color, fill * output, 0.62, -0.32, same_color)
  end
  if changed then robot.light_power, robot.light_output, robot.light_hp = power, output, hp end
end

-- 直接读取机库当前画面，暂停、加速和出仓缩放都不需要第二套计时器。
local function overlay(fl, key, base, level)
  local obj = fl.lights[key]
  local exit = key:sub(1, 5) == "exit-"
  if exit then level = level * base.color.a end
  local cache = fl.light_cache
  local fresh = not (obj and obj.valid)
  if fresh then
    obj = rendering.draw_animation{
      animation = "pacific-rim-" .. key .. "-light", target = base.target,
      surface = fl.entity.surface, animation_speed = 0, light_mode = "light",
      render_layer = exit and "higher-object-above" or "higher-object-under",
    }
    fl.lights[key] = obj
  end
  if fresh or obj.animation_frame ~= base.animation_frame then obj.animation_frame = base.animation_frame end
  if fresh or cache[key] ~= level then
    obj.color = tint(white, level)
    cache[key] = level
  end
  if exit and (fresh or cache.progress ~= fl.last_progress) then
    obj.target = base.target
    obj.x_scale, obj.y_scale = base.x_scale, base.y_scale
  end
end

function lighting.frontline(fl, tick)
  local output, hp, phase = night(fl, tick)
  if not output then return end
  local powered = fl.core and fl.core.valid and fl.core.energy > 0
  local pulse = 0.5 + 0.5 * math.cos(phase * math.pi / 60)
  local color, level = amber, 0.48 + 0.17 * pulse
  if not powered then
    level = 0.12 + 0.22 * pulse
  elseif fl.phase == "blocked" then
    color, level = red, 0.44 + 0.56 * pulse
  elseif fl.phase == "gate" then
    local q = fl.visuals.gate.animation_frame / (bay.gate_frames - 1)
    color, level = (q >= 0.23 and q <= 0.82) and green or amber, 1
  elseif fl.phase == "work" then
    color, level = ice, 0.9
  elseif fl.state == "disabled" then
    level = 0.22
  end
  local alarm = hp <= 0.40
  local cache = fl.light_cache or {}
  fl.light_cache = cache
  -- 持久化数值或字符串，避免把读档前的颜色表引用作为缓存键。
  local function needs(key, name, value)
    local obj = fl.lights[key]
    if obj and obj.valid and cache[key] == value and cache[key .. "-color"] == name then return false end
    cache[key], cache[key .. "-color"] = value, name
    return true
  end
  local tone = color == amber and "amber" or color == green and "green" or color == ice and "ice" or "red"
  local signal = output * (alarm and (0.38 + 0.62 * pulse) or level)
  if needs("signal", alarm and "red" or tone, signal) then panel(fl, "signal", alarm and red or color, signal) end
  local power = output * level
  if needs("ramp", tone, power) then illuminate(fl, "ramp", color, 0.74 * power, 1.10, 1.68) end
  if powered then
    if needs("coils", "ice", power) then panel(fl, "coils", ice, power) end
    if needs("roof", "ice", power) then illuminate(fl, "roof", ice, power * 0.52, 1.40, -0.88) end
  else
    remove(fl.lights, "coils")
    remove(fl.lights, "roof")
  end
  for key in pairs(fl.lights) do
    if key ~= "signal" and key ~= "coils" and key ~= "ramp" and key ~= "roof"
      and not (powered and fl.visuals and fl.visuals[key] and fl.visuals[key].valid) then
      remove(fl.lights, key)
    end
  end
  if powered and fl.visuals then
    for key, base in pairs(fl.visuals) do
      if base.valid then overlay(fl, key, base, power) end
    end
    cache.progress = fl.last_progress
  end
end

return lighting
