local c = require("nct_config")
local copy = table.deepcopy
local original = data.raw.thruster.thruster
local original_item = data.raw.item.thruster
local rocket = data.raw.item["rocket-fuel"]
local graphics = "__NauvisCartridgeThruster__/graphics/"
local engine_icon = graphics .. "icons/thruster.png"
local cartridge_icon = graphics .. "icons/cartridge.png"

-- 原型阶段的本地化参数须为字符串，运行时计算仍使用数值。
local percent, seconds = tostring(c.percent), tostring(c.seconds)
local engine_description = {"nct.drive-info", percent, seconds}
local pack_description = {"nct.pack-info", seconds}

-- 完整继承本机推进器的机身、工作灯、尾焰、烟雾、音效和受损效果。
-- 不改 graphics_set 的帧数、播放速度、图层或位置，避免与喷口错位。
local drive = copy(original)
drive.name = c.engine
drive.icons = nil
drive.icon = engine_icon
drive.icon_size = 128
drive.localised_name = {"entity-name." .. c.engine}
drive.localised_description = engine_description
drive.minable = {mining_time = 0.1, result = c.engine}
drive.placeable_by = {item = c.engine, count = 1}
drive.next_upgrade = nil
drive.fast_replaceable_group = nil
drive.factoriopedia_simulation = nil
drive.factoriopedia_alternative = nil

-- 封闭两个液槽，相邻推进器也不互通。原版管口的连接图层不会被激活。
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

-- Alt 模式的独立状态牌。四行分别对应待命、供料、无备匣和缺料。
for row, key in ipairs({"idle", "flying", "last", "empty"}) do
  data:extend({{
    type = "sprite", name = "nct-indicator-" .. key,
    filename = graphics .. "entity/indicator.png",
    width = 88, height = 32, x = 0, y = (row - 1) * 32
  }})
end

local item = copy(original_item)
item.name = c.engine
item.icons = nil
item.icon = engine_icon
item.icon_size = 128
item.pictures = nil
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
  icon = cartridge_icon,
  icon_size = 128,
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
  icon = engine_icon,
  icon_size = 128,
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
  icon = cartridge_icon,
  icon_size = 128,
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
  icon = graphics .. "technology/propulsion.png",
  icon_size = 256,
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

require("nct_power")
