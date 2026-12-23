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
  check_sound(data.raw.explosion[unit.dying_explosion].sound)
end
local core = data.raw["assembling-machine"][prefix .. "deployer"]
check_sound(core.working_sound.sound)
check_sound(data.raw.explosion[prefix .. "frontline-explosion"].sound)
for _, cue in ipairs({"gate", "lock"}) do check_sound(data.raw.sound[prefix .. "frontline-" .. cue]) end
local files = 0
for _ in pairs(sounds) do files = files + 1 end
assert(files == 18)
assert(not data.raw.gun["submachine-gun"].attack_parameters.damage_modifier)
assert(data.raw.gun["rocket-launcher"].attack_parameters.cooldown == 60)
assert(data.raw.unit["medium-biter"].attack_parameters.cooldown == 35)
print("通过：18 个音效文件、并发限制、武器与动画同步、原版武器参数未改变")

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
      assert(unit.hidden == (w + c > 0))
      assert(unit.corpse == base.corpse and unit.dying_explosion == base.dying_explosion)
      local attack = unit.attack_parameters
      assert(math.abs(attack.damage_modifier / base.attack_parameters.damage_modifier - 1 - 0.15 * math.ceil(w / 2)) < 0.001)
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
  inventory = {chest = 1}, command = {stop = 1, attack = 2}, distraction = {by_anything = 1},
  relative_gui_type = {container_gui = 1}, relative_gui_position = {right = 1},
}
script = {
  on_init = function(fn) events.init = fn end,
  on_configuration_changed = function(fn) events.change = fn end,
  on_event = function(key, fn) events[key] = fn end,
}
commands = {add_command = function() end}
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

local charts, dropped, units, capacity, uid = 0, 0, 0, 149, 100
local friendly, enemy, truce = {}, {}, {}
local force = {
  index = 1, technologies = {},
  get_friend = function(other) return other == friendly end,
  get_cease_fire = function(other) return other == truce end,
  chart = function() charts = charts + 1 end,
}
local surface = {index = 1, darkness = 0}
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
  return {valid = true, unit_number = id, position = {x = x, y = 0}, force = owner, health = 100}
end
local near, far = nest(10, 75, enemy), nest(11, 600, enemy)
local scans = 0
surface.find_entities_filtered = function(filter)
  if filter.name then return {front} end
  assert(filter.type == "unit-spawner")
  local list = {nest(2, 1, friendly), nest(3, 2, truce), near}
  if not filter.radius then
    scans = scans + 1
    table.insert(list, far)
  end
  return list
end
surface.find_non_colliding_position = function(_, pos)
  if units < capacity then return pos end
end
surface.spill_item_stack = function(spec) dropped = dropped + spec.stack.count end
surface.create_unit_group = function(group)
  group.valid, group.surface = true, surface
  group.add_member = function(unit) unit.commandable.parent_group = group end
  group.set_command = function(command) group.command = command end
  return group
end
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
  t.destroy = function() t.valid, units = false, units - 1 end
  return t
end
game = {surfaces = {surface}, tick = 0, get_player = function() return player end}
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
capacity = 150
research(force, 3, 2)
tick(210)
assert(units == 0 and fl.report.total.deployed == 0)
tick(225)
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
assert(squad.group.command.target == near)
assert(charts > 0 and charts < 50)
for n = 240, 270, 15 do tick(n) end
assert(charts == 4)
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
tick(285)
writes = 0
for n = 300, 345, 15 do tick(n) end
assert(writes == 600, "夜间稳态只需更新脚下光晕的亮度")
local scout = storage.robots[key]
local beam = scout.lights.beam
beam.destroy()
scout.entity.health = 35
tick(360)
assert(scout.lights.beam.valid and scout.lights.pool.color.r == 1 and scout.damage_fx)
scout.entity.health = 100
tick(375)
assert(not scout.damage_fx and scout.lights.pool.color.b > 0.25)
local previous = scout.entity.position
scout.entity.position = {x = -64, y = 32}
scout.next_vision = 390
tick(390)
assert(charts == 5 and scout.lights.beam.intensity == 0.78)
scout.entity.position = previous
surface.darkness = 0
tick(405)
assert(not scout.lights)
print("通过：150 台集中出仓四轮探图 4 次，跨区块移动、夜间四轮灯光写入 600 次及受损修复")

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

tick(3825)
assert(squad.target == far and scans == 1)
far.valid = false
tick(3840)
assert(not squad.target and squad.group.command.type == defines.command.stop)
tick(5640)
assert(squad.target == near)
squad.group.valid = false
tick(5655)
assert(squad.group.valid and squad.group.command.target == near)
local orphan = next(squad.members)
if orphan == key then orphan = next(squad.members, orphan) end
squad.members[orphan], squad.members[key] = nil, nil
storage.robots[orphan].next_vision = nil
events.change()
events.change()
assert(storage.squads[orphan].members[orphan] and units == 150)
assert(storage.squads[key] == squad and squad.members[key])
tick(5670)
assert(storage.squads[orphan].target == near)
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
tick(5685)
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
