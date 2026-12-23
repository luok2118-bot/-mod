-- 由单位的正常死亡流程触发，部署回滚时的 destroy() 不播放爆炸。
local graphics = "__pacific-rim__/graphics/entity/"

local function wreck(model, row)
  return {
    filename = graphics .. model .. "-remnants.png",
    width = 160, height = 160, y = row * 160,
    frame_count = 1, direction_count = 1, scale = 0.375,
  }
end

local function destruction(model, sound_name, color)
  local name = "pacific-rim-" .. model
  local icon = "__pacific-rim__/graphics/icons/" .. model .. ".png"
  -- 仅借用原版音效，不继承爆炸的触发器或伤害。
  local sound_source = data.raw.explosion[sound_name] or data.raw.explosion["explosion"]
  data:extend({
    {
      type = "explosion",
      name = name .. "-explosion",
      icon = icon, icon_size = 64,
      flags = {"not-on-map"},
      hidden = true,
      animations = {{
        filename = graphics .. model .. "-explosion.png",
        width = 256, height = 256,
        frame_count = 40, line_length = 8, animation_speed = 0.5,
        -- 爆心位于图集单帧的 (128,156)，对齐地面残骸。
        scale = 0.375, shift = {0, -28 * 0.375 / 32},
      }},
      rotate = false,
      scale_animation_speed = false,
      sound = sound_source and table.deepcopy(sound_source.sound),
      light = {intensity = 0.7, size = 5, color = color},
      light_intensity_factor_initial = 1,
      light_intensity_peak_end_progress = 0.12,
      light_size_peak_end_progress = 0.22,
      light_intensity_factor_final = 0,
      light_size_factor_final = 0,
    },
    {
      type = "corpse",
      name = name .. "-remnants",
      icon = icon, icon_size = 64,
      flags = {"not-on-map"},
      hidden = true,
      selectable_in_game = false,
      collision_mask = {layers = {}},
      animation = {wreck(model, 0), wreck(model, 1)},
      animation_render_layer = "corpse",
      final_render_layer = "corpse",
      expires = true,
      time_before_removed = 120 * 60,
      time_before_shading_off = 15 * 60,
      remove_on_entity_placement = true,
      remove_on_tile_placement = true,
    },
  })
end

destruction("gpt", "big-explosion", {r = 1, g = 0.60, b = 0.18})
destruction("claude", "explosion", {r = 1, g = 0.33, b = 0.09})
destruction("deepseek", "big-explosion", {r = 0.36, g = 0.78, b = 1})
