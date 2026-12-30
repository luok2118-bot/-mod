local upgrades = require("upgrades")
local sounds = require("prototypes.sounds")
local balance = require("prototypes.balance")
local bay = require("bay")
-- 三种机甲单位：使用原生寻路和武器，由小队统一调度。
local function gun_attack(gun, magazine)
  local attack = table.deepcopy(data.raw.gun[gun].attack_parameters)
  attack.ammo_type = table.deepcopy(data.raw.ammo[magazine].ammo_type)
  return attack
end

local function mech(model, attack, collision_half, weapon, chassis)
  local name = upgrades.name(model, weapon, chassis)
  local stats = upgrades.stats(model, balance[model], weapon, chassis)
  local variant = weapon + chassis > 0
  attack.range, attack.cooldown = stats.range, stats.cooldown
  attack.damage_modifier = (attack.damage_modifier or 1) * stats.damage
  local ranged = model ~= "gpt"
  -- 到射程边界就交给面向目标的射击状态。若仍要求多走两三格才接管，
  -- 制动后的低速步态可能停在两种状态之间，已接到攻击命令却一直不开火。
  local spacing = model == "claude" and 14 or 25
  attack.min_attack_distance = stats.range
  attack.sound, attack.cyclic_sound = sounds.attack[model], nil
  -- 步态由移动距离推进，攻击按机甲武器的冷却时间播放一轮。
  local run = {layers = {bay.layers(model, false, 1)}}
  attack.animation = {layers = {bay.layers(model, true, bay.attack_frames[model] / attack.cooldown)}}
  return {
    type = "unit",
    name = name,
    hidden = variant,
    localised_name = variant and {"pacific-rim.unit-rank", {"entity-name." .. upgrades.name(model, 0, 0)}, tostring(weapon), tostring(chassis)} or nil,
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
    -- 空地的长路段由引擎直接朝路点转向。保留近身分离，避免左右相邻的
    -- 两列持续推开对方；远处的汇流和追尾已由小队调速处理。
    steering = {
      force_unit_fuzzy_goto_behavior = true,
      move = {radius = 0.8, separation_factor = 0.42, separation_force = 0.004},
      stay = {radius = 0.9, separation_factor = 0.4, separation_force = 0.003},
    },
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
        max_distance = stats.range, ideal_distance = spacing, ideal_distance_tolerance = 1.5,
        ideal_distance_variance = 0, ideal_distance_importance = 1,
        ideal_distance_importance_variance = 0, face_target = true,
      } or nil,
    },
  }
end

-- 以原生飞行实体承载位移、仇恨和伤害。只在落地后恢复地面武器，避免
-- 战斗机器人自行索敌。动作、投影、双脚喷焰由 flight.lua 按真实位置挂接。
local blank = {filename="__core__/graphics/empty.png", width=1, height=1, direction_count=1}
local function register(unit)
  local air = {
    type="combat-robot", name=unit.name.."-air", hidden=true,
    localised_name=unit.localised_name or {"entity-name."..unit.name},
    icon=unit.icon, icon_size=unit.icon_size,
    flags={"placeable-player","player-creation","placeable-off-grid","not-flammable","not-repairable"},
    max_health=unit.max_health, resistances=table.deepcopy(unit.resistances), healing_per_tick=0,
    corpse=unit.corpse, random_corpse_variation=true, is_military_target=true,
    collision_box={{0,0},{0,0}}, collision_mask={layers={}},
    selection_box={{-1.05,-5.4},{1.05,.35}},
    speed=0, friction=0, follows_player=false, time_to_live=3600,
    idle=blank, in_motion=blank, shadow_idle=blank, shadow_in_motion=blank,
    attack_parameters={type="projectile", ammo_category="bullet", cooldown=60, range=0,
      ammo_type={action={type="direct", action_delivery={type="instant"}}}},
  }
  data:extend({unit,air})
end

for weapon = 0, #upgrades.branches[1] do
  for chassis = 0, #upgrades.branches[2] do
    register(mech("gpt", table.deepcopy(data.raw.unit["medium-biter"].attack_parameters), 0.5, weapon, chassis))
    register(mech("claude", gun_attack("submachine-gun", "firearm-magazine"), 0.4, weapon, chassis))
    register(mech("deepseek", gun_attack("rocket-launcher", "rocket"), 0.4, weapon, chassis))
  end
end

-- 主体中部的独立状态灯允许逐台按血量调色，武器闪光仍跟随原生攻击帧。
data:extend({{
  type = "sprite", name = "pacific-rim-pilot-light",
  filename = "__pacific-rim__/graphics/entity/pilot-light.png",
  width = 96, height = 96, scale = bay.walk_scale,
}})
