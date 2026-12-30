-- 在仓库根目录运行 lua 工具/环太平洋遭遇战测试.lua。
-- 驱动真实事件和指令逻辑，手动模拟位移、路径回调及伤害。引擎碰撞和开火需在游戏里确认。
package.path = "模组/环太平洋/?.lua;" .. package.path
local events = {}
defines = {
  events = setmetatable({}, {__index = function(_, key) return key end}),
  command = {attack = 1, stop = 2, go_to_location = 3}, distraction = {none = 0},
  behavior_result = {fail = 1},
}
script = {
  on_init = function(f) events.init = f end,
  on_configuration_changed = function(f) events.change = f end,
  on_event = function(key, f) events[key] = f end,
}
commands = {add_command = function() end}
local enemy, neutral = {index = 2}, {index = 3}
local force = {index = 1, technologies = {}, chart = function() end,
  get_friend = function(f) return f == neutral end, get_cease_fire = function(f) return f.truce end}
local surface = {index = 1, valid = true, darkness = 0}
game = {forces = {force, enemy, neutral}, surfaces = {surface}, tick = 0, connected_players = {}}
require("control")
local function pos(x,y) return {x = x, y = y or 0} end
local function bug(id, x, health, name, kind)
  return {unit_number = id, type = kind or "unit", name = name or "small-biter", force = enemy,
    position = pos(x), health = health or 15, valid = true, surface = surface}
