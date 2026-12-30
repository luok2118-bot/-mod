-- 在仓库根目录用 Lua 5.4 运行。仅模拟本测试用到的接口，不替代游戏内测试。
local root = "模组/环太平洋/"
package.path = root .. "?.lua;" .. package.path
function table.deepcopy(t)
  if type(t) ~= "table" then return t end
  local copy = {}
  for k, v in pairs(t) do copy[k] = table.deepcopy(v) end
  return copy
end

local function weapon(ticks)
  return {attack_parameters = {cooldown = ticks}}
end

data = {raw = {
  ["assembling-machine"] = {["assembling-machine-2"] = {type = "assembling-machine"}},
  unit = {["medium-biter"] = weapon(35)},
  gun = {["submachine-gun"] = weapon(6), ["rocket-launcher"] = weapon(60)},
  ammo = {["firearm-magazine"] = {ammo_type = {}}, rocket = {ammo_type = {}}},
  module = {["speed-module"] = {category = "speed"}, ["efficiency-module"] = {category = "efficiency"}},
  explosion = {explosion = {}},
}}
function data:extend(list)
  for _, prototype in ipairs(list) do
    local kind, name = prototype.type, prototype.name
    self.raw[kind] = self.raw[kind] or {}
    assert(not self.raw[kind][name], "重复原型 " .. name)
    self.raw[kind][name] = prototype
  end
