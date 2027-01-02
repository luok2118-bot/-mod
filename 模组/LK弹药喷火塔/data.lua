-- LK弹药喷火塔（原 ammo-flamethrower-turret 0.2.6，LK 个人制作/维护）
--
-- 一台用机械臂装填“火焰弹药”的喷火塔，取代接管道。
--
-- 设计说明：
--  * Factorio 只允许 "ammo" 物品带 ammo_type，喷火塔没法直接吃流体，
--    所以弹药由原版喷火塔能烧的三种流体做成：
--        原油、重油、轻油。
--  * 消耗与伤害和液体喷火塔完全对应：
--        原版液体塔：fluid_consumption = 0.2 / 发
--        -> 10 流体 = 50 发 / 盒
--        原油伤害 3.0，重油 3.15（+5%），轻油 3.3（+10%）。
--    所以 10 流体 + 1 塑料 -> 1 盒 -> 50 发，伤害与那 10 点流体完全一致。
--  * 每盒 1 个塑料是把流体做成固体弹药的小小代价。
--
-- 注意：本模块的 prototype 名字必须与旧版完全一致（flame-ammo-*、
-- ammo-flamethrower-turret 等），否则已有存档里的物品/实体/配方会失效。

local flamer = data.raw["fluid-turret"] and data.raw["fluid-turret"]["flamethrower-turret"]
assert(flamer, "lk-flamethrower-ammo: vanilla flamethrower-turret prototype not found")

local function deep(t)
  return table.deepcopy(t)
end

local AMMO_CATEGORY = "flame-ammo"
local MOD_PREFIX = "__lk-flamethrower-ammo__"

-- 自定义弹药类别：喷火塔和弹药共用
data:extend({
  {
    type = "ammo-category",
    name = AMMO_CATEGORY,
    localised_name = {"ammo-category-name." .. AMMO_CATEGORY}
  }
})

-- 原版火焰喷射流，作为每种流体弹药的模板
local vanilla_stream = data.raw["stream"] and data.raw["stream"]["flamethrower-fire-stream"]
assert(vanilla_stream, "lk-flamethrower-ammo: vanilla flamethrower-fire-stream prototype not found")

-- 递归设置 trigger 表里所有 damage 的数值
local function set_damage_amount(tbl, amount)
  if type(tbl) ~= "table" then return end
  for k, v in pairs(tbl) do
    if k == "damage" and type(v) == "table" and v.amount ~= nil then
      v.amount = amount
    elseif type(v) == "table" then
      set_damage_amount(v, amount)
    end
  end
end

-- 10 流体 -> 1 盒 -> 50 发，正好等于原版每发 0.2 流体
local FLUID_PER_CARTRIDGE = 10
local SHOTS_PER_CARTRIDGE = 50
local PLASTIC_PER_CARTRIDGE = 1

local ammo_defs = {
  { name = "flame-ammo-crude-oil", fluid = "crude-oil", damage = 3.0  },
  { name = "flame-ammo-heavy-oil", fluid = "heavy-oil", damage = 3.15 },
  { name = "flame-ammo-light-oil", fluid = "light-oil", damage = 3.3  }
}

for _, a in ipairs(ammo_defs) do
  local fluid = data.raw.fluid[a.fluid]
  assert(fluid, "lk-flamethrower-ammo: missing fluid " .. a.fluid)

  -- 每种流体一条独立伤害的火焰流
  local stream = deep(vanilla_stream)
  stream.name = "flame-stream-" .. a.name
  set_damage_amount(stream, a.damage)
  data:extend({ stream })

  data:extend({
    {
      type = "ammo",
      name = a.name,
      icon = MOD_PREFIX .. "/graphics/icons/" .. a.name .. ".png",
      icon_size = 64,
      ammo_category = AMMO_CATEGORY,
      ammo_type = {
        action = {
          type = "direct",
          action_delivery = {
            type = "stream",
            stream = stream.name,
            source_offset = {0.15, -0.5}
          }
        }
      },
      magazine_size = SHOTS_PER_CARTRIDGE,
      subgroup = "ammo",
      order = "z[flame-ammo]-" .. a.name,
      stack_size = 100
    }
  })
end

