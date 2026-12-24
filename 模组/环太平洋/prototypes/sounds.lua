-- 短音效由引擎做距离衰减和同类声音合并，避免整队齐射叠加数十遍。
local sounds = {}
local path = "__pacific-rim__/sound/"

local function effect(stem, category, volume, limit, distance, paired)
  local sound = {
    category = category, audible_distance_modifier = distance,
    aggregation = {max_count = limit, remove = true, count_already_playing = true,
      progress_threshold = 0.65, priority = "closest"},
  }
  if paired then
    sound.allow_random_repeat = false
    sound.variations = {}
    for i = 1, 2 do
      sound.variations[i] = {filename = path .. stem .. "-" .. i .. ".ogg", volume = volume}
    end
  else
    sound.filename, sound.volume = path .. stem .. ".ogg", volume
  end
  return sound
end

function sounds.step(model)
  return effect(model .. "-step", "walking", 0.18, 2, 0.52, true)
end

sounds.attack = {
  gpt = effect("gpt-punch", "weapon", 0.52, 3, 0.88, true),
  claude = effect("claude-shot", "weapon", 0.32, 3, 0.82, true),
  deepseek = effect("deepseek-launch", "weapon", 0.47, 3, 1.08),
}

function sounds.burst(model)
  if model == "frontline" then
    return effect("frontline-burst", "explosion", 0.78, 2, 1.5)
  end
  return effect(model .. "-burst", "explosion", 0.56, 2, 1.12)
end

sounds.work = {
  sound = {filename = path .. "frontline-work.ogg", volume = 0.30, audible_distance_modifier = 0.68},
  max_sounds_per_prototype = 3, fade_in_ticks = 8, fade_out_ticks = 10,
}

function sounds.door(cue)
  local sound = effect("frontline-" .. cue, "game-effect", 0.48, 2, 0.87)
  sound.type, sound.name = "sound", "pacific-rim-frontline-" .. cue
  return sound
end

function sounds.jump(cue)
  local sound = effect("jump-" .. cue, "game-effect", cue == "lift" and 0.43 or 0.54, 2, 0.95)
  sound.type, sound.name = "sound", "pacific-rim-jump-" .. cue
  return sound
end

return sounds
