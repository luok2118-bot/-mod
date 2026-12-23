-- 薄烟、短路、起火、旺火。每张图集由引擎独立循环播放。
for stage = 1, 4 do
  data:extend({{
    type = "animation",
    name = "pacific-rim-damage-" .. stage,
    filename = "__pacific-rim__/graphics/entity/damage-" .. stage .. ".png",
    width = 192, height = 192, scale = 0.375,
    frame_count = 48, line_length = 8, animation_speed = 0.4,
  }})
end
