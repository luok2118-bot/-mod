-- 在仓库根目录执行。用合成障碍和引擎事件驱动真实的出仓、编队、脱困和起降逻辑。
package.path = "模组/环太平洋/?.lua;"..package.path
defines={command={go_to_location=1,stop=2,attack=3},distraction={none=0},behavior_result={fail=1},
  build_check_type={script=1}}
local staging=require("staging")
local formation=require("formation")
local ground=require("ground")
local mobility=require("mobility")
local flight=require("flight")
local rescue=require("rescue")
local encounter=require("encounter")
local function p(x,y) return {x=x,y=y or 0} end
local function box(x,y,u,v) return {left_top=p(x,y),right_bottom=p(u,v)} end
local proto={collision_box=box(-.5,-.5,.5,.5),collision_mask={layers={player=true}}}
local enemy,friend={},{}
local force={get_friend=function(f) return f==friend end,get_cease_fire=function() return false end}
game={forces={force,friend,enemy}}
local surface={index=1}
local entities,tiles,threats,blocked,orders,requests,sounds,team,nest
local sim=dofile("工具/环太平洋飞行模拟.lua")(surface,proto,function(e,c) e.order=c orders=orders+1 end)
local function step(tick)
  sim.step()
  flight.step(tick)
end
local function reset()
  sim.pulses,sim.reject,sim.paved={},false,nil
  entities,tiles,threats,blocked,orders,requests,sounds={},{},0,false,0,0,{}
  storage={paths={},robots={},moving={},flights={},squads={}}
  nest={position=p(200),unit_number=888,valid=true,type="unit-spawner",force=enemy,surface=surface,health=300}
  team={target=nest,members={},zone={mode=5,revision=1},revision=1,progress_tick=0}
  storage.squads[1]=team
end
surface.find_tiles_filtered=function(q) assert(q.collision_mask.player) return tiles end
surface.find_entities_filtered=function(q)
  if q.collision_mask then return entities end
  return {}