end
require("data")
require("data-final-fixes")
local prefix = "pacific-rim-"
local models = {"gpt", "claude", "deepseek"}
for i = 1, 5 do assert(not data.raw.technology[prefix .. "command-" .. i]) end
local function recipe(name, category)
  local r = assert(data.raw.recipe[prefix .. name])
  assert(not r.category and #r.categories == 1 and r.categories[1] == category, r.name)
end
recipe("frontline", "advanced-crafting")
recipe("deployment", prefix .. "deployment")
for _, model in ipairs(models) do
  recipe(model, "electromagnetics")
  local unit = data.raw.unit[prefix .. model .. "-mech"]
  assert(unit.ai_settings.destroy_when_commands_fail == false and not unit.ai_settings.allow_try_return_to_spawner)
  for _, flag in ipairs(unit.flags) do assert(flag ~= "placeable-hostile") end
end
local costs = {gpt = {20, 4, 4}, claude = {16, 4, 20, 8}, deepseek = {16, 8, 4, 8}}
local hp = {gpt = 960, claude = 460, deepseek = 300}
for model, amounts in pairs(costs) do
  local recipe = data.raw.recipe[prefix .. model]
  assert(#recipe.ingredients == #amounts and recipe.results[1].amount == 1)
  for i, amount in ipairs(amounts) do assert(recipe.ingredients[i].amount == amount) end
  local unit = data.raw.unit[prefix .. model .. "-mech"]
  assert(unit.max_health == hp[model] and unit.has_belt_immunity and unit.can_open_gates)
  assert(unit.move_while_shooting == (model ~= "gpt"))
  if model ~= "gpt" then assert(unit.ai_settings.strafe_settings.face_target) end
  assert(#unit.running_sound_animation_positions == 2)
  for _, layer in ipairs(unit.run_animation.layers) do
    assert(layer.frame_count == 48 and layer.direction_count == 64)
    assert(layer.scale == ((layer.draw_as_shadow or layer.draw_as_light) and 1.5 or 0.75))
    assert(layer.frame_count * unit.distance_per_frame == 1.5)
  end
end
print("通过：双倍生命与材料，双脚落地间隔、步幅、射击姿态及通行能力")
do
  local sizes, count = {}, 0
  local attacks = {gpt = 32, claude = 12, deepseek = 64}
  for _, model in ipairs(models) do
    local unit = data.raw.unit[prefix .. model .. "-mech"]
    local walk = unit.run_animation.layers
    for action, layers in ipairs({walk, unit.attack_parameters.animation.layers}) do
      local frames = action == 1 and 48 or attacks[model]
      assert(#layers == 3 and layers[1].draw_as_shadow and layers[3].draw_as_light)
      for _, layer in ipairs(layers) do
        assert(layer.direction_count == 64 and layer.apply_projection == false)
        assert(layer.frame_count == frames and layer.lines_per_file * layer.line_length == frames * 8)
        assert(#layer.filenames == 8)
        for _, name in ipairs(layer.filenames) do
          assert(not sizes[name], name)
          local file = assert(io.open(name:gsub("__pacific%-rim__/", root), "rb"))
          local header = file:read(24)
          file:close()
          assert(header:sub(1, 8) == "\137PNG\r\n\26\n" and header:sub(13, 16) == "IHDR", name)
          local w, h = string.unpack(">I4I4", header, 17)
          assert(w == layer.width * layer.line_length and h == layer.height * layer.lines_per_file, name)
          assert(w <= 8192 and h <= 8192, name)
          sizes[name], count = h, count + 1
        end
      end
    end
    for lane, direction in pairs({[""] = 32, ["-left"] = 41, ["-right"] = 23}) do
      local name = prefix .. "exit-" .. model .. lane
      local layers = data.raw.animation[name].layers
      for i, layer in ipairs({layers[1], layers[2], data.raw.animation[name .. "-light"]}) do
        local height = layer.height * layer.frame_count / layer.line_length
        assert(layer.filename == walk[i].filenames[1 + math.floor(direction / 8)])
        assert(layer.y == direction % 8 * height and layer.y + height <= sizes[layer.filename], name)
      end
    end
  end
  assert(count == 144)
  print("通过：144 张图集的尺寸、方向、帧数、投影和三条出仓路线取帧")
end
do
  local files, count = {}, 0
  local function sheet(layer, rows)
    local path = layer.filename:gsub("__pacific%-rim__/", root)
    if not files[path] then
      local f=assert(io.open(path,"rb"))
      local w,h=string.unpack(">I4I4",f:read(24),17)
      f:close()
      assert(w==layer.width*layer.line_length and h==layer.height*rows,path)
      assert(w<=8192 and h<=8192,path)
      files[path],count=h,count+1
    end
    assert((layer.y or 0)+layer.height*layer.frame_count/layer.line_length<=files[path])
  end
  for _,model in ipairs(models) do
    for dir=0,63 do
      for _,suffix in ipairs({"","-shadow","-light"}) do
        local a=assert(data.raw.animation[prefix.."jump-"..model.."-"..dir..suffix])
        assert(a.frame_count==32 and a.line_length==16 and a.y==dir%8*a.height*2)
        assert(a.filename:find(model.."-jump"..suffix.."-"..(1+math.floor(dir/8))..".png",1,true))
        sheet(a,16)
      end
    end
  end
  assert(not data.raw.animation[prefix.."jump-wash"])
  for _,name in ipairs({"vapor","dust","grit","haze"}) do
    local plume=data.raw["trivial-smoke"][prefix.."jump-"..name]
    assert(plume.duration<=75 and plume.fade_away_duration>0 and plume.start_scale<plume.end_scale)
  end
  sheet(data.raw.animation[prefix.."jump-impact"],6)
  sheet(data.raw.animation[prefix.."jump-exhaust"],8)
  assert(count==74)
  print("通过：三机型 64 个方向的起降动作、投影、发光、尾流和落地共 74 张图集")
end
local unlocked = {}
for _, name in ipairs({"pacific-rim", prefix .. "claude", prefix .. "deepseek"}) do
  local technology = data.raw.technology[name]
  for _, item in ipairs(technology.unit.ingredients) do
    assert(#item == 2 and type(item[1]) == "string" and item[2] > 0, name)
  end
  for _, effect in ipairs(technology.effects) do
    assert(data.raw.recipe[effect.recipe].enabled == false)
    unlocked[effect.recipe] = true
  end
end
for _, name in ipairs({"frontline", "gpt", "claude", "deepseek"}) do assert(unlocked[prefix .. name]) end
print("通过：三项科技、四个解锁、五个配方和机甲原型")

local sounds = {}
local function check_sound(sound)
  for _, clip in ipairs(sound.variations or {sound}) do
    local file = clip.filename:gsub("__pacific%-rim__/", root)
    local stream = assert(io.open(file, "rb"))
    assert(stream:read(4) == "OggS", file)
    stream:close()
    assert(clip.volume > 0 and clip.volume <= 1)
    sounds[file] = true
  end
end
for _, model in ipairs(models) do
  local unit = data.raw.unit[prefix .. model .. "-mech"]
  local attack = unit.attack_parameters
  assert(unit.walking_sound.aggregation.max_count == 2)
  assert(attack.sound.aggregation.remove and not attack.cyclic_sound)
  for _, layer in ipairs(attack.animation.layers) do
    assert(math.abs(layer.animation_speed * attack.cooldown - layer.frame_count) < 0.001)
  end
  check_sound(unit.walking_sound)
  check_sound(attack.sound)
  assert(not unit.dying_explosion)
  check_sound(data.raw.explosion[prefix .. model .. "-explosion"].sound)
end
local core = data.raw["assembling-machine"][prefix .. "deployer"]
check_sound(core.working_sound.sound)
check_sound(data.raw.explosion[prefix .. "frontline-explosion"].sound)
for _, cue in ipairs({"gate", "lock"}) do check_sound(data.raw.sound[prefix .. "frontline-" .. cue]) end
for _,cue in ipairs({"lift","land"}) do
  local clip=assert(data.raw.sound[prefix.."jump-"..cue])
  assert(clip.aggregation.max_count==2)
  check_sound(clip)
end
local files = 0
for _ in pairs(sounds) do files = files + 1 end
assert(files == 20)
assert(not data.raw.gun["submachine-gun"].attack_parameters.damage_modifier)
assert(data.raw.gun["rocket-launcher"].attack_parameters.cooldown == 60)
assert(data.raw.unit["medium-biter"].attack_parameters.cooldown == 35)
print("通过：20 个音效文件、并发限制、武器与动画同步、原版武器参数未改变")

local upgrades = require("upgrades")
local function research(force, weapon, chassis)
  for i, branch in ipairs(upgrades.branches) do
    for rank, id in ipairs(branch) do
      local tech = assert(data.raw.technology[prefix .. id])
      assert(tech.prerequisites[1] == (rank == 1 and "pacific-rim" or prefix .. branch[rank - 1]))
      assert(tech.effects[1].type == "nothing" and tech.effects[1].effect_description)
      force.technologies[tech.name] = {researched = rank <= (i == 1 and weapon or chassis)}
    end
  end
end
local team = {technologies = {}}
for weapon = 0, 4 do
  for chassis = 0, 4 do
    research(team, weapon, chassis)
    local w, c = upgrades.levels(team)
    assert(w == weapon and c == chassis)
    for _, model in ipairs(models) do
      local unit = assert(data.raw.unit[upgrades.name(model, w, c)])
      local base = data.raw.unit[upgrades.name(model, 0, 0)]
      local air=assert(data.raw["combat-robot"][unit.name.."-air"])
      assert(air.hidden and air.max_health==unit.max_health and air.corpse==unit.corpse)
      assert(air.attack_parameters.range==0 and air.speed==0 and not air.follows_player)
      assert(air.resistances[1].percent==unit.resistances[1].percent and air.healing_per_tick==0)
      assert(unit.steering.force_unit_fuzzy_goto_behavior)
      assert(unit.steering.move.radius < 1 and unit.steering.move.separation_force > 0)
      if model ~= "gpt" then assert(unit.ai_settings.strafe_settings.max_distance == unit.attack_parameters.range) end
      assert(unit.hidden == (w + c > 0))
      assert(unit.corpse == base.corpse and unit.dying_explosion == base.dying_explosion)
      local attack = unit.attack_parameters
      assert(math.abs(attack.damage_modifier / base.attack_parameters.damage_modifier - 1 - 0.15 * math.ceil(w / 2)) < 0.001)
      local blocked = false
      for _, flag in ipairs(unit.flags) do if flag == "not-repairable" then blocked = true end end
      assert(blocked and unit.healing_per_tick == 0)
      assert(math.abs(unit.movement_speed / base.movement_speed - 1 - 0.10 * math.floor(c / 2)) < 0.001)
      assert(math.abs(unit.max_health - base.max_health * (1 + 0.15 * math.ceil(c / 2))) <= 0.51)
      assert(unit.resistances[2].percent == base.resistances[2].percent + 5 * math.ceil(c / 2))
      if w > 0 then
        local prior = data.raw.unit[upgrades.name(model, w - 1, c)].attack_parameters
        assert((attack.cooldown < prior.cooldown) == (w % 2 == 0))
      end
      for _, layer in ipairs(attack.animation.layers) do
        assert(math.abs(layer.animation_speed * attack.cooldown - layer.frame_count) < 0.001)
      end
    end
  end
end
print("通过：八项前置与升级效果、三机型共 75 种配置及攻击帧同步")

local events = {}
storage = {}
defines = {
  events = setmetatable({}, {__index = function(_, key) return key end}),
  build_check_type = {script = 1}, inventory = {chest = 1}, command = {stop = 1, attack = 2, go_to_location = 3}, distraction = {by_anything = 1, none = 0},
  relative_gui_type = {container_gui = 1}, relative_gui_position = {right = 1},
}
script = {
  on_init = function(fn) events.init = fn end,
  on_configuration_changed = function(fn) events.change = fn end,
  on_event = function(key, fn) events[key] = fn end,
}
commands = {add_command = function(name) assert(name == "pacific-rim-status" or name == "pacific-rim-trace") end}
rendering = {draw_animation = function(t)
  assert(data.raw.animation[t.animation])
  t.valid = true
  t.destroy = function() t.valid = false end
  return t
end}

local widgets = {}
local function widget(t)
  t.valid, t.children, t.style = true, {}, {}
  if t.name then widgets[t.name] = t end
  t.destroy = function() t.valid = false end
  t.add = function(child)
    table.insert(t.children, widget(child))
    return child
  end
  return t
end
local player = {index = 1, gui = {relative = widget({})}}
local inventory, reads = {}, 0
for i, model in ipairs(models) do
  inventory[i] = {name = prefix .. model, count = 50, valid_for_read = true, quality = {name = "normal"}}
end
inventory[1].count = 49
inventory[4] = {name = prefix .. "gpt", count = 0, valid_for_read = false, quality = {name = "rare"}}
inventory.get_contents = function()
  reads = reads + 1
  local contents = {}
  for _, slot in ipairs(inventory) do
    if slot.count > 0 then
      table.insert(contents, {name = slot.name, count = slot.count, quality = slot.quality.name})
    end
  end
  return contents
end

local charts, dropped, units, free_slots, uid = 0, 0, 0, 149, 100
local friendly, enemy, truce = {}, {}, {}
local force = {
  index = 1, technologies = {},
  get_friend = function(other) return other == friendly end,
  get_cease_fire = function(other) return other == truce end,
  chart = function() charts = charts + 1 end,
}
local surface = {valid = true, index = 1, darkness = 0}
prototypes = {entity = setmetatable({}, {__index=function()
  return {collision_box={right_bottom={x=.5,y=.5}},collision_mask={layers={player=true}}}
end})}
surface.find_tiles_filtered = function() return {} end
local front = {
  name = prefix .. "frontline", position = {x = 0, y = 0}, unit_number = 1, surface = surface,
  valid = true, health = 2000, max_health = 2000, force = force, get_inventory = function() return inventory end,
}
local cues = {}
surface.play_sound = function(spec)
  assert(data.raw.sound[spec.path] and spec.position == front.position)
  cues[#cues + 1] = spec.path
end
local function nest(id, x, owner)
  return {valid = true, name = "big-biter", surface = surface, unit_number = id, position = {x = x, y = 0}, force = owner, health = 100}
end
local near, far = nest(10, 75, enemy), nest(11, 600, enemy)
near.type, far.type = "unit-spawner", "unit-spawner"
local scans = 0
local paths = 0
surface.request_path = function(request) paths = paths + 1 return paths end
surface.entity_prototype_collides = function() return false end
surface.find_entities_filtered = function(filter)
  if filter.collision_mask then return {} end
  if filter.name then return {front} end
  if type(filter.type) == "table" then return {} end
  assert(filter.type == "unit-spawner")
  local list = {nest(2, 1, friendly), nest(3, 2, truce), near}
  if not filter.radius or filter.radius >= 600 then
    scans = scans + 1
    table.insert(list, far)
  end
  return list
end
local reserved, check_tick, available = {}, -1, 0
surface.can_place_entity = function(spec)
  if game.tick ~= check_tick then check_tick, available, reserved = game.tick, free_slots, {} end
  local id = spec.position.x .. "/" .. spec.position.y
  assert(not reserved[id], "重复占用出仓点")
  if available == 0 then return false end
  available, reserved[id] = available - 1, true
  return true
end
surface.find_non_colliding_position = function(_, pos)
  if units < free_slots then return pos end
end
surface.spill_item_stack = function(spec) dropped = dropped + spec.stack.count end
surface.create_entity = function(t)
  t.surface, t.valid = surface, true
  if t.name == prefix .. "deployer" then
    t.energy, t.products_finished, t.crafting_progress = 0, 0, 0
    return setmetatable(t, {__newindex = function(obj, key, value)
      assert(key ~= "active", "Factorio 2.1 的 active 只读")
      rawset(obj, key, value)
    end})
  end
  units, uid = units + 1, uid + 1
  t.unit_number, t.commandable, t.health, t.max_health = uid, {}, 100, 100
  t.prototype = prototypes.entity[t.name]
  t.commandable.set_command = function(cmd) t.commandable.command = cmd end
  t.destroy = function() t.valid, units = false, units - 1 end
  return t
end
player.position, player.surface = {x = 0, y = 0}, surface
game = {surfaces = {surface}, forces = {force, enemy, truce, friendly}, connected_players = {player}, tick = 0, get_player = function() return player end}
require("control")
local function tick(n)
  game.tick = n
  events.on_tick{tick = n}
end
events.init()
local fl = storage.frontlines[1]
fl.caps = {gpt = 0, claude = 0, deepseek = 0}
tick(15)
assert(fl.state == "disabled" and reads == 0)
fl.caps = {gpt = 50, claude = 50, deepseek = 50}
fl.state = "too-large"
events.change()
assert(fl.state == "gathering" and not fl.batch)
events.on_gui_opened{entity = front, player_index = 1}
tick(30)
assert(fl.core.disabled_by_script and not fl.batch and inventory[1].count == 49)
assert(widgets["pr-gpt-label"].caption == "1" and not widgets["pr-gpt-plus"].enabled)
inventory[4].valid_for_read, inventory[4].count = true, 1
tick(60)
assert(not fl.core.disabled_by_script and #fl.batch == 4 and #inventory.get_contents() == 0)
assert(widgets["pr-status-label"].caption[1] == "pacific-rim.gui-state-unpowered")
fl.core.energy, fl.core.crafting_progress = 100, 0.5
tick(90)
assert(widgets["pr-progress"].value == 0.5 and fl.phase == "work")
assert(widgets["pr-status-label"].caption[1] == "pacific-rim.gui-state-deploying")
events.on_gui_click{player_index = 1, element = widgets["pr-gpt-minus"]}
assert(fl.caps.gpt == 49 and fl.batch[1].count + fl.batch[2].count == 50)
events.change()
assert(fl.core.crafting_progress == 0.5 and not fl.core.disabled_by_script)
tick(93)
fl.core.crafting_progress = 0.79
tick(96)
tick(99)
assert(#cues == 1 and cues[1] == prefix .. "frontline-gate")
fl.core.crafting_progress = 0.99
tick(102)
assert(#cues == 2 and cues[2] == prefix .. "frontline-lock")
fl.core.products_finished = 1
tick(105)
assert(fl.finished and fl.core.disabled_by_script and units == 0 and not next(storage.robots))
-- 模拟从有容量限制的旧版升级，已扣除的批次必须完整保留。
storage.strength = {[force.index] = 600}
fl.state, fl.retry_at = "capacity", 99999
events.change()
assert(not storage.strength and fl.state == "standby" and fl.finished and #fl.batch == 4)
tick(120)
assert(fl.state == "standby" and fl.contact == near)
tick(135)
assert(uid == 100 and fl.retry_at == 255, "空间不足时不应创建临时机甲")
free_slots = 150
research(force, 3, 2)
tick(210)
assert(units == 0 and fl.report.total.deployed == 0)
tick(255)
assert(units == 150 and not fl.batch and scans == 0)
assert(#cues == 2, "等待空间或重试时重复播放了舱门音效")
local rare = 0
for _, robot in pairs(storage.robots) do
  assert(robot.entity.name == upgrades.name(robot.type, 3, 2))
  if robot.entity.quality == "rare" then rare = rare + 1 end
end
assert(rare == 1)
research(force, 4, 4)
assert(upgrades.levels({technologies = {}}) == 0)
for _, robot in pairs(storage.robots) do assert(robot.entity.name == upgrades.name(robot.type, 3, 2)) end
print("通过：重试采用所属阵营最新科技，保留品质，后续研究不替换在役机甲")
assert(fl.report.total.deployed == 150 and fl.report.total.alive == 150)
events.on_gui_opened{entity = front, player_index = 1}
events.on_gui_click{player_index = 1, element = widgets["pr-scope"]}
assert(storage.views[1].global and widgets["pr-total-alive"].caption == "150")
events.on_gui_click{player_index = 1, element = widgets["pr-gpt-minus"], shift = true}
assert(fl.caps.gpt == 44)
events.on_gui_click{player_index = 1, element = widgets["pr-gpt-minus"], control = true}
assert(fl.caps.gpt == 0 and not widgets["pr-gpt-minus"].enabled)
local key, squad = next(storage.squads)
local first=storage.robots[squad.formation.guide]
local goal=first.entity.commandable.command.destination
local from=first.entity.position
assert(first.nav.target==near and first.nav.goal==goal and first.nav.line and
  (goal.x-from.x)*(near.position.x-from.x)+(goal.y-from.y)*(near.position.y-from.y)>0)
assert(charts == 1)
local function run(first, last)
  for n = first, last do tick(n) end
end
run(256, 284)
assert(charts == 1)
print("通过：缺料、断电、升级保留批次、部署回滚、150 台混合品质重试和分批探图")

local writes = 0
local function light(t)
  t.valid = true
  t.destroy = function() t.valid = false end
  local mobile = (t.target.entity or t.target) ~= front
  return setmetatable({}, {__index = t, __newindex = function(_, k, v)
    if mobile then writes = writes + 1 end
    t[k] = v
  end})
end
rendering.draw_light, rendering.draw_sprite = light, light
surface.darkness = 0.85
defines.group_state = {attacking_target = 2, attacking_distraction = 3}
run(285, 299)
writes = 0
run(300, 359)
assert(writes == 600, "夜间稳态只需更新脚下光晕的亮度")
local scout = storage.robots[key]
if scout.entity == squad.leader then scout = storage.robots[next(squad.members, key)] end
local beam = scout.lights.beam
beam.destroy()
scout.entity.health = 35
tick(360)
assert(scout.lights.beam.valid and scout.lights.pool.color.r == 1 and scout.damage_fx)
scout.entity.health = 100
tick(375)
assert(not scout.damage_fx and scout.lights.pool.color.b > 0.25)
scout.entity.position = {x = -64, y = 32}
tick(390)
assert(charts == 1 and scout.lights.beam.intensity == 0.78, "离队单兵不独立探图")
for id in pairs(squad.members) do storage.robots[id].entity.position = {x = -64, y = 32} end
surface.darkness = 0
tick(405)
assert(not scout.lights and charts == 2)
print("通过：150 台集中出仓共享一次探图，跨区块移动、夜间四轮灯光写入 600 次及受损修复")

-- 验证战报静止期间不重写，事件和视图切换仍立即生效。
local view = storage.views[1]
local old_ratio = view.ratio.caption
local second = {index = 2, gui = {relative = widget({})}}
require("panel").build(second, front.unit_number)
local prior_reads = reads
tick(420)
assert(view.ratio.caption == old_ratio and reads == prior_reads + 2) -- 开工检查一次，两人共用一次面板查询。
assert(storage.views[2].book == fl.report and view.book == storage.reports[1])
events.on_player_removed{player_index = 2}
assert(not storage.views[2] and storage.views[1] == view)
local attacker = scout.entity
local target = nest(29, 21, enemy)
target.type = "unit"
events.on_entity_died{entity = target, cause = attacker}
tick(450)
assert(view.ratio.caption ~= old_ratio and view.scores.total.kills.caption == "1")
events.on_gui_click{player_index = 1, element = view.scope}
assert(view.book == fl.report and view.scores.total.kills.caption == "1")

events.on_gui_click{player_index = 1, element = view.zone}
assert(fl.zone.mode == 4 and view.zone.caption[2] == 1024)
tick(465)
assert(squad.target == near)
tick(4065)
assert(squad.target == far and scans == 2)
far.valid = false
tick(4080)
assert(not squad.target and squad.leader.commandable.command.type == defines.command.stop)
tick(5865)
assert(squad.target == near)
squad.leader = nil
tick(5880)
local restored=storage.robots[squad.formation.guide]
local leg=restored.entity.commandable.command.destination
assert(squad.leader.valid and restored.nav.target==near and restored.nav.goal==leg)
assert(leg.x>-64 and leg.x<near.position.x and math.abs((leg.x+64)*32+(leg.y-32)*139)<.01,
  "恢复领队后应沿原虫巢方向下发已探明的直线段")
local orphan = next(squad.members)
if orphan == key then orphan = next(squad.members, orphan) end
squad.members[orphan], squad.members[key] = nil, nil
storage.robots[orphan].next_vision = nil
events.change()
events.change()
assert(storage.robots[orphan].squad_key == key and squad.members[orphan] and units == 150)
assert(storage.squads[key] == squad and squad.members[key])
run(5881, 5895)
assert(squad.target == near and not storage.squads[orphan], "名单缺失的队员应回到原队")
print("通过：友军过滤、近距索敌、远距回退、超时换巢、等待重试和小队恢复")

fl.core.valid = false
fl.batch = {{name = prefix .. "gpt", quality = "rare", count = 2}}
events.on_player_mined_entity{entity = front}
assert(dropped == 2 and not storage.frontlines[1] and units == 150)
print("通过：内部部署机失效后拆除前线退料，出击小队保留")

local agent = storage.robots[key].entity
local victim = nest(30, 42, enemy)
victim.type = "unit-spawner"
events.on_entity_died{entity = victim, cause = agent}
victim.force = friendly
events.on_entity_died{entity = victim, cause = agent}
local total = storage.reports[force.index].total
assert(total.kills == 2 and total.nests == 1 and total.deployed == 150)
events.on_entity_died{entity = agent}
agent.valid = false
run(5896, 5910)
assert(total.lost == 1 and total.alive == 149 and fl.report.total.lost == 1)
assert(fl.report.total.kills == 2 and fl.report.total.nests == 1)
print("通过：前线和阵营战报、快捷调整、部署回滚不计数、友军排除、拆除后战绩和阵亡去重")

local dest = {index = 2}
events.on_forces_merging{source = force, destination = dest}
assert(not storage.reports[1] and storage.reports[2].total.alive == 149)
local survivor = storage.robots[orphan]
assert(survivor.report_force == 2)
events.on_entity_died{entity = survivor.entity}
assert(storage.reports[2].total.lost == 2 and fl.report.total.alive == 148)
print("通过：暂停前线跳过库存检查、多人共用查询、独立切换视图和阵营合并后继续记分")

-- 预检通过后引擎仍有可能拒绝创建。不能遗留轮转项或重复统计。
storage, units, free_slots = {}, 0, 150
events.init()
local dock = storage.frontlines[1]
local create = surface.create_entity
local tries = 0
dock.core = {valid = true, energy = 1, products_finished = 1, crafting_progress = 0}
dock.batch = {{name = prefix .. "gpt", count = 10, quality = "rare"}}
dock.finished = true
surface.create_entity = function(t)
  tries = tries + 1
  if tries == 3 then return nil end
  return create(t)
end
tick(6000)
tick(6015)
assert(tries == 3 and units == 0 and not next(storage.robots) and not next(storage.reports))
for i = 0, 14 do assert(not next(storage.rotation.robots[i])) end
assert(dock.batch and dock.retry_at == 6135 and dock.state == "blocked")
free_slots = 0
for _, delay in ipairs({240, 480, 600, 600}) do
  local retry = dock.retry_at
  tick(retry)
  assert(dock.retry_at == retry + delay and tries == 3 and units == 0)
end
free_slots, surface.create_entity = 150, create
tick(dock.retry_at)
assert(units == 10 and dock.report.total.deployed == 10 and not dock.batch and not dock.retry_delay)
print("通过：拒绝创建时整队回滚、清理轮转项、堵塞退避和恢复后只记一次出击")

local blasts, cleared = 0, 0
surface.create_entity = function(t)
  assert(data.raw.explosion[t.name] and not t.target)
  blasts = blasts + 1
end
local function die_at(n, model, prototype)
  local corpse = {valid = true, name = prefix .. model .. "-remnants"}
  corpse.destroy = function()
    assert(corpse.valid)
    corpse.valid, cleared = false, cleared + 1
  end
  events.on_post_entity_died{prototype = {name = prototype}, surface_index = 1, position = front.position,
    tick = n, corpses = {corpse}}
end
for i = 1, 500 do die_at(9000, "gpt", upgrades.name("gpt", 4, 4)) end
assert(blasts == 96 and cleared == 116)
die_at(9079, "claude", upgrades.name("claude", 0, 0))
assert(blasts == 96)
die_at(9080, "deepseek", upgrades.name("deepseek", 2, 4))
assert(blasts == 97)
for i = 1, 65 do die_at(9080, "frontline", front.name) end
assert(blasts == 113 and cleared == 119)
die_at(9300, "gpt", "small-biter")
assert(blasts == 113 and cleared == 119)
events.on_surface_deleted{surface_index = 1}
assert(not storage.debris[1] and not storage.search.maps[1])
print("通过：爆炸按持续时间限流、优先清理旧残骸、机库与机甲独立限额，忽略外部实体")

local batch = {}
for _, model in ipairs(models) do batch[#batch + 1] = {name = prefix .. model, count = 50} end
local names = {gpt = "gpt", claude = "claude", deepseek = "deepseek"}
local lanes = require("hangar").lanes(batch)
for phase = 0, 4 do
  for _, blocked in ipairs({false, true}) do
    surface.can_place_entity = function(spec)
      return not blocked or spec.position.x ~= -2.5 or spec.position.y ~= 3.1
    end
    local plan = assert(require("staging").plan(front, batch, lanes, names, phase))
    assert(#plan == 150)
    for i, item in ipairs(plan) do
      local a = item.position
      if not blocked and i <= 3 then assert(a.x == lanes[i].x and a.y == 3.1) end
      for j = 1, i - 1 do
        local b = plan[j].position
        assert(math.abs(a.x - b.x) > 1 or math.abs(a.y - b.y) > 1, "预留点碰撞")
      end
    end
  end
end
print("通过：预检重试保留三条坡道对位，单个出口受阻时 150 台机甲互不重叠")

-- 多个前线可以同时完工，出仓仍按队列进行。
storage, units, free_slots = {}, 0, 150
surface.create_entity = create
surface.can_place_entity = function() return true end
near.valid, far.valid = true, true
local mobile, radius_checks, whole_checks = nil, 0, 0
surface.find_entities_filtered = function(spec)
  if spec.collision_mask then return {} end
  if spec.name then return {front} end
  if type(spec.type) == "table" then return mobile and {mobile} or {} end
  if spec.radius then radius_checks = radius_checks + 1 else whole_checks = whole_checks + 1 end
  local result = {}
  for _, base in ipairs({near, far}) do
    if base.valid and (not spec.radius or math.abs(base.position.x - spec.position.x) <= spec.radius) then
      result[#result + 1] = base
    end
  end
  return result
end
events.init()
local copy = {}
for k, v in pairs(front) do copy[k] = v end
copy.unit_number = 2
events.on_built_entity{entity = copy}
for _, f in pairs(storage.frontlines) do
  f.core = {valid = true, energy = 1, products_finished = 1, crafting_progress = 0}
  f.batch = {{name = prefix .. "gpt", count = 10, quality = "rare"}}
  f.finished = true
end
run(9600, 9631)
local a, b = storage.frontlines[1], storage.frontlines[2]
assert(units == 20 and whole_checks == 0 and not a.batch and not b.batch)
assert(storage.reports[1].total.deployed == 20)
for _, member in pairs(storage.robots) do
  assert(member.entity.quality == "rare")
  if member.report == a.report then
    events.on_entity_died{entity = member.entity}
    member.entity.destroy()
  else
    member.enlisted = force.index
  end
end
run(9632, 9660)
events.change()
for _, member in pairs(storage.robots) do assert(not member.enlisted) end
assert(units == 10 and storage.reports[1].total.deployed == 20 and storage.reports[1].total.alive == 10)
print("通过：双前线同帧完工均自动出仓，升级清除旧名额记录，保留现役机甲和战报")

local sid, team = next(storage.squads)
near.valid = false
run(9661, 9690)
assert(team.sleeping and not team.target and whole_checks == 0)
local previous_charts, previous_queries = charts, radius_checks
run(9691, 9900)
assert(team.sleeping and charts == previous_charts and previous_queries == radius_checks)
local attacker = nest(9901, 90, enemy)
attacker.type = "unit"
events.on_entity_damaged{entity = storage.robots[sid].entity, cause = attacker, tick = game.tick}
run(9901, 9915)
assert(team.target == attacker and not team.sleeping)
attacker.valid = false
run(9916, 9930)
assert(team.sleeping and not team.target)
near.valid, near.surface = true, surface
events.on_biter_base_built{entity = near}
run(9931, 9945)
assert(team.target == near and not team.sleeping)
print("通过：无目标自动休眠并停止探图，遇袭反击，新虫巢自动唤醒，无需手动命令")

events.on_gui_opened{player_index = 1, entity = b.entity}
local v = storage.views[1]
local function cycle(back)
  events.on_gui_click{player_index = 1, element = v.zone, shift = back}
end
assert(v.zone.caption[2] == 512 and not widgets["pr-strength"])
cycle(true)
cycle(true)
mobile = nest(9902, 60, enemy)
mobile.type = "unit"
run(9946, 9960)
assert(team.zone.mode == 1 and team.target == mobile)
mobile.position.x = 180
for id in pairs(team.members) do storage.robots[id].entity.position = {x = 155, y = 0} end
run(9961, 9975)
assert(team.target == near, "防区必须以前线为中心，不能跟随小队漂移")
near.valid = false
run(9976, 9990)
assert(team.sleeping and not team.target and whole_checks == 0)
cycle(true)
run(9991, 10005)
assert(team.zone.mode == 5 and team.target == far and whole_checks == 1)
cycle(false)
run(10006, 10020)
assert(team.zone.mode == 1 and not team.target and team.sleeping)
print("通过：战区由前线统一配置，防御优先拦截，清剿限制范围，全图进攻显式启用，缩区后撤销越界目标")

-- 休眠期间新敌人进入防区，守军自动中断拆巢任务并在拦截后恢复。
near.valid, mobile.valid, mobile.position.x = true, false, 65
events.on_biter_base_built{entity = near}
run(10021, 10050)
assert(team.target == near)
mobile.valid = true
run(10051, 10155)
assert(team.target == mobile and not storage.commitments[1][near.unit_number])
mobile.valid = false
run(10156, 10185)
assert(team.target == near)
print("通过：防御小队能自主转向新来袭单位，威胁消失后继续清巢")

-- 空区内即使生产完成也不创建实体。新巢触发无需再次操作前线。
near.valid = false
a.finished = true
a.batch = {{name = prefix .. "deepseek", count = 10, quality = "rare"}}
run(10186, 10500)
assert(a.batch and a.state == "standby" and units == 10)
near.valid = true
events.on_biter_base_built{entity = near}
run(10501, 10560)
assert(not a.batch and units == 20 and storage.reports[1].total.alive == 20)
print("通过：战区清空时保留整批，发现新巢后自动出仓")

-- 五个完整批次跨越旧版满科技上限。两处敌巢足以分派五队。
storage, units, free_slots = {}, 0, 150
near.valid, far.valid, far.position.x = true, true, 300
events.init()
for i = 1, 5 do
  local building = {}
  for k, value in pairs(front) do building[k] = value end
  building.unit_number = i
  events.on_built_entity{entity = building}
  local f = storage.frontlines[i]
  f.core = {valid = true, energy = 1, products_finished = 1, crafting_progress = 0}
  f.finished, f.batch, f.state = true, batch, "capacity"
end
storage.strength = {[force.index] = 600}
events.change()
run(10561, 10680)
assert(units == 750 and storage.reports[1].total.alive == 750)
assert(storage.commitments[1][near.unit_number] == 3 and storage.commitments[1][far.unit_number] == 2)
events.change()
assert(storage.reports[1].total.deployed == 750 and units == 750)
print("通过：旧版等待容量的五个满编批次自动部署 750 台，仍按每巢最多三队分派")

-- 总攻没有跨队占用，包括从清剿转入总攻和旧存档重建的队伍。
for _,f in pairs(storage.frontlines) do
  require("sectors").configure(f.zone,2)
  assert(f.zone.mode==5)
end
run(10681,10725)
for _,s in pairs(storage.squads) do assert(s.target==near and not s.claim) end
assert(not next(storage.commitments[1]))
events.change()
run(10726,10755)
for _,s in pairs(storage.squads) do assert(s.target==near and not s.claim) end
assert(units==750 and storage.reports[1].total.deployed==750)
print("通过：清剿转入总攻，五队全部进攻前线最近虫巢，升级不重复部署、不占用其他战区的配额")

storage,units,free_slots={},0,10
near.valid,far.valid,mobile=false,false,nil
events.init()
local attack=storage.frontlines[1]
attack.zone.mode=5
attack.core={valid=true,energy=1,products_finished=0,crafting_progress=0}
attack.caps={gpt=1,claude=0,deepseek=0}
inventory[1].valid_for_read,inventory[1].count=true,1
run(10756,11100)
assert(inventory[1].count==1 and not attack.batch and units==0 and attack.state=="standby")
near.valid=true
events.on_biter_base_built{entity=near}
run(11101,11145)
assert(inventory[1].count==0 and attack.batch and not attack.core.disabled_by_script)
attack.core.products_finished=1
run(11146,11190)
local _,deployed=next(storage.squads)
assert(units==1 and deployed.target==near and not deployed.claim and deployed.formation)
local launched=storage.robots[deployed.formation.guide]
assert(launched.nav.target==near)
near.valid=false
mobile=nest(920012,260,enemy)
mobile.type="unit"
run(11191,11250)
assert(deployed.target==mobile and launched.nav.target==mobile)
print("通过：无敌人时总攻不扣料，出现虫巢后开工，落地立即获令，最后一巢摧毁后追击残敌")
