-- 三种机甲单位：复用原版 unit 的 AI 与寻路机制（unit group），由 control.lua 生成并指挥。
local function mech_animation(filename)
  return {
    filename = "__pacific-rim__/graphics/entity/" .. filename,
    priority = "high",
    width = 48,
    height = 48,
    frame_count = 1,
    direction_count = 8,
    animation_speed = 0.5,
    scale = 1,
    shift = {0, 0},
  }
end

local function gun_attack(gun, magazine)
  local attack = table.deepcopy(data.raw.gun[gun].attack_parameters)
  attack.ammo_type = table.deepcopy(data.raw.ammo[magazine].ammo_type)
  return attack
end

local function mech(name, icon, animation_file, max_health, speed, attack, collision_half)
  local animation = mech_animation(animation_file)
  attack.animation = animation
  return {
    type = "unit",
    name = name,
    icon = "__pacific-rim__/graphics/icons/" .. icon,
    icon_size = 64,
    flags = {"placeable-hostile", "placeable-neutral", "player-creation", "not-flammable"},
    max_health = max_health,
    collision_box = {{-collision_half, -collision_half}, {collision_half, collision_half}},
    selection_box = {{-collision_half - 0.2, -collision_half - 0.3}, {collision_half + 0.2, collision_half + 0.1}},
    healing_per_tick = 0,
    attack_parameters = attack,
    vision_distance = 30,
    movement_speed = speed,
    distance_per_frame = 0.05,
    pollution_to_join_attack = 0,
    distraction_cooldown = 300,
    run_animation = animation,
    ai_settings = {
      destroy_when_commands_finished = false,
      require_command = true,
    },
  }
end

data:extend({
  -- GPT：近战，高血量
  mech(
    "pacific-rim-gpt-mech",
    "gpt.png",
    "gpt-mech.png",
    350,
    0.22,
    table.deepcopy(data.raw.unit["medium-biter"].attack_parameters),
    0.5
  ),
  -- CLAUDE：机枪，中距离持续输出
  mech(
    "pacific-rim-claude-mech",
    "claude.png",
    "claude-mech.png",
    200,
    0.20,
    gun_attack("submachine-gun", "firearm-magazine"),
    0.4
  ),
  -- DEEPSEEK：导弹，远程高伤害
  mech(
    "pacific-rim-deepseek-mech",
    "deepseek.png",
    "deepseek-mech.png",
    150,
    0.18,
    gun_attack("rocket-launcher", "rocket"),
    0.4
  ),
})
