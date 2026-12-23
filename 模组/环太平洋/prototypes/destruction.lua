-- 由实体的正常死亡流程触发，回滚或拆除时不播放爆炸。
local graphics = "__pacific-rim__/graphics/entity/"

local mech = {
  wreck_size = 160, wreck_scale = 0.375,
  frame_size = 256, frames = 40, scale = 0.375, center_y = 156, light_size = 5,
}
local frontline = {
  wreck_size = 512, wreck_scale = 0.3125,
  frame_size = 384, frames = 64, scale = 0.75, center_y = 216, light_size = 10,
}

local function wreck(model, row, art)
  return {
    filename = graphics .. model .. "-remnants.png",
    width = art.wreck_size, height = art.wreck_size, y = row * art.wreck_size,
    frame_count = 1, direction_count = 1, scale = art.wreck_scale,
  }
end

local function destruction(model, art, sound_name, color)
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
        width = art.frame_size, height = art.frame_size,
        frame_count = art.frames, line_length = 8, animation_speed = 0.5,
        -- 按爆心与帧中心的像素差换算位移，与地面残骸对齐。
        scale = art.scale, shift = {0, (art.frame_size / 2 - art.center_y) * art.scale / 32},
      }},
      rotate = false,
      scale_animation_speed = false,
      sound = sound_source and table.deepcopy(sound_source.sound),
      light = {intensity = 0.7, size = art.light_size, color = color},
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
      animation = {wreck(model, 0, art), wreck(model, 1, art)},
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

destruction("gpt", mech, "big-explosion", {r = 1, g = 0.60, b = 0.18})
destruction("claude", mech, "explosion", {r = 1, g = 0.33, b = 0.09})
destruction("deepseek", mech, "big-explosion", {r = 0.36, g = 0.78, b = 1})
destruction("frontline", frontline, "big-explosion", {r = 1, g = 0.55, b = 0.22})
