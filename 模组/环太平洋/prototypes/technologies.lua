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
