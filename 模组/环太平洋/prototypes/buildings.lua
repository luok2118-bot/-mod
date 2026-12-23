-- 前线：大型友方建筑，作为机甲的集结地与出发点。点击打开自定义 GUI（见 control.lua）。
data:extend({
  {
    type = "container",
    name = "pacific-rim-frontline",
    icon = "__pacific-rim__/graphics/icons/frontline.png",
    icon_size = 64,
    flags = {"placeable-neutral", "placeable-player", "player-creation"},
    minable = {mining_time = 1, result = "pacific-rim-frontline"},
    max_health = 2000,
    collision_box = {{-2.4, -2.4}, {2.4, 2.4}},
    selection_box = {{-2.5, -2.5}, {2.5, 2.5}},
    inventory_size = 48,
    picture = {
      filename = "__pacific-rim__/graphics/entity/frontline.png",
      width = 512,
      height = 512,
      scale = 0.3125,
      shift = {0, 0},
    },
  },
})

local core = table.deepcopy(data.raw["assembling-machine"]["assembling-machine-2"])
core.name = "pacific-rim-deployer"
core.icon = "__pacific-rim__/graphics/icons/frontline.png"
core.flags = {"placeable-off-grid", "not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable"}
core.hidden = true
core.minable = nil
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
data:extend({core})
