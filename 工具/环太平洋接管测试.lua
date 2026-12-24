-- 在仓库根目录运行 lua 工具/环太平洋接管测试.lua。模拟存档里的地图实体与脚本记录分别丢失。
package.path = "模组/环太平洋/?.lua;" .. package.path
local events = {}
defines = {
  events = setmetatable({}, {__index = function(_, k) return k end}),
  command = {attack=1, stop=2, go_to_location=3, wander=4}, distraction = {none=0}, behavior_result = {fail=1},
}
script = {
  on_event = function(k, f) events[k] = f end,
  on_init = function(f) events.init = f end,
  on_configuration_changed = function(f) events.change = f end,
}
commands = {add_command = function() end}
rendering = {draw_animation = function(t)
  t.valid, t.destroy = true, function() t.valid = false end
  return t
end}
local enemy = {index=3}
local function ally(id)
  return {index=id, chart=function() end, get_friend=function(f) return f~=enemy end,
    get_cease_fire=function() return false end}
end
local force, other = ally(1), ally(2)
game = {forces={force,other,enemy}, surfaces={}, tick=0, connected_players={}}
require("control")
local upgrades, sectors, records = require("upgrades"), require("sectors"), require("records")
local function run(count)
  for _=1,count do
    game.tick = game.tick + 1
    events.on_tick{tick=game.tick}
  end
end

