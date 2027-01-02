local c = require("nct_config")
local copy = table.deepcopy
local original = data.raw.thruster.thruster
local original_item = data.raw.item.thruster
local rocket = data.raw.item["rocket-fuel"]
local tint = {r = 0.54, g = 0.93, b = 1, a = 1}
local warm = {r = 1, g = 0.84, b = 0.55, a = 1}

-- 图标和动画引用玩家本机已安装的游戏资源。
local engine_icons = {
  {icon = "__space-age__/graphics/icons/thruster.png", icon_size = 64, tint = tint},
  {icon = "__base__/graphics/icons/rocket-fuel.png", icon_size = 64, scale = 0.25, shift = {8, 8}}
}
local cartridge_icons = {
  {icon = "__base__/graphics/icons/rocket-fuel.png", icon_size = 64, tint = warm},
  {icon = "__space-age__/graphics/icons/thruster.png", icon_size = 64, scale = 0.26, shift = {8, 8}, tint = tint}
}
-- 原型阶段的本地化参数须为字符串，运行时计算仍使用数值。
local percent, seconds = tostring(c.percent), tostring(c.seconds)
local engine_description = {"nct.drive-info", percent, seconds}
local pack_description = {"nct.pack-info", seconds}

local drive = copy(original)
drive.name = c.engine
drive.icon = nil
drive.icons = copy(engine_icons)
drive.localised_name = {"entity-name." .. c.engine}
drive.localised_description = engine_description
drive.minable = {mining_time = 0.1, result = c.engine}
drive.placeable_by = {item = c.engine, count = 1}
drive.next_upgrade = nil
drive.fast_replaceable_group = nil
drive.factoriopedia_simulation = nil
drive.factoriopedia_alternative = nil

-- 封闭两个液槽，相邻推进器也不互通。保留原版放置限制、受损效果、尾焰、灯光、音效和平台控制。
local max_level = 5
for _, quality in pairs(data.raw.quality or {}) do
  max_level = math.max(max_level, quality.level or 0)
end
local capacity = c.charge(max_level) + math.ceil((c.step + 2) * c.multiplier(max_level))
local function chamber(fluid)
  return {
    filter = fluid,
    production_type = "input",
    volume = capacity,
    draw_only_when_connected = true,
    pipe_connections = {}
  }
end
drive.fuel_fluid_box = chamber(c.fuel)
drive.oxidizer_fluid_box = chamber(c.oxidizer)

-- 原版满推时每个液槽每刻消耗 2 单位，效率为 0.51。固定效率和流量，使推力不随余量变化。
local efficiency = 2 * 0.51 * c.percent / 100
drive.min_performance = {fluid_volume = 0.1, fluid_usage = 1, effectivity = efficiency}
drive.max_performance = {fluid_volume = 0.8, fluid_usage = 1, effectivity = efficiency}
local body = drive.graphics_set and drive.graphics_set.animation
if body and not body.layers then
  body.tint = {r = 0.67, g = 0.93, b = 1, a = 1}
end

local item = copy(original_item)
item.name = c.engine
item.icon = nil
item.icons = copy(engine_icons)
item.localised_name = {"entity-name." .. c.engine}
item.localised_description = engine_description
item.place_result = c.engine
item.order = (original_item.order or "f[thruster]") .. "-a[nct]"
item.weight = 200 * kg
item.stack_size = 10

-- 燃料匣不属于化学燃料，普通燃烧设备无法使用。
local pack = {
  type = "item",
  name = c.cartridge,
  icons = copy(cartridge_icons),
  localised_description = pack_description,
  subgroup = item.subgroup,
  order = (original_item.order or "f[thruster]") .. "-b[nct]",
  stack_size = 50,
  weight = 20 * kg,
  inventory_move_sound = copy(rocket.inventory_move_sound),
  pick_sound = copy(rocket.pick_sound),
  drop_sound = copy(rocket.drop_sound)
}

local drive_recipe = {
  type = "recipe",
  name = c.engine,
  enabled = false,
  localised_name = item.localised_name,
  localised_description = engine_description,
  energy_required = 8,
  ingredients = {
    {type = "item", name = "thruster", amount = 1},
    {type = "item", name = "pump", amount = 2},
    {type = "item", name = "processing-unit", amount = 5}
  },
  results = {{type = "item", name = c.engine, amount = 1}},
  allow_productivity = false
}

local pack_recipe = {
  type = "recipe",
  name = c.cartridge,
  enabled = false,
  localised_name = {"item-name." .. c.cartridge},
  localised_description = pack_description,
  energy_required = 4,
  ingredients = {
    {type = "item", name = "rocket-fuel", amount = 1},
    {type = "item", name = "explosives", amount = 2},
    {type = "item", name = "steel-plate", amount = 1}
  },
  results = {{type = "item", name = c.cartridge, amount = 1}},
  surface_conditions = {{property = "gravity", min = 1}},
  allow_productivity = false,
  auto_recycle = false,
  crafting_machine_tint = {
    primary = {r = 0.15, g = 0.76, b = 0.92, a = 1},
    secondary = {r = 0.97, g = 0.72, b = 0.25, a = 1},
    tertiary = {r = 0.44, g = 0.83, b = 1, a = 0.65},
    quaternary = {r = 0.28, g = 0.5, b = 0.6, a = 0.7}
  }
}
if mods.base:match("^2%.0%.") then
  pack_recipe.category = "chemistry"
else
  pack_recipe.categories = {"chemistry"}
end

local research = {
  type = "technology",
  name = c.technology,
  icons = {
    {icon = "__space-age__/graphics/technology/space-platform-thruster.png", icon_size = 256, tint = tint},
    {icon = "__base__/graphics/technology/rocket-fuel.png", icon_size = 256, scale = 0.24, shift = {32, 32}}
  },
  localised_description = {"nct.research-info", percent, seconds},
  prerequisites = {"space-platform-thruster", "explosives", "fluid-handling"},
  effects = {
    {type = "unlock-recipe", recipe = c.engine},
    {type = "unlock-recipe", recipe = c.cartridge}
  },
  unit = {
    count = 150,
    time = 30,
    ingredients = {
      {"automation-science-pack", 1}, {"logistic-science-pack", 1},
      {"chemical-science-pack", 1}, {"space-science-pack", 1}
    }
  }
}
data:extend({drive, item, pack, drive_recipe, pack_recipe, research})
