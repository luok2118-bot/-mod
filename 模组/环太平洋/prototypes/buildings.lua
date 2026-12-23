local sounds = require("prototypes.sounds")
local bay = require("bay")
local graphics = "__pacific-rim__/graphics/entity/"
-- 舱门覆盖原图的 (128,160) 至 (384,512) 区域。
local function door(filename)
  return {
    filename = graphics .. filename, width = 256, height = 352,
    scale = 0.3125, shift = {0, 80 * 5 / 512},
  }
end

-- 前线：大型友方建筑，作为机甲的集结地与出发点。点击打开自定义 GUI（见 control.lua）。
data:extend({
  {
    type = "container",
    name = "pacific-rim-frontline",
    icon = "__pacific-rim__/graphics/icons/frontline.png",
    icon_size = 64,
    flags = {"placeable-player", "player-creation"},
    minable = {mining_time = 1, result = "pacific-rim-frontline"},
    max_health = 2000,
    dying_explosion = "pacific-rim-frontline-explosion",
    corpse = "pacific-rim-frontline-remnants",
    random_corpse_variation = true,
    collision_box = {{-2.4, -2.4}, {2.4, 2.4}},
    selection_box = {{-2.5, -2.5}, {2.5, 2.5}},
    inventory_size = 48,
    picture = {layers = {
      {filename = graphics .. "frontline.png", width = 512, height = 512, scale = 0.3125},
      door("frontline-gate.png"),
    }},
  },
})

local core = table.deepcopy(data.raw["assembling-machine"]["assembling-machine-2"])
core.name = "pacific-rim-deployer"
core.icon = "__pacific-rim__/graphics/icons/frontline.png"
core.flags = {"placeable-off-grid", "not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable"}
core.hidden = true
core.minable = nil
-- 只有前线本体负责爆炸和残骸，内部部署机不沿用组装机的死亡效果。
core.dying_explosion = nil
core.dying_trigger_effect = nil
core.corpse = nil
core.next_upgrade = nil
core.fast_replaceable_group = nil
core.collision_mask = {layers = {}}
core.selectable_in_game = false
core.graphics_set = nil
core.fluid_boxes = nil
core.crafting_categories = {"pacific-rim-deployment"}
core.fixed_recipe = "pacific-rim-deployment"
core.crafting_speed = 1
core.energy_usage = "150kW"
core.module_slots = 2
core.allowed_effects = {"speed", "consumption", "pollution"}
core.allowed_module_categories = {
  data.raw.module["speed-module"].category,
  data.raw.module["efficiency-module"].category,
}
-- 使用部署机的实际工作状态控制循环声，断电或等待空间时不继续空转。
core.working_sound = sounds.work
data:extend({core, sounds.door("gate"), sounds.door("lock")})

-- 静止时只画关门的第一帧。运行时由生产进度指定覆盖层的帧号。
local gate = door("frontline-gate.png")
gate.type, gate.name = "animation", "pacific-rim-gate"
gate.frame_count, gate.line_length = bay.gate_frames, 8
local blocked = door("frontline-blocked.png")
blocked.type, blocked.name = "animation", "pacific-rim-blocked"
data:extend({
  gate, blocked,
  {
    type = "animation", name = "pacific-rim-work", filename = graphics .. "frontline-work.png",
    width = 320, height = 320, scale = 0.5, frame_count = bay.work_frames, line_length = 4,
  },
})
for _, model in ipairs({"gpt", "claude", "deepseek"}) do
  data:extend({{
    type = "animation", name = "pacific-rim-exit-" .. model,
    filename = graphics .. model .. "-mech.png", y = 4 * bay.walk_size,
    width = bay.walk_size, height = bay.walk_size, scale = bay.walk_scale,
    frame_count = bay.walk_frames, line_length = bay.walk_frames,
  }})
end

-- 从同一原型复制帧布局、偏移和缩放。发光层的亮度和帧号由运行时设置。
local function light_animation(name, stem)
  local animation = table.deepcopy(data.raw.animation["pacific-rim-" .. name])
  animation.name = animation.name .. "-light"
  animation.filename = graphics .. stem .. "-light.png"
  data:extend({animation})
end

for _, phase in ipairs({"work", "gate", "blocked"}) do
  light_animation(phase, "frontline-" .. phase)
end
for _, model in ipairs({"gpt", "claude", "deepseek"}) do
  light_animation("exit-" .. model, model .. "-mech")
end
for _, stem in ipairs({"frontline-coils", "frontline-signal", "beam", "pool"}) do
  local building = stem == "frontline-coils" or stem == "frontline-signal"
  local size = building and 512 or 256
  data:extend({{
    type = "sprite", name = "pacific-rim-" .. stem .. "-light",
    filename = graphics .. stem .. "-light.png",
    width = size, height = size, scale = building and 0.3125 or 1,
  }})
end