end
surface.count_entities_filtered=function(q)
  assert(q.limit==1 and q.radius==12 and #q.force==1 and q.force[1]==enemy)
  return threats
end
surface.can_place_entity=function(q) return not blocked and q.build_check_type==1 end
surface.entity_prototype_collides=function() return false end
surface.request_path=function() requests=requests+1 return requests end
surface.play_sound=function(q) sounds[#sounds+1]=q.path end
local function render(q)
  assert(q.target and q.surface==surface and q.time_to_live>0)
  q.valid=true
  q.destroy=function() assert(q.valid) q.valid=false end
  return q
end
rendering={draw_animation=render,draw_light=render}
local function wall(a,b,c,d)
  entities[#entities+1]={valid=true,type="wall",bounding_box=box(a,b,c,d),force=force}
end
local function prison(x,y,r)
  wall(x-r-1,y-r-1,x-r,y+r+1)
  wall(x+r,y-r-1,x+r+1,y+r+1)
  wall(x-r,y-r-1,x+r,y-r)
  wall(x-r,y+r,x+r,y+r+1)
end
local function unit(id,x,kind)
  local e={unit_number=id,position=p(x),name="pacific-rim-"..kind.."-mech-w4-c4",valid=true,
    force=force,surface=surface,quality="rare",health=119,prototype=proto,commandable={}}
  e.commandable.set_command=function(c) e.order=c orders=orders+1 end
  sim.attach(e)
  local r={type=kind,entity=e,squad_key=1,report={kills=8}}
  team.members[id],storage.robots[id]=true,r
  team.leader=team.leader or e
  mobility.stop(r,true)
  return r
end
local function march(tick)
  step(tick)
  if tick%15==0 then
    formation.march(team,tick)
    for key in pairs(storage.paths) do mobility.finished{id=key,tick=tick} end
  end
  mobility.step(tick)
end

reset()
local front={surface=surface,force=force,position=p(0)}
local function plan()
  return staging.plan(front,{{name="pacific-rim-gpt",quality="epic",count=5}},
    {{name="pacific-rim-gpt",x=0}},{gpt="gpt"})
end
wall(-2.4,-2.4,2.4,2.4)
assert(plan()[1].position.y==3.1)
prison(0,3.1,.6)
local out=assert(plan())
for _,v in ipairs(out) do
  assert(math.abs(v.position.x)>1.6 or math.abs(v.position.y-3.1)>1.6)
  assert(v.quality=="epic")
end
prison(0,0,7)
assert(not plan(),"不可从封闭院落穿墙部署到外围")
local inside=assert(staging.plan(front,{{name="pacific-rim-gpt",quality="epic",count=5}},
    {{name="pacific-rim-gpt",x=0}},{gpt="gpt"},0,true))
for _,v in ipairs(inside) do
  assert(math.abs(v.position.x)<7 and math.abs(v.position.y)<7,"总攻先落脚在院内，不穿墙出仓")
end
entities={}
for x=-8,8 do
  for _,y in ipairs({-8,8}) do tiles[#tiles+1]={position=p(x,y)} tiles[#tiles+1]={position=p(y,x)} end
end
assert(not plan())
tiles={}
assert(#plan()==5)
print("通过：避开封闭坡道，墙或水面包围时整批等待，恢复通行后正常部署")

-- 前导不受阻，只有后排需要起飞。已确认的障碍在第一次决策就越过。
local function jam(kind)
  reset()
  local guide=unit(1,10,"gpt")
  local r=unit(2,0,kind)
  prison(0,0,.55)
  march(0)
  assert(not guide.flight and r.flight and r.flight.start==0 and r.flight.windup==3)
  assert(r.flight.duration==math.ceil(r.flight.distance/.16)+r.flight.half and not r.nav and not team.formation.reform_at)
  return r
end
for _,kind in ipairs({"gpt","claude","deepseek"}) do
  local r=jam(kind)
  local f=r.flight
  local e=r.entity
  local expected=f.to
  assert(f.distance>=3 and f.distance<=5 and f.name:find(kind,1,true))
  local finish=f.start+f.windup+f.duration
  for t=1,finish-1 do
    march(t)
    assert(not r.nav)
    if t>=f.windup then
      assert(not e.valid and r.entity.type=="combat-robot")
      assert(storage.robots[r.entity.unit_number]==r and not storage.robots[e.unit_number])
      assert(f.layers.body.target.x==r.entity.position.x)
      assert(f.position.x==r.entity.position.x and f.position.y==r.entity.position.y)
      local frame=t-f.windup
      local pose=math.floor(31*math.min(frame,f.duration-1-frame,f.half-1)/(f.half-1)+.5)
      assert(f.layers.body.animation_frame==pose)
      assert(f.layers.fire.animation_frame==f.layers.body.animation_frame)
      if frame==f.half-1 then assert(f.layers.body.target.y<f.layers.shadow.target.y-2) end
    end
  end
  for t=finish,math.ceil(finish/15)*15 do march(t) end
  assert(not r.flight and not next(storage.flights) and math.abs(r.entity.position.x-expected.x)<.006)
  assert(#sim.pulses==4 and sim.pulses[1].name:find("ignition") and sim.pulses[4].name:find("soil"))
  assert(r.entity.name==e.name and r.entity.health==119 and r.entity.quality=="rare" and r.report.kills==8)
  assert(r.nav and r.nav.target==nest and r.jump_after==finish+6 and not f.layers.body.valid)
  assert(#sounds==2 and sounds[1]=="pacific-rim-jump-lift" and sounds[2]=="pacific-rim-jump-land")
end
print("通过：三机型独立脱困、短跳逐帧姿态和投影、起降双音效、空中实体和地面实体同位置交接")

for _,cause in ipairs({"受伤","战斗","墙","被占","创建失败","失效","升级","目标消失"}) do
  local r=jam("claude")
  local f=r.flight
  sim.paved={{name="concrete"}}
  local mid=f.start+f.windup+f.duration-f.half
  for t=1,mid do march(t) end
  assert(sim.pulses[3].name:find("paving"))
  local air=r.entity
  if cause=="受伤" then air.health=67 flight.cancel(r)
  elseif cause=="战斗" then r.engaged=true flight.cancel(r,{target=nest,role="cover"})
  elseif cause=="墙" then prison(f.to.x,f.to.y,2)
  elseif cause=="被占" then blocked=true
  elseif cause=="创建失败" then sim.reject=true
  elseif cause=="失效" then air.valid=false
  elseif cause=="升级" then flight.reset() flight.restore(r,mid)
  else nest.valid=false end
  for t=mid+1,mid+300 do
    if t==mid+22 then blocked,sim.reject=false,false end
    step(t)
  end
  assert(not r.flight and not next(storage.flights) and not air.valid,cause)
  assert(not f.layers.fire.valid and #sounds==(cause=="失效" and 1 or 2),cause)
  if cause=="受伤" then assert(r.entity.health==67) end
  if cause=="战斗" then assert(r.nav and r.nav.attack and r.nav.target==nest) end
end
print("通过：空中受击、接敌、改降、创建失败重试、失效、配置重建与目标消失均无残影")

reset()
local r=unit(1,0,"gpt")
prison(0,0,.55)
threats=1
for t=0,1300 do march(t) end
assert(not r.flight and #sounds==0)
local b={type="unit",valid=true,unit_number=456,surface=surface,position=p(1),force=enemy,health=200,name="big-biter"}
for t=1301,2300,15 do
  encounter.hit(team,r,b,t,function(_,other) return other==enemy end)
  mobility.step(t)
  assert(r.nav.attack and r.entity.order.target==b and not r.flight)
end
assert(#sounds==0)
print("通过：虫群围堵与连续受击均禁飞，近战机甲保留攻击")

reset()
r=unit(1,0,"gpt")
for t=0,1500,15 do
  if t==0 then mobility.pursue(r,nest,t) end
  r.nav.busy=true
  assert(not rescue.check(r,team,t,false))
end
assert(not r.flight and r.watch.rounds==0)
reset()
r=unit(1,0,"gpt")
for t=0,900,15 do
  r.entity.position=p(3*(t/15%2))
  if rescue.check(r,team,t,false) then assert(t==900) end
end
assert(r.watch.detached and r.watch.rounds==1 and not r.flight)
r.entity.position=p(9)
assert(not rescue.check(r,team,915,false) and not r.watch.detached)
print("通过：寻路繁忙不计失败，来回摆动触发步行绕行，恢复前进后停止升级")
reset()
r=unit(1,0,"gpt")
prison(0,0,14)
assert(not ground.landing(r.entity,nest.position,function() return false end))
for t=0,960 do march(t) end
assert(not r.flight and #sounds==0 and r.entity.valid)
print("通过：脚下空旷且前方 14 格才有障碍，原地受阻也不能当作起飞依据")

-- 两台在同一处同时脱困，不得争抢同一落脚点。新开火或刚受伤时无条件拒飞。
reset()
local a=unit(1,0,"gpt")
local b2=unit(2,1.2,"deepseek")
prison(.6,0,1.5)
for _,pilot in ipairs({a,b2}) do
  assert(not flight.try(pilot,team,0,nest.position))
  pilot.watch={detached=true,rounds=2,obstructed=0}
  pilot.combat_until=300
  assert(not flight.try(pilot,team,299,nest.position))
  pilot.nav={attack=true}
  assert(not flight.try(pilot,team,300,nest.position))
  pilot.nav=nil
  assert(flight.try(pilot,team,300,nest.position))
end
local left,right=a.flight.to,b2.flight.to
assert((left.x-right.x)^2+(left.y-right.y)^2>=6.25)
local until_tick=300+a.flight.windup+math.max(a.flight.duration,b2.flight.duration)
for tick=301,until_tick do step(tick) end
assert(a.entity.type=="unit" and b2.entity.type=="unit" and not a.flight and not b2.flight)
a.watch={detached=true,rounds=2,obstructed=0}
wall(a.entity.position.x+1,-12,a.entity.position.x+2,12)
assert(not flight.try(a,team,until_tick+1,nest.position))
print("通过：无障碍不飞，射击和受伤后禁飞，同时起飞互斥落点，落地冷却生效")

-- 已在步行绕路的机甲不能被强行拉回正向航线。
reset()
r=unit(1,0,"gpt")
wall(-6,-4,4,-3)
wall(3,-3,4,3)
wall(-6,3,4,4)
local back=false
-- 模拟引擎已同步找到有效绕行路线，沿途维持真实步态。
mobility.breakaway(r,nest,assert(require("navigation").plan(r.entity,nest.position,3,1)),0)
for tick=0,1450 do
  march(tick)
  local e=r.entity
  if e.order.destination then
    local from,to=e.position,e.order.destination
    local x,y=to.x-from.x,to.y-from.y
    local d=math.sqrt(x*x+y*y)
    if d>e.order.radius then
      local nextp=p(from.x+x*e.speed/d,from.y+y*e.speed/d)
      for _,v in ipairs(entities) do
        local lo,hi=v.bounding_box.left_top,v.bounding_box.right_bottom
        assert(nextp.x+.5<=lo.x or nextp.x-.5>=hi.x or nextp.y+.5<=lo.y or nextp.y-.5>=hi.y,
          ("步行碰撞 %d, %.3f %.3f -> %.3f %.3f, 路点 %.3f %.3f"):format(tick,from.x,from.y,nextp.x,nextp.y,to.x,to.y))
      end
      e.position=nextp
      if nextp.x< -6 then back=true end
    end
  end
end
assert(back and r.entity.position.x>8 and not r.flight and #sounds==0)
print("通过：受阻后先步行走出 U 形厂房，不用短跳")

reset()
r=unit(1,0,"gpt")
wall(-6,-4,4,-3)
wall(3,-3,4,3)
wall(-6,3,4,4)
local rear=p(14)
r.bypass_until=300
assert(mobility.follow(r,nest,rear,0,.85,true))
mobility.failed{unit_number=1,result=defines.behavior_result.fail}
assert(mobility.follow(r,nest,rear,15,.85,true))
assert(r.nav.station and r.nav.local_route and r.entity.order.destination.x<0 and #sounds==0)
mobility.pursue(r,b,30)
assert(r.nav.attack and r.entity.order.target==b and not r.nav.station)
print("通过：战圈外绕路归队，不起飞，进入射程立即切回攻击")

-- 从第一道碰撞边缘探测到远岸，验证分段游标和跨越多轮喷流动画后的落点。
reset()
r=unit(1,0,"deepseek")
for x=1,130 do tiles[#tiles+1]={position=p(x)} end
for tick=0,15 do
  march(tick)
  if tick==0 then
    assert(r.crossing and r.crossing.cursor>128 and not r.flight)
  end
end
local long=assert(r.flight)
assert(long.to.x>=132 and long.to.x<=134 and long.duration==math.ceil(long.distance/.16)+32 and not long.wash)
local end_tick=long.start+long.windup+long.duration
local last_x=0
for tick=16,end_tick-1 do
  march(tick)
  assert(r.flight==long and not r.nav)
  local body=long.layers.body
  if body then
    assert(body.animation_frame>=0 and body.animation_frame<32)
    assert(long.layers[1].animation_frame<64 and long.layers[-1].animation_frame>=0)
    assert(body.target.x>=last_x and body.target.x<=long.to.x and body.target.x-last_x<.161)
    last_x=body.target.x
  end
end
assert(r.entity.type=="combat-robot" and math.abs(r.entity.position.x-long.to.x)<.006)
march(end_tick)
assert(math.abs(r.entity.position.x-long.to.x)<.006 and r.entity.type=="unit" and not r.flight and not next(storage.flights))
print(("通过：连续水面 130 格，跨帧探测后在对岸 %.1f 格落地，飞行 %d tick，姿态、喷焰、阴影同步"):format(long.to.x,long.duration))

-- 树石必须在真实足底走廊中，且只有可摧毁的中立自然物能受到碾压。
local function obstacle(kind,x,y,owner,rock)
  local e={valid=true,type=kind,force=owner,destructible=true,health=400,
    bounding_box=box(x-.4,y-.4,x+.4,y+.4),prototype={count_as_rock_for_filtered_deconstruction=rock}}
  e.damage=function(amount,side,damage_type,source)
    assert(#sounds==0 and side==force and source==r.entity and damage_type=="physical")
    e.health=e.health-amount
    if e.health<=0 then e.valid=false end
  end
  entities[#entities+1]=e
  return e
end
reset()
r=unit(1,0,"claude")
local neutral={name="neutral"}
local tree=obstacle("tree",1,0,neutral)
local rock=obstacle("simple-entity",2,0,neutral,true)
local sideTree=obstacle("tree",1,.91,neutral)
local ally=obstacle("tree",3,0,force)
local prop=obstacle("simple-entity",4,0,neutral,false)
march(0)
assert(not tree.valid and not rock.valid and #sounds==1)
assert(ally.health==400 and sideTree.health==400 and prop.health==400 and r.flight)
print("通过：先碾碎挡路中立树石，保留侧面、友军和装饰物，之后才起飞越过实体障碍")

reset()
r=unit(1,0,"gpt")
obstacle("unit",1,0,force)
obstacle("character",2,0,force)
obstacle("car",2,0,force)
obstacle("gate",3,0,force)
for tick=0,1050 do march(tick) end
assert(r.watch.rounds>=2 and not r.flight and not r.crossing and #sounds==0)
print("通过：队友、玩家、车辆与己方可开启的门不会触发飞行")

-- 同队越障只共享落脚间距，不能借队友的障碍或沿用已经取消的落点。
reset()
local a1,a2=unit(1,0,"gpt"),unit(2,30,"claude")
wall(1,-3,2,3)
a1.watch,a2.watch={obstructed=0},{obstructed=0}
assert(flight.try(a1,team,60,nest.position))
local bank=a1.flight.to
assert(not flight.try(a2,team,60,nest.position))
wall(31,-3,32,3)
assert(flight.try(a2,team,75,nest.position) and a2.flight.to.x>=33)
flight.cancel(a1)
local a3=unit(3,0,"deepseek")
a3.watch={obstructed=0}
assert(flight.try(a3,team,90,nest.position))
assert(a3.flight.to.x==bank.x and a3.flight.to.y==bank.y)
local a4=unit(4,0,"claude")
a4.watch={obstructed=0}
assert(flight.try(a4,team,90,nest.position))
assert((a4.flight.to.x-bank.x)^2+(a4.flight.to.y-bank.y)^2>=6.25)
print("通过：逐机验证障碍与对岸，只在同队预约落点，取消起飞立即释放")

reset()
r=unit(1,0,"deepseek")
for x=1,35 do tiles[#tiles+1]={position=p(x)} end
r.watch={obstructed=0}
assert(flight.try(r,team,60,nest.position))
local course,available=r.flight,surface.can_place_entity
local original=course.to
surface.can_place_entity=function(q)
  if q.position.x==original.x and q.position.y==original.y then return false end
  return available(q)
end
for tick=61,course.start+course.windup+course.duration+120 do step(tick) end
surface.can_place_entity=available
assert(course.turn and not r.flight and (r.entity.position.x-course.to.x)^2+(r.entity.position.y-course.to.y)^2<.006^2)
assert(course.to.x~=original.x or course.to.y~=original.y)
print("通过：跨水途中临时占位，下降前转向并沿连续航线改降")

reset()
local own=unit(1,0,"gpt")
local neighbor={squad_key=2}
storage.robots[2]=setmetatable(neighbor,{__index=function(_,k)
  assert(k~="nav","不可读取另一支编队的导航计划")
end})
entities[1]={type="unit",force=force,unit_number=2,bounding_box=box(1,-.5,2,.5),valid=true,position=p(1.5)}
local _,cost=require("navigation").terrain(own.entity,p(0),20,43)
assert(cost[3] and not cost[12])
neighbor.squad_key,neighbor.nav=1,{cursor=1,waypoints={p(8)}}
_,cost=require("navigation").terrain(own.entity,p(0),20,43)
assert(cost[12])
print("通过：他队只占实际位置，同队才预估未来路径")

-- 旧版只有投影和起点实体。配置变更后应保留原机甲，清掉所有遗留图层。
reset()
r=unit(1,0,"gpt")
local old={id=1,layers={body=render{surface=surface,target=p(8),time_to_live=72}},
  wash=render{surface=surface,target=p(0),time_to_live=120}}
r.flight,storage.flights[1]=old,old
flight.reset()
flight.restore(r,300)
assert(not r.flight and not old.layers.body.valid and not old.wash.valid)
assert(r.entity.valid and r.entity.position.x==0 and r.entity.health==119)
print("通过：旧版起跳投影与烟幕安全清理，起点机甲保留")

-- 模拟丢失航段登记的空中实体。不能留下无形机器人或在墙内直接创建地面机甲。
r=jam("gpt")
for tick=1,11 do march(tick) end
local orphan=r.entity
flight.remove(r)
flight.restore(r,12)
assert(r.flight and r.flight.airborne and orphan==r.entity)
for tick=12,300 do step(tick) end
assert(not orphan.valid and not r.flight and r.entity.type=="unit" and ground.recheck(r.entity,r.entity.position))
print("通过：空中任务丢失时原位接管并安全着陆")

-- 单次航程超过原生战斗机器人默认寿命，飞行途中不能替换实体续航。
reset()
r=unit(1,0,"deepseek")
nest.position=p(1000)
for x=1,620 do tiles[#tiles+1]={position=p(x)} end
for tick=0,100 do march(tick) end
local air=r.entity
assert(r.flight and r.flight.duration>3600 and air.type=="combat-robot")
for tick=101,4200 do
  step(tick)
  if r.flight then assert(r.entity==air and air.valid) end
end
assert(not r.flight and not air.valid and r.entity.position.x>621)
print("通过：620 格跨水飞行超过一分钟，同一空中实体全程有效")