local function world()
  local s = {index=#game.surfaces+1, valid=true, darkness=0, units={}, fronts={}, nests={}, scans=0}
  game.surfaces[s.index] = s
  s.find_entities_filtered = function(q)
    if q.name == "pacific-rim-frontline" then return s.fronts end
    if q.name then
      assert(q.type=="unit" and #q.name==75)
      local names, found = {}, {}
      for _,name in ipairs(q.name) do assert(not names[name]) names[name]=true end
      s.scans=s.scans+1
      for _,e in ipairs(s.units) do
        if e.valid and names[e.name] then found[#found+1]=e end
      end
      return found
    end
    if q.type=="unit-spawner" then return s.nests end
    return {}
  end
  s.entity_prototype_collides = function() return false end
  s.request_path = function() return 77 end
  s.create_entity = function() error("不能重造机甲") end
  s.spill_item_stack = function() error("不能丢弃机甲") end
  return s
end
local function entity(s,id,x,f,name)
  return {surface=s,force=f,valid=true,unit_number=id,position={x=x,y=0},name=name,health=100,max_health=100}
end
local function unit(s,id,x,f,model,w,c)
  local e = entity(s,id,x,f,upgrades.name(model,w or 0,c or 0))
  e.type,e.quality,e.prototype="unit",{name="rare"},{collision_mask={},collision_box={}}
  e.issued,e.commandable=0,{}
  e.destroy=function() error("不能销毁原机甲") end
  e.commandable.set_command=function(cmd)
    assert(e.valid and not e.commandable.parent_group)
    e.commandable.has_command,e.commandable.command=true,cmd
    e.issued=e.issued+1
  end
  s.units[#s.units+1]=e
  return e
end
local function nest(s,id,x)
  local e=entity(s,id,x,enemy,"biter-spawner")
  e.type="unit-spawner"
  s.nests[#s.nests+1]=e
  return e
end
local function front(s,id,x,f,mode)
  local e=entity(s,id,x,f,"pacific-rim-frontline")
  s.fronts[#s.fronts+1]=e
  local fl={entity=e,zone=sectors.new(e,mode),core={valid=true,products_finished=0},caps={gpt=0,claude=0,deepseek=0}}
  storage.frontlines[id]=fl
  records.book(fl,false)
  return fl
end
local function inspect()
  local ids, n, teams = {}, 0, 0
  for key,squad in pairs(storage.squads) do
    teams=teams+1
    assert(squad.leader.valid and next(squad.members) and storage.rotation.squads[squad.slot][key])
    for id in pairs(squad.members) do
      local r=storage.robots[id]
      assert(not ids[id] and r.squad_key==key and r.zone==squad.zone)
      assert(r.entity.valid and r.entity.unit_number==id and storage.rotation.robots[r.slot][id])
      assert(r.entity.force==squad.leader.force and r.entity.surface==squad.leader.surface)
      ids[id],n=true,n+1
    end
  end
  for id in pairs(storage.robots) do assert(ids[id],"发现未入队的机甲") end
  return n,teams
end

-- 地图上只剩实体，原先的登记、小队、战区、战报都已丢失。
storage={}
local home=world()
for _,model in ipairs({"gpt","claude","deepseek"}) do
  for w=0,4 do
    for c=0,4 do unit(home,#home.units+1,0,force,model,w,c) end
  end
end
home.units[75].health=37
local foreign=entity(home,99,0,force,"pacific-rim-gpt-mech-copy")
home.units[76]=foreign
events.init()
local n,teams=inspect()
assert(n==75 and teams==8 and not storage.robots[99])
assert(storage.robots[75].entity==home.units[75] and home.units[75].health==37)
assert(home.units[75].quality.name=="rare" and math.abs(home.units[75].speed-.056*1.2)<1e-6)
run(300)
for _,squad in pairs(storage.squads) do assert(squad.sleeping) end
for i=1,75 do assert(home.units[i].issued==1) end
assert(home.scans==1 and storage.reports[1].total.alive==75)
for i=1,3 do nest(home,200+i,90+i) end
run(330)
for _,squad in pairs(storage.squads) do assert(squad.target and squad.formation) end
assert(home.scans==1)
events.change()
events.change()
assert(inspect()==75 and storage.reports[1].total.deployed==75 and home.scans==3)
print("通过：75 个型号全部重新接管，原实体、品质、血量、底盘不变，待命后自动出击，重复升级不重复计数")

-- 保留原小队，修复成员表单边缺失、重复引用、原生旧编组和已经失效的异步任务。
storage,game.surfaces={frontlines={},robots={},squads={}},{}
local a,b=world(),world()
local fl=front(a,101,5,force,1)
local f2=front(a,102,50,force,3)
local nest1,nest2=nest(a,501,86),nest(b,502,72)
local g=unit(a,1,-2,force,"gpt")
local c=unit(a,2,-4,force,"claude",3,2)
local d=unit(a,3,-6,force,"deepseek")
local group={is_unit_group=true,valid=true,members={g,c,d}}
for _,e in ipairs(group.members) do e.commandable.parent_group=group end
group.destroy=function()
  assert(group.valid)
  group.valid=false
  for _,e in ipairs(group.members) do e.commandable.parent_group=nil end
end
storage.squads[1]={members={[1]=true,[3]=true,[999]=true},zone=fl.zone,target=nest1,
  group=group,searching=true,sleeping=true,retry_at=math.huge,formation={guide=999},battle={}}
storage.squads[4]={members={[2]=true,[4]=true},zone=f2.zone,target=nest2}
storage.robots[1]={entity=g,type="gpt",squad_key=1,report=fl.report,report_force=1}
storage.robots[2]={entity=c,type="gpt",squad_key=1,report=fl.report,report_force=1,nav={request=33}}
storage.robots[999]={entity={valid=false}}
storage.squads[1].members[2]=true
storage.paths={[33]=2}
local lone=unit(a,4,45,force,"gpt")
fl.report.gpt.deployed,fl.report.gpt.lost,fl.report.gpt.kills=5,2,9
fl.report.total.deployed,fl.report.total.lost,fl.report.total.kills=7,2,9
events.change()
assert(not group.valid and not storage.robots[999] and not next(storage.paths))
assert(storage.robots[2].type=="claude" and storage.robots[3].report==fl.report)
assert(not storage.squads[4].target and storage.robots[4].entity==lone)
storage.squads[1].members[2]=nil
events.change()
run(15)
assert(inspect()==4 and storage.robots[2].squad_key==1 and storage.squads[1].members[2])
assert(storage.squads[1].target==nest1 and storage.squads[4].target==nest1)
assert(storage.commitments[1][501]==2 and not storage.commitments[1][502])
assert(g.commandable.command.destination==nest1.position and fl.report.total.alive==3)
assert(fl.report.total.deployed==7 and fl.report.total.lost==2 and fl.report.total.kills==9)
events.on_script_path_request_finished{id=33,path={{position={x=800,y=0}}},tick=game.tick}
assert(not storage.robots[2].nav.waypoints)
print("通过：双向名单修复、旧组解散、跨地表目标撤销、失效回调隔离、战报保留和原任务续行")

-- 引擎命令丢失或被停止，脚本仍保留原目标。用正常编队调度补发，不刷新地图。
local before,scans=g.issued,a.scans
g.commandable.has_command,g.commandable.command=false,nil
run(135)
assert(g.issued>before and g.commandable.command.destination==nest1.position)
g.position={x=85,y=0}
run(15)
assert(g.commandable.command.target==nest1)
g.commandable.command={type=defines.command.stop}
run(135)
assert(g.commandable.command.target==nest1 and a.scans==scans)
events.on_entity_died{entity=d}
d.valid=false
events.change()
assert(inspect()==3 and storage.reports[1].total.alive==3 and storage.reports[1].total.lost==1)
assert(fl.report.total.alive==2 and fl.report.total.lost==3)
print("通过：行军和攻击丢令自动补发，阵亡后升级不复活、不重复记损")

-- 仅余旧记录的队号与原战区，原前线已拆。另有来源完全丢失的机甲，按阵营和地表隔离。
local oldzone=sectors.new(g,2)
storage.squads={}
storage.robots[1].report,storage.robots[2].report=nil,nil
storage.robots[1].zone,storage.robots[2].zone=oldzone,oldzone
storage.robots[1].squad_key,storage.robots[2].squad_key=700,700
local lost=unit(a,5,6,force,"gpt")
local allied=unit(a,6,6,other,"gpt")
local away=unit(b,7,6,force,"claude")
local free=unit(a,8,7,force,"gpt")
storage.robots[8]={entity=free,state="unknown"}
events.change()
events.change()
run(15)
assert(inspect()==7 and storage.robots[1].squad_key==storage.robots[2].squad_key)
assert(storage.robots[1].zone==oldzone and storage.robots[2].zone==oldzone)
assert(storage.robots[5].zone==fl.zone and storage.robots[5].squad_key==storage.robots[8].squad_key)
assert(not storage.robots[5].report and not storage.robots[8].report and fl.report.total.alive==0)
assert(storage.robots[6].zone.mode==5 and storage.reports[2].total.alive==1)
assert(storage.robots[7].zone.surface==2 and storage.squads[storage.robots[7].squad_key].target==nest2)
assert(storage.robots[5].entity==lost and storage.robots[6].entity==allied and storage.robots[7].entity==away)
print("通过：原队丢失后重编、拆除后战区保留、就近托管、无前线自主索敌、不同地表和阵营隔离")

-- 故意让前导的寻路回调丢失。已经超前的队员则是正常等候，不该收到跟随或冲锋命令。
storage,game.surfaces={robots={},squads={}},{}
local pathworld=world()
local guide=unit(pathworld,1,0,force,"gpt")
local waiting=unit(pathworld,2,7,force,"claude")
local objective=nest(pathworld,601,95)
storage.squads[1]={members={[1]=true,[2]=true},target=objective}
events.change()
run(15)
assert(not storage.robots[2].nav and waiting.commandable.command.type==defines.command.stop)
local held=waiting.issued
events.on_ai_command_completed{unit_number=1,result=defines.behavior_result.fail}
run(15)
assert(storage.paths[77]==1)
local issued=guide.issued
run(570)
assert(storage.paths[77]==1 and guide.issued==issued and waiting.issued==held)
run(165)
assert(not storage.paths[77] and guide.commandable.command.destination==objective.position)
assert(guide.issued==issued+1 and waiting.issued==held+1 and pathworld.scans==1)
assert(storage.squads[1].formation.guide==2 and waiting.commandable.command.destination==objective.position)
events.on_script_path_request_finished{id=77,path={{position={x=-999,y=0}}},tick=game.tick}
assert(not storage.robots[1].nav.waypoints)
print("通过：寻路等候正常，超时后自动恢复，迟到的路径失效，超前队员接替失速领队")
