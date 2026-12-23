-- 受损效果只绑定渲染对象，不创建火焰实体，也不影响血量或生产。
local damage = {}

-- 每项依次为横向偏移、纵向偏移、大小倍率和特效级别上限。
local mounts = {
  gpt = {{-0.48, -1.58, 1.80, 4}},
  claude = {{0.36, -1.32, 1.55, 4}},
  deepseek = {{-0.54, -1.66, 1.70, 4}},
  frontline = {
    {-0.79, -1.31, 1.65, 4}, -- 屋顶排气口
    {1.69, -0.87, 1.30, 3},  -- 右上供能线圈
    {-1.81, 0.35, 1.15, 3},  -- 左下供能线圈
    {0.04, -0.73, 1.48, 4},  -- 舱门上方
  },
}

local function severity(ratio)
  if ratio <= 0.20 then return 4 end
  if ratio <= 0.40 then return 3 end
  if ratio <= 0.70 then return 2 end
  return 1
end

function damage.clear(state)
  if not state.damage_fx then return end
  for _, obj in ipairs(state.damage_fx) do
    if obj.valid then obj.destroy() end
  end
  state.damage_fx, state.damage_ratio, state.damage_stage = nil, nil, nil
end

function damage.update(state, model, ratio, stepped)
  local entity = state.entity
  ratio = ratio or entity.health / entity.max_health
  if ratio >= 1 or ratio <= 0 then
    damage.clear(state)
    return
  end
  local stage = severity(ratio)
  -- 火花、起火等档位立即生效。只对同档位内的缩放与播放速度按 5% 血量量化。
  if stepped then ratio = math.floor(ratio * 20) / 20 end
  if state.damage_stage ~= stage then
    damage.clear(state)
    state.damage_stage, state.damage_fx = stage, {}
  end
  local points = mounts[model]
  for index = 1, math.min(stage, #points) do
    local point = points[index]
    local obj = state.damage_fx[index]
    if ratio ~= state.damage_ratio or not obj or not obj.valid then
      local scale = point[3] * (1.08 - 0.38 * ratio)
      -- 图集烟源在 (96,148)，缩放时固定烟源而非图集中心。
      local target = {type = "entity", entity = entity,
        offset = {point[1], point[2] - 52 * 0.375 * scale / 32}}
      local speed = 1.15 - 0.4 * ratio
      if obj and obj.valid then
        obj.target = target
        obj.x_scale, obj.y_scale, obj.animation_speed = scale, scale, speed
      else
        state.damage_fx[index] = rendering.draw_animation{
          animation = "pacific-rim-damage-" .. math.min(stage, point[4]),
          target = target, surface = entity.surface, render_layer = "higher-object-above",
          x_scale = scale, y_scale = scale, animation_speed = speed,
          animation_offset = (entity.unit_number * 17 + index * 11) % 48,
        }
      end
    end
  end
  state.damage_ratio = ratio
end

return damage
