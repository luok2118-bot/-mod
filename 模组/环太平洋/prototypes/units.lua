local upgrades = require("upgrades")
local sounds = require("prototypes.sounds")
local balance = require("prototypes.balance")
local bay = require("bay")
-- 三种机甲单位：使用原生寻路和武器，由小队统一调度。
local function mech_animation(stem, size, frames, rate)
  local base = {
    filename = "__pacific-rim__/graphics/entity/" .. stem .. ".png",
    priority = "high",
    width = size,
    height = size,
    frame_count = frames,
    line_length = frames, -- 从北开始顺时针，每行一个方向
    direction_count = 8,
    animation_speed = rate,
    scale = bay.walk_scale,
    shift = {0, bay.shift},
  }
  -- 同一组方向、步幅和攻击时序，避免独立播放时灯位滑动。
  local light = table.deepcopy(base)
  light.filename = "__pacific-rim__/graphics/entity/" .. stem .. "-light.png"
  light.draw_as_light = true
  return {layers = {base, light}}
end

local function gun_attack(gun, magazine)
  local attack = table.deepcopy(data.raw.gun[gun].attack_parameters)
  attack.ammo_type = table.deepcopy(data.raw.ammo[magazine].ammo_type)
  return attack
end

local function mech(model, attack_frames, attack, collision_half, weapon, chassis)
  local name = upgrades.name(model, weapon, chassis)
  local stats = upgrades.stats(model, balance[model], weapon, chassis)
  local variant = weapon + chassis > 0
  attack.range, attack.cooldown = stats.range, stats.cooldown
  attack.damage_modifier = (attack.damage_modifier or 1) * stats.damage
  local ranged = model ~= "gpt"
  -- 只在敌人逼近时才横移，始终朝向交火目标。射程外不做随机走位。
  local spacing = model == "claude" and 5 or 8
  attack.min_attack_distance = stats.range
  attack.sound, attack.cyclic_sound = sounds.attack[model], nil
  -- 步态由移动距离推进，攻击按机甲武器的冷却时间播放一轮。
  local run = mech_animation(model .. "-mech", bay.walk_size, bay.walk_frames, 1)
  attack.animation = mech_animation(model .. "-attack", 192, attack_frames, attack_frames / attack.cooldown)
  return {
    type = "unit",
    name = name,
    hidden = variant,
    localised_name = variant and {"pacific-rim.unit-rank", {"entity-name." .. upgrades.name(model, 0, 0)}, weapon, chassis} or nil,
    icon = "__pacific-rim__/graphics/icons/" .. model .. ".png",
    icon_size = 64,
    flags = {"placeable-player", "player-creation", "not-flammable", "not-repairable"},
    max_health = stats.health,
    resistances = {
      {type = "physical", decrease = stats.physical, percent = stats.percent},
      {type = "acid", percent = stats.acid},
    },
    walking_sound = sounds.step(model),
    -- 左右脚分别在两段支撑期开始时落地，同类声音由原生聚合限流。
    running_sound_animation_positions = {1, 1 + bay.walk_frames / 2},
    corpse = "pacific-rim-" .. model .. "-remnants",
    random_corpse_variation = true,
    collision_box = {{-collision_half, -collision_half}, {collision_half, collision_half}},
    -- 只放大外甲和选框。保留脚底通行宽度，旧厂区的单格通道仍能通过。
    selection_box = {{-1.05, -2.4}, {1.05, 0.35}},
    healing_per_tick = 0,
    attack_parameters = attack,
    vision_distance = 30,
    movement_speed = stats.speed,
    distance_per_frame = 2 * bay.step / bay.walk_frames,
    rotation_speed = 0.0125,
    has_belt_immunity = true,
    can_open_gates = true,
    affected_by_tiles = false,
    move_while_shooting = ranged,
    min_pursue_time = 0,
    max_pursue_distance = 48,
    distraction_cooldown = 300,
    run_animation = run,
    ai_settings = {
      destroy_when_commands_fail = false,
      allow_try_return_to_spawner = false,
      join_attacks = false,
      path_resolution_modifier = 1,
      strafe_settings = ranged and {
        max_distance = spacing + 2, ideal_distance = spacing, ideal_distance_tolerance = 1.5,
        ideal_distance_variance = 0, ideal_distance_importance = 1,
        ideal_distance_importance_variance = 0, face_target = true,
      } or nil,
    },
  }
end

-- 共用碰撞、残骸、贴图和声音。保留原版编号，使旧存档中的实体不需要重建。
for weapon = 0, #upgrades.branches[1] do
  for chassis = 0, #upgrades.branches[2] do
    data:extend({
      mech("gpt", 12, table.deepcopy(data.raw.unit["medium-biter"].attack_parameters), 0.5, weapon, chassis),
      mech("claude", 6, gun_attack("submachine-gun", "firearm-magazine"), 0.4, weapon, chassis),
      mech("deepseek", 16, gun_attack("rocket-launcher", "rocket"), 0.4, weapon, chassis),
    })
  end
end

-- 主体中部的独立状态灯允许逐台按血量调色，武器闪光仍跟随原生攻击帧。
data:extend({{
  type = "sprite", name = "pacific-rim-pilot-light",
  filename = "__pacific-rim__/graphics/entity/pilot-light.png",
  width = 96, height = 96, scale = bay.walk_scale,
}})
