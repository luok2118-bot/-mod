-- 科技：解锁前线、三种机甲配方。电磁工厂为原版建筑，不需要本 Mod 解锁。
data:extend({
  {
    type = "technology",
    name = "pacific-rim",
    icon = "__pacific-rim__/graphics/icons/tech.png",
    icon_size = 256,
    effects = {
      {type = "unlock-recipe", recipe = "pacific-rim-frontline"},
      {type = "unlock-recipe", recipe = "pacific-rim-gpt"},
    },
    prerequisites = {"electromagnetic-plant", "military", "logistic-science-pack"},
    unit = {
      count = 50,
      ingredients = {
        {"automation-science-pack", 1},
        {"logistic-science-pack", 1},
        {"military-science-pack", 1},
      },
      time = 30,
    },
  },
  {
    type = "technology",
    name = "pacific-rim-claude",
    icon = "__pacific-rim__/graphics/icons/tech-claude.png",
    icon_size = 256,
    effects = {
      {type = "unlock-recipe", recipe = "pacific-rim-claude"},
    },
    prerequisites = {"electromagnetic-plant", "pacific-rim"},
    unit = {
      count = 75,
      ingredients = {
        {"automation-science-pack", 1},
        {"logistic-science-pack", 1},
        {"military-science-pack", 2},
      },
      time = 30,
    },
  },
  {
    type = "technology",
    name = "pacific-rim-deepseek",
    icon = "__pacific-rim__/graphics/icons/tech-deepseek.png",
    icon_size = 256,
    effects = {
      {type = "unlock-recipe", recipe = "pacific-rim-deepseek"},
    },
    prerequisites = {"electromagnetic-plant", "pacific-rim", "military-2"},
    unit = {
      count = 100,
      ingredients = {
        {"automation-science-pack", 1},
        {"logistic-science-pack", 1},
        {"military-science-pack", 2},
        {"chemical-science-pack", 1},
      },
      time = 30,
    },
  },
})

-- 效果由部署时选择的机甲原型实现，避免改动同阵营玩家、炮塔和其他模组的武器。
local upgrades = require("upgrades")
local cost = {150, 250, 400, 600}
local badges = {impact = "firearm-magazine", cycle = "submachine-gun", armor = "steel-plate", drive = "speed-module"}
for branch_index, branch in ipairs(upgrades.branches) do
  for rank, id in ipairs(branch) do
    local name = "pacific-rim-" .. id
    local main = branch_index == 1 and "tech-claude" or "tech"
    local badge = badges[id:match("^%a+")]
    local pre = {rank == 1 and "pacific-rim" or "pacific-rim-" .. branch[rank - 1]}
    if rank == 3 then
      pre[#pre + 1] = "pacific-rim-claude"
      pre[#pre + 1] = "pacific-rim-deepseek"
    end
    local packs = {{"automation-science-pack", 1}, {"logistic-science-pack", 1},
      {"military-science-pack", 1}, {"chemical-science-pack", 1}}
    if rank >= 3 then packs[#packs + 1] = {"space-science-pack", 1} end
    data:extend({{
      type = "technology", name = name, prerequisites = pre,
      icons = {
        {icon = "__pacific-rim__/graphics/icons/" .. main .. ".png", icon_size = 256},
        {icon = "__base__/graphics/icons/" .. badge .. ".png", icon_size = 64, scale = 0.92, shift = {32, 32}},
      },
      unit = {count = cost[rank], time = 30, ingredients = packs},
      effects = {{type = "nothing", effect_description = {"pacific-rim.bonus-" .. id}}},
      localised_description = {"pacific-rim.upgrade-description", {"pacific-rim.bonus-" .. id}},
    }})
  end
end

-- 每级只扩充出击名额，武器、装甲和编制仍沿用独立配置。
local capacity = require("capacity")
local costs = {100, 200, 400, 800, 1200}
for rank = 1, #capacity.levels - 1 do
  local packs = {{"automation-science-pack", 1}, {"logistic-science-pack", 1},
    {"military-science-pack", 1}, {"chemical-science-pack", 1}}
  if rank >= 3 then packs[#packs + 1] = {"space-science-pack", 1} end
  local description = {"pacific-rim.command-effect", capacity.levels[rank + 1]}
  data:extend({{
    type = "technology", name = "pacific-rim-command-" .. rank,
    prerequisites = {rank == 1 and "pacific-rim" or "pacific-rim-command-" .. (rank - 1)},
    icons = {
      {icon = "__pacific-rim__/graphics/icons/tech.png", icon_size = 256},
      {icon = "__pacific-rim__/graphics/icons/frontline.png", icon_size = 64, scale = 1, shift = {32, 32}},
    },
    localised_name = {"pacific-rim.command-name", rank},
    localised_description = description,
    effects = {{type = "nothing", effect_description = description}},
    unit = {count = costs[rank], time = 30, ingredients = packs},
  }})
end