-- 喷火塔本体：弹药炮塔，外观和攻击参数照抄原版液体喷火塔，但用弹药库存代替流体箱
data:extend({
  {
    type = "ammo-turret",
    name = "ammo-flamethrower-turret",
    icon = flamer.icon,
    icon_size = flamer.icon_size or 64,
    flags = {"placeable-player", "player-creation", "building-direction-8-way"},
    minable = {mining_time = 0.5, result = "ammo-flamethrower-turret"},
    fast_replaceable_group = "flamethrower-turret",
    max_health = flamer.max_health,
    corpse = flamer.corpse,
    dying_explosion = flamer.dying_explosion,
    collision_box = deep(flamer.collision_box),
    selection_box = deep(flamer.selection_box),
    rotation_speed = flamer.rotation_speed,
    preparing_speed = flamer.preparing_speed,
    open_sound = flamer.open_sound,
    close_sound = flamer.close_sound,
    preparing_sound = flamer.preparing_sound,
    folding_sound = flamer.folding_sound,
    folding_speed = flamer.folding_speed,
    attacking_speed = flamer.attacking_speed,
    ending_attack_speed = flamer.ending_attack_speed,
    turret_base_has_direction = flamer.turret_base_has_direction,
    resistances = deep(flamer.resistances),

    -- ammo-turret 专有
    inventory_size = 1,
    automated_ammo_count = 10,
    icons_positioning = {
      {inventory_index = defines.inventory.turret_ammo, shift = {0, -0.25}}
    },

    -- 外观照抄原版喷火塔
    folded_animation = deep(flamer.folded_animation),
    preparing_animation = deep(flamer.preparing_animation),
    prepared_animation = deep(flamer.prepared_animation),
    attacking_animation = deep(flamer.attacking_animation),
    ending_attack_animation = deep(flamer.ending_attack_animation),
    folding_animation = deep(flamer.folding_animation),
    graphics_set = deep(flamer.graphics_set),
    gun_animation_render_layer = flamer.gun_animation_render_layer,
    gun_animation_secondary_draw_order = flamer.gun_animation_secondary_draw_order,
    muzzle_animation = deep(flamer.muzzle_animation),
    muzzle_light = deep(flamer.muzzle_light),
    folded_muzzle_animation_shift = deep(flamer.folded_muzzle_animation_shift),
    preparing_muzzle_animation_shift = deep(flamer.preparing_muzzle_animation_shift),
    prepared_muzzle_animation_shift = deep(flamer.prepared_muzzle_animation_shift),
    attacking_muzzle_animation_shift = deep(flamer.attacking_muzzle_animation_shift),
    ending_attack_muzzle_animation_shift = deep(flamer.ending_attack_muzzle_animation_shift),
    folding_muzzle_animation_shift = deep(flamer.folding_muzzle_animation_shift),
    prepare_range = flamer.prepare_range,
    shoot_in_prepare_state = flamer.shoot_in_prepare_state,
    out_of_ammo_alert_icon = deep(flamer.out_of_ammo_alert_icon),

    attack_parameters = {
      type = "stream",
      cooldown = flamer.attack_parameters.cooldown,
      range = flamer.attack_parameters.range,
      min_range = flamer.attack_parameters.min_range,
      turn_range = flamer.attack_parameters.turn_range,
      fire_penalty = flamer.attack_parameters.fire_penalty,
      lead_target_for_projectile_speed = flamer.attack_parameters.lead_target_for_projectile_speed,
      gun_center_shift = deep(flamer.attack_parameters.gun_center_shift),
      gun_barrel_length = flamer.attack_parameters.gun_barrel_length,
      ammo_category = AMMO_CATEGORY,
      cyclic_sound = deep(flamer.attack_parameters.cyclic_sound)
    },
    call_for_help_radius = flamer.call_for_help_radius
  }
})

-- 可建造物品
data:extend({
  {
    type = "item",
    name = "ammo-flamethrower-turret",
    icon = flamer.icon,
    icon_size = flamer.icon_size or 64,
    subgroup = "turret",
    order = "b[turret]-c[flamethrower-turret]-a[ammo]",
    place_result = "ammo-flamethrower-turret",
    stack_size = 50
  }
})

-- 配方
data:extend({
  {
    type = "recipe",
    name = "ammo-flamethrower-turret",
    enabled = false,
    energy_required = 20,
    ingredients = {
      {type = "item", name = "steel-plate", amount = 30},
      {type = "item", name = "iron-gear-wheel", amount = 15},
      {type = "item", name = "pipe", amount = 10},
      {type = "item", name = "engine-unit", amount = 5}
    },
    results = {{type = "item", name = "ammo-flamethrower-turret", amount = 1}}
  }
})

for _, a in ipairs(ammo_defs) do
  data:extend({
    {
      type = "recipe",
      name = a.name,
      enabled = false,
      categories = {"crafting-with-fluid"},
      energy_required = 1,
      ingredients = {
        {type = "fluid", name = a.fluid, amount = FLUID_PER_CARTRIDGE},
        {type = "item", name = "plastic-bar", amount = PLASTIC_PER_CARTRIDGE}
      },
      results = {{type = "item", name = a.name, amount = 1}}
    }
  })
end

-- 科技
data:extend({
  {
    type = "technology",
    name = "ammo-flamethrower-turret",
    icon = MOD_PREFIX .. "/graphics/icons/flame-ammo-light-oil.png",
    icon_size = 64,
    effects = {
      {type = "unlock-recipe", recipe = "ammo-flamethrower-turret"},
      {type = "unlock-recipe", recipe = "flame-ammo-crude-oil"},
      {type = "unlock-recipe", recipe = "flame-ammo-heavy-oil"},
      {type = "unlock-recipe", recipe = "flame-ammo-light-oil"}
    },
    prerequisites = {"flamethrower"},
    unit = {
      count = 100,
      ingredients = {
        {"automation-science-pack", 1},
        {"logistic-science-pack", 1},
        {"military-science-pack", 1}
      },
      time = 30
    }
  }
})
