-- 图集从北向顺时针，每个文件连续 8 个朝向。正南在第 5 个文件的开头。
local bay = {
  work_frames = 32, gate_frames = 48,
  walk_frames = 48, attack_frames = {gpt = 32, claude = 12, deepseek = 64},
  directions = 64, walk_scale = 0.75,
  step = 0.75, shift = -47 * 0.75 / 32, spacing = 2.5,
}

-- 数据阶段共用图集布局。出仓使用 Animation，战场使用 RotatedAnimation。
function bay.layers(model, attack, rate, exit)
  local frames = attack and bay.attack_frames[model] or bay.walk_frames
  local columns = math.min(16, frames)
  local stem = "__pacific-rim__/graphics/mechs/" .. model .. (attack and "-attack" or "-walk")
  local width = attack and 224 or 160
  local height = attack and (model == "deepseek" and 256 or 224) or 176
  local function sheet(suffix, w, h, scale, x, y)
    local layer = {
      width = w, height = h, scale = scale, shift = {x, y - (exit and bay.shift or 0)},
      frame_count = frames, line_length = columns, animation_speed = rate,
      priority = "high", allow_forced_downscale = true,
    }
    if exit then
      layer.filename = stem .. suffix .. "-" .. (math.floor(exit / 8) + 1) .. ".png"
      layer.y = (exit % 8) * (frames / columns) * h
    else
      layer.filenames = {}
      for i = 1, bay.directions / 8 do
        layer.filenames[i] = stem .. suffix .. "-" .. i .. ".png"
      end
      layer.direction_count = bay.directions
      layer.lines_per_file = frames / columns * 8
      -- 相机已经校正了俯视角，避免引擎二次投影。
      layer.apply_projection = false
    end
    return layer
  end
  local scale = bay.walk_scale
  local shadow = sheet("-shadow", 144, 96, 2 * scale, 44 * scale / 32, 12 * scale / 32)
  local body = sheet("", width, height, scale, 0, bay.shift)
  local light = sheet("-light", width / 2, height / 2, 2 * scale, 0, bay.shift)
  shadow.draw_as_shadow = true
  if not exit then light.draw_as_light = true end
  return shadow, body, light
end
return bay