end
local squad, nest, spare, swarm, requests, team, scans
surface.entity_prototype_collides = function() return false end
surface.find_entities_filtered = function(q)
  if q.name then return {} end
  if q.type == "unit-spawner" then return {nest, spare} end
  assert(type(q.type) == "table" and #q.force == 1 and q.force[1] == enemy)
  scans = scans + 1
  return swarm
end
surface.request_path = function(q)
  assert(q.force == force and q.can_open_gates and q.entity_to_ignore)
  assert(q.bounding_box == q.entity_to_ignore.prototype.collision_box)
  assert(q.collision_mask == q.entity_to_ignore.prototype.collision_mask)
  assert(not q.pathfind_flags.cache and not q.pathfind_flags.allow_paths_through_own_entities)
  requests[#requests+1] = q
  return #requests
end
local function run(count)
  for _ = 1, count do
    game.tick = game.tick + 1
    events.on_tick{tick = game.tick}
  end
end
local function setup()
  storage, game.tick, enemy.truce = {}, 0, nil
  events.init()
  nest, spare = bug(100, 100, 500, "biter-spawner", "unit-spawner"), bug(101, 200, 500, "biter-spawner", "unit-spawner")
  squad = {members = {}, target = nest, group = {valid = true}, zone = require("sectors").new(nest)}
  storage.squads[1] = squad
  team, swarm, requests, scans = {}, {}, {}, 0
  for id, model in ipairs({"gpt", "claude", "deepseek"}) do
    local unit = {unit_number = id, valid = true, position = pos(2-id), force = force, surface = surface,
      name = "pacific-rim-" .. model .. "-mech", health = 100, max_health = 100,
      prototype = {collision_box = {}, collision_mask = {}}, issued = 0, commandable = {}}
    unit.commandable.set_command = function(cmd)
      assert(cmd.distraction == defines.distraction.none)
      unit.order, unit.issued = cmd, unit.issued + 1
    end
    team[id] = {entity = unit, type = model, state = "in_squad"}
    storage.robots[id], squad.members[id] = team[id], true
  end
  events.change()
  run(15)
  assert(squad.target == nest and squad.claim == 100 and not squad.group)
  assert(team[1].entity.order.destination == nest.position and squad.formation.guide == 1)
end
local function hit(id, e)
  events.on_entity_damaged{entity = team[id].entity, cause = e, tick = game.tick}
end
local function fail(id)
  events.on_ai_command_completed{unit_number = id, result = defines.behavior_result.fail}
end
local function finish(id, points, busy)
  events.on_script_path_request_finished{id = id, path = points, try_again_later = busy, tick = game.tick}
end

setup()
local gun, missile = team[2].entity, team[3].entity
local threat, light, big = bug(4, -2, 200), bug(5, 6), bug(6, 25, 800, "behemoth-spitter")
swarm = {light, big, threat}
run(30)
assert(squad.battle and squad.target == nest and storage.commitments[1][100] == 1)
assert(team[1].nav.target == threat and gun.order.target == light and missile.order.target == big)
assert(gun.speed <= team[2].cruise * 0.22 and missile.speed <= team[3].cruise * 0.14)
local issued = missile.issued
for i = 1, 120 do hit(3, threat) end
assert(team[1].nav.target == threat and missile.issued == issued)
for i = 1, 64 do
  threat.health, big.health = threat.health - 1, big.health - 1
  hit(3, threat)
  run(60)
end
assert(squad.target == nest and not squad.blacklist[100] and squad.battle)
assert(missile.issued == issued and scans <= 132, "持续交火时不应反复打断火箭装填")
threat.valid, light.valid, big.valid = false, false, false
run(150)
assert(squad.battle and gun.order.type == defines.command.stop)
run(45)
assert(not squad.battle and team[1].entity.order.destination == nest.position and squad.claim == 100)
print("通过：途中遭遇、近战保护后排、机枪清杂、火箭锁重甲、交火制动、持续交战 64 秒及脱战续行")

setup()
local attacker = bug(22, -12, 200, "big-spitter")
hit(3, attacker)
assert(squad.battle and team[2].entity.order.target == attacker, "遇袭须在伤害事件内反击")
swarm = {attacker}
nest.valid = false
run(15)
assert(not squad.claim and squad.battle and not squad.target)
attacker.valid = false
run(195)
assert(squad.target == spare and squad.claim == 101)
swarm = {bug(23, 6, 100)}
run(30)
assert(squad.battle)
require("sectors").configure(squad.zone, -1)
enemy.truce = true
run(30)
assert(not squad.battle and not squad.target and not squad.claim)
for _, r in ipairs(team) do assert(r.entity.order.type == defines.command.stop) end
print("通过：背后遇袭立即反击，原巢消失后转攻新巢，战区变更及停火撤销交战")

setup()
local bait = bug(33, 30, 200)
swarm = {bait}
run(30)
assert(squad.battle)
for _, r in ipairs(team) do r.entity.position = pos(27) end
bait.position = pos(51)
run(210)
assert(squad.battle and team[3].nav.attack and team[3].nav.target==bait,
  "仍有火箭在射程内，不能被旧战斗中心截断")
bait.position=pos(58.5)
run(210)
assert(not squad.battle and squad.target == nest and team[1].nav.target == nest)
-- 旧用例相距 16 格，属于机枪、火箭都能射击的目标。改成三种武器都够不到。
local unreachable = bug(34, 58, 150)
swarm = {unreachable}
run(30)
assert(squad.battle)
run(1110)
assert(not squad.battle and squad.target == nest and team[1].nav.target == nest)
print("通过：首次接敌点限制追击 48 格，隔水不可达敌人无法永久拖住队伍")

setup()
local scout = team[1].entity
fail(1)
run(15)
assert(#requests == 1 and scout.order.type == defines.command.stop)
finish(1, nil, true)
run(15)
assert(#requests == 1)
run(15)
assert(#requests == 2)
finish(2, {{position = pos(1)}, {position = pos(1, 2)}, {position = pos(1, 6)},
  {position = pos(8, 6)}, {position = pos(8, 0)}, {position = pos(96)}})
run(15)
assert(scout.order.destination.x == 1 and scout.order.destination.y == 6)
scout.position = pos(1, 6)
run(15)
assert(scout.order.destination.x == 8 and scout.order.destination.y == 6)
fail(1)
run(15)
assert(team[1].nav.request == 3)
local ambush = bug(44, 2, 100)
ambush.position.y = 6
hit(1, ambush)
finish(3, {{position = pos(-20)}})
run(15)
assert(scout.order.target == ambush and not storage.paths[3])
print("通过：厂区无缓存重寻路、繁忙退避、沿拐角推进，途中接敌会丢弃过期路线")

setup()
local r = team[2]
for _ = 1, 20 do run(1) end
assert(r.phase == 0, "受阻时不能空走步频")
r.entity.position = pos(0.375)
run(1)
local high = r.entity.speed
r.entity.position = pos(0.75)
run(1)
assert(r.phase == 0 and r.entity.speed < high * 0.5)
swarm = {bug(45, 18, 100)}
run(30)
local before = r.entity.issued
for i = 1, 10 do
  swarm[1].position.x = i % 2 == 0 and 18 or 19.5
  run(15)
end
assert(r.entity.issued == before and r.entity.order.target == swarm[1])
print("通过：落地减速按真实里程推进，射程边缘不中断射击命令")

-- 每次折返都能接近一个中间路点，但队伍没有更接近虫巢，不得永久占住战略名额。
setup()
local forward=team[1].entity
for cycle=1,68 do
  if squad.target~=nest then break end
  fail(1)
  run(15)
  local nav=team[1].nav
  if nav and nav.request then
    finish(nav.request,{{position=pos(1,0)},{position=pos(1,3)},{position=pos(6,3)}})
  end
  run(15)
  forward.position=pos(1,3)
  run(15)
  forward.position=pos(1,0)
  run(15)
end
assert(squad.target==spare and not storage.commitments[1][100] and squad.blacklist[100]>game.tick)
print("通过：重复经过相同路点时释放原目标名额并换巢")

-- 从老档接手的总攻队伍要按前线坐标选巢。最近巢即使被三队占用且在旧排除表中也要进攻。
setup()
local zone=squad.zone
zone.mode,zone.center=5,pos(0)
zone.blacklist[nest.unit_number]=99999
zone.alert,zone.alert_until=bug(150,-80,10),99999
for _,r in ipairs(team) do r.entity.position=pos(160) end
squad.target=spare
events.change()
storage.commitments[1]={[nest.unit_number]=3}
run(30)
assert(squad.target==nest and not squad.claim and storage.commitments[1][100]==3)
assert(team[1].entity.order.destination==nest.position)
run(3900)
assert(squad.target==nest and zone.blacklist[100]==99999 and not squad.sleeping)
-- 实际交火跨过旧战圈，不能因追击距离或超时强迫撤退。
local pursuer=bug(191,159,10000)
swarm={pursuer}
hit(1,pursuer)
for i=1,80 do
  for _,r in ipairs(team) do r.entity.position=pos(160+i) end
  pursuer.position=pos(161+i)
  hit(1,pursuer)
  run(15)
  assert(team[1].nav.attack and team[1].nav.target==pursuer and squad.target==nest)
end
pursuer.valid=false
run(15)
assert(not squad.battle and team[1].nav.target==nest)
nest.valid=false
run(30)
assert(squad.target==spare and not squad.claim)
print("通过：总攻按前线距离选巢，无视配额、旧排除表和其他队的警报，持续交火跨越旧追击边界")

-- 主力压制虫巢，独立队员只能原地反复重试。仅在所有救援均失败后计入正常阵亡。
setup()
squad.zone.mode=5
squad.zone.center=pos(0)
team[3].entity.position=pos(-90)
local losses=0
team[3].entity.die=function()
  losses=losses+1
  events.on_entity_died{entity=team[3].entity,tick=game.tick}
  team[3].entity.valid=false
end
events.change()
for i=1,115 do
  run(60)
  for id in pairs(storage.paths) do finish(id,{}) end
end
assert(losses==0 and team[3].solo and squad.target==nest)
for i=1,15 do
  run(60)
  for id in pairs(storage.paths) do finish(id,{}) end
end
assert(losses==1 and not squad.members[3] and storage.reports[1].total.lost==1)
assert(team[1].entity.valid and team[2].entity.valid and squad.target==nest)
print("通过：孤立成员反复尝试脱困，两分钟仍无进展才自毁，正常记损且不波及主力")

setup()
squad.zone.mode=5
local mobility=require("mobility")
local foe=bug(898,12,2000)
swarm={foe}
run(30)
local lock=true
for _,r in ipairs(team) do
  local e=r.entity
  local send=e.commandable.set_command
  e.commandable.set_command=function(c)
    if lock then assert(c.type==defines.command.attack and c.target==foe,"交战期间收到非攻击命令") end
    send(c)
  end
  assert(mobility.locked(r) and r.nav.attack and e.order.target==foe)
  mobility.stop(r)
  assert(not mobility.follow(r,nest,pos(55),game.tick,1))
  assert(not mobility.shared(r,nest,{pos(5)},game.tick,1))
  mobility.pursue(r,nest,game.tick)
  mobility.breakaway(r,nest,{pos(-1)},game.tick)
  assert(r.nav.target==foe and r.nav.fight)
end
local before=team[1].entity.issued
fail(1)
run(1)
assert(team[1].entity.issued==before+1 and not next(storage.paths))
squad.battle.origin=pos(-1000)
swarm={}
run(75)
for _,r in ipairs(team) do assert(mobility.locked(r) and r.nav.target==foe) end
lock,foe.valid=false,false
run(30)
assert(not squad.battle and team[1].nav.target==nest and not team[1].nav.fight)
print("通过：交火时拒绝行军、停步、脱困和换路，攻击失败只补攻击，漏扫仍开火，击杀后续攻原巢")

setup()
squad.zone.mode=5
nest.position=pos(4)
nest.bounding_box={left_top=pos(1.5,-2.5),right_bottom=pos(6.5,2.5)}
run(615)
assert(team[1].nav.attack and team[1].entity.order.target==nest and #requests==0)
print("通过：近战接触虫巢边缘后连续攻击，中心距离不会触发错误重规划")

-- 同一组里的前排已在墙外，墙内的机枪暂时够不着，但火箭在射程内。
-- 直接检查当轮决策，后续起降另由引擎场景测试。
setup()
do
  local encounter=require("encounter")
  squad.zone.mode=5
  local block={type="wall",force=force,valid=true,bounding_box={left_top=pos(6,-5),right_bottom=pos(7,5)}}
  local function hostile(_,other) return other==enemy end
  local foe=bug(314,24,500)
  squad.contacts={[314]=foe}
  squad.scan_at=1000
  surface.find_tiles_filtered=function() return {} end
  surface.find_entities_filtered=function() return {block} end
  for _,r in ipairs(team) do
    r.entity.prototype={collision_box={right_bottom=pos(.5,.5)},collision_mask={layers={player=true}}}
  end
  team[1].entity.position=pos(15)
  assert(not encounter.update(squad,30,hostile))
  assert(team[1].engaged and team[1].nav.attack and team[3].engaged and team[3].nav.attack)
  assert(not team[2].engaged and not team[2].nav.attack,"不能让队友的攻击指令锁住尚在墙内的成员")
  squad.incoming={[314]={source=foe,victim=2,rear=true,until_tick=100}}
  assert(encounter.update(squad,45,hostile))
  assert(team[2].engaged and team[2].nav.attack and team[2].nav.target==foe)
  squad.incoming=nil
  encounter.update(squad,60,hostile)
  assert(team[2].nav.attack and team[2].engaged,"已经接战后不能释放交战锁去越障")
  print("通过：前排接敌、后排隔墙越障、射程内协射和受击立即锁定")
end
