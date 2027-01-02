local c = require("nct_config")
local art = "__NauvisCartridgeThruster__/graphics/"
local entity = art .. "entity/"
local machine_icon = art .. "icons/generator.png"
local cell_icon = art .. "icons/power-cell.png"
local turbine = data.raw.generator["steam-turbine"]
local base = data.raw.item.thruster
local legacy = mods.base:match("^2%.0%.")

-- 独立燃料类别，避免锅炉、机械臂和发电机误用彼此的燃料。
local cell = {
  type = "item", name = c.cell, icon = cell_icon, icon_size = 128,
  localised_description = {"nct.cell-info"},
  subgroup = base.subgroup, order = base.order .. "-d[nct]",
  fuel_value = (c.cell_joules / 1000000) .. "MJ", stack_size = 50, weight = 20 * kg
}
if legacy then cell.fuel_category = c.category else cell.fuel_categories = {c.category} end
local item = {
  type = "item", name = c.generator, icon = machine_icon, icon_size = 128,
  localised_description = {"nct.generator-info"}, place_result = c.generator,
  subgroup = base.subgroup, order = base.order .. "-c[nct]",
  stack_size = 5, weight = 200 * kg
}

-- 底座和投影只存一帧，转子独立播放。工作状态由引擎驱动，无需 Lua 逐帧渲染。
local function animation(active)
  local frames = active and 64 or 1
  return {layers = {
    {filename = entity .. "shadow.png", width = 228, height = 152, scale = 0.5,
     draw_as_shadow = true, shift = {0.45, 0.36}, repeat_count = 64},
    {filename = entity .. "cabinet.png", width = 200, height = 212, scale = 0.5,
     repeat_count = 64},
    {filename = entity .. "rotor.png", width = 80, height = 80, scale = 0.5,
     frame_count = frames, repeat_count = active and 1 or 64, line_length = active and 8 or 1, shift = {0, -0.25}}
  }}
end
local generator = {
  type = "burner-generator", name = c.generator,
  icon = machine_icon, icon_size = 128, localised_description = {"nct.generator-info"},
  flags = {"placeable-neutral", "placeable-player", "player-creation", "not-rotatable"},
  max_health = 500, max_power_output = "5MW",
  minable = {mining_time = 0.3, result = c.generator},
  collision_box = {{-1.35, -1.35}, {1.35, 1.35}},
  selection_box = {{-1.5, -1.5}, {1.5, 1.5}},
  surface_conditions = {{property = "gravity", min = 0, max = 0}, {property = "pressure", max = 0}},
  energy_source = {type = "electric", usage_priority = "secondary-output"},
  burner = {type = "burner", fuel_categories = {c.category}, fuel_inventory_size = 1, effectivity = 1},
  animation = animation(true), idle_animation = animation(false),
  perceived_performance = {minimum = 0.25, performance_to_activity_rate = 1.0},
  working_sound = table.deepcopy(turbine.working_sound),
  open_sound = turbine.open_sound, close_sound = turbine.close_sound,
  dying_explosion = turbine.dying_explosion, corpse = "accumulator-remnants",
  damaged_trigger_effect = turbine.damaged_trigger_effect, impact_category = "metal"
}
local make_cell = {
  type = "recipe", name = c.cell, icon = cell_icon, icon_size = 128,
  localised_description = cell.localised_description,
  energy_required = 4, enabled = false, auto_recycle = false, allow_productivity = false,
  surface_conditions = {{property = "gravity", min = 1}},
  ingredients = {
    {type = "item", name = "rocket-fuel", amount = 1},
    {type = "item", name = "battery", amount = 1},
    {type = "item", name = "steel-plate", amount = 1}
  },
  results = {{type = "item", name = c.cell, amount = 1}},
  crafting_machine_tint = {
    primary = {r = 0.12, g = 0.85, b = 0.79, a = 1},
    secondary = {r = 1, g = 0.63, b = 0.09, a = 1}
  }
}
if legacy then make_cell.category = "chemistry" else make_cell.categories = {"chemistry"} end
local make_generator = {
  type = "recipe", name = c.generator, icon = machine_icon, icon_size = 128,
  localised_description = item.localised_description, enabled = false, allow_productivity = false,
  energy_required = 15,
  ingredients = {
    {type = "item", name = "steam-turbine", amount = 1},
    {type = "item", name = "accumulator", amount = 5},
    {type = "item", name = "electric-engine-unit", amount = 10},
    {type = "item", name = "processing-unit", amount = 5},
    {type = "item", name = "steel-plate", amount = 10}
  },
  results = {{type = "item", name = c.generator, amount = 1}}
}
local research = {
  type = "technology", name = c.power_tech, icon = art .. "technology/power.png", icon_size = 256,
  localised_description = {"nct.power-research"},
  prerequisites = {c.technology, "electric-energy-accumulators", "nuclear-power", "electric-engine"},
  effects = {{type = "unlock-recipe", recipe = c.cell}, {type = "unlock-recipe", recipe = c.generator}},
  unit = {count = 150, time = 30, ingredients = {
    {"automation-science-pack", 1}, {"logistic-science-pack", 1},
    {"chemical-science-pack", 1}, {"space-science-pack", 1}
  }}
}
data:extend({
  {type = "fuel-category", name = c.category},
  {type = "sprite", name = "nct-indicator-full", filename = entity .. "full.png", width = 88, height = 32},
  cell, item, generator, make_cell, make_generator, research
})
