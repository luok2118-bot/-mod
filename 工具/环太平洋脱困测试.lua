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
prototypes={entity=setmetatable({},{__index=function() return proto end})}
local enemy,friend={},{}
local force={get_friend=function(f) return f==friend end,get_cease_fire=function() return false end}
game={forces={force,friend,enemy}}
local surface={index=1}
local entities,tiles,threats,blocked,orders,requests,sounds,team,nest
local function reset()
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
  assert(q.limit==1 and q.radius==38 and #q.force==1 and q.force[1]==enemy)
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
  e.teleport=function(to,s,raise,snap,check)
    assert(not s and not raise and not snap and check==1)
    if e.reject then return false end
    e.position=to
    e.transfers=(e.transfers or 0)+1
    return true
  end
  local r={type=kind,entity=e,squad_key=1,report={kills=8}}
  team.members[id],storage.robots[id]=true,r
  team.leader=team.leader or e
  mobility.stop(r,true)
  return r
end
local function march(tick)
  flight.step(tick)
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
entities={}
for x=-8,8 do
  for _,y in ipairs({-8,8}) do tiles[#tiles+1]={position=p(x,y)} tiles[#tiles+1]={position=p(y,x)} end
end
assert(not plan())
tiles={}
assert(#plan()==5)
print("通过：避开封闭坡道，墙或水面包围时整批等待，恢复通行后正常部署")

-- 其他成员在推进，受阻成员反复切换队位和请求，独立计时仍然生效。
local function jam(kind)
  reset()
  local guide=unit(1,10,"gpt")
  local r=unit(2,0,kind)
  prison(0,0,.55)
  for t=0,720 do
    guide.entity.position=p(10+t*.037)
    if t==330 or t==525 then mobility.stop(r) end
    march(t)
    if t<720 then assert(not r.flight and #sounds==0) end
    assert(not guide.flight)
  end
  assert(r.flight and r.watch.rounds==2 and not r.nav and not team.formation.reform_at)
  return r
end
for _,kind in ipairs({"gpt","claude","deepseek"}) do
  local r=jam(kind)
  local f=r.flight
  local e=r.entity
  local expected=f.to
  assert(f.distance>=4 and f.distance<=12 and f.name:find(kind,1,true))
  for t=721,795 do
    march(t)
    assert(e.position.x==0 and not r.nav)
    if t>=732 then
      local frame=t-732
      assert(f.layers.body.animation_frame==math.min(frame,63-frame))
      assert(f.layers.fire.animation_frame==f.layers.body.animation_frame)
      if frame==31 then assert(f.layers.body.target.y<f.layers.shadow.target.y-2) end
    end
  end
  for t=796,825 do march(t) end
  assert(not r.flight and not next(storage.flights) and e.position==expected and e.transfers==1)
  assert(r.entity==e and e.health==119 and e.quality=="rare" and r.report.kills==8)
  assert(r.nav and r.nav.target==nest and r.jump_after==2596 and not f.layers.body.valid)
  assert(#sounds==2 and sounds[1]=="pacific-rim-jump-lift" and sounds[2]=="pacific-rim-jump-land")
end
print("通过：三机型独立脱困、64 帧空中姿态和投影、起降双音效、原实体落地归队")

for _,cause in ipairs({"敌群","受伤","战斗","墙","被占","传送失败","失效","升级","目标消失"}) do
  local r=jam("claude")
  for t=721,750 do march(t) end
  local f=r.flight
  if cause=="敌群" then threats=1
  elseif cause=="受伤" then r.combat_until=1050
  elseif cause=="战斗" then team.battle={}
  elseif cause=="墙" then prison(f.to.x,f.to.y,2)
  elseif cause=="被占" then blocked=true
  elseif cause=="传送失败" then r.entity.reject=true
  elseif cause=="失效" then r.entity.valid=false
  elseif cause=="升级" then flight.reset()
  else nest.valid=false end
  for t=751,796 do flight.step(t) end
  assert(not r.flight and not next(storage.flights) and not r.entity.transfers,cause)
  assert(#sounds==1 and not f.layers.fire.valid and not f.wash.valid)
end
print("通过：敌人靠近、受击、交火、落点突变、引擎拒绝、实体失效、升级与目标消失均可中断且无残影")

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
print("通过：12 格内无安全落点，保留机甲并重试，禁止长距搬运")

-- 两台在同一处同时脱困，不得争抢同一落脚点。新开火或刚受伤时无条件拒飞。
reset()
local a=unit(1,0,"gpt")
local b2=unit(2,1.2,"deepseek")
prison(.6,0,1.5)
for _,pilot in ipairs({a,b2}) do
  assert(not flight.try(pilot,team,0,nest.position))
  pilot.watch={detached=true,rounds=2,checked=true}
  pilot.combat_until=300
  assert(not flight.try(pilot,team,299,nest.position))
  pilot.nav={attack=true}
  assert(not flight.try(pilot,team,300,nest.position))
  pilot.nav=nil
  assert(flight.try(pilot,team,300,nest.position))
end
local left,right=a.flight.to,b2.flight.to
assert((left.x-right.x)^2+(left.y-right.y)^2>=6.25)
for tick=301,376 do flight.step(tick) end
assert(a.entity.transfers==1 and b2.entity.transfers==1)
a.watch={detached=true,rounds=2,checked=true}
assert(not flight.try(a,team,377,nest.position))
print("通过：无停滞不飞，射击和受伤后禁飞，同时起飞互斥落点，落地冷却生效")

-- 找到可走路线时，哪怕要先后退也不能提前消耗短跳。
reset()
r=unit(1,0,"gpt")
wall(-6,-4,4,-3)
wall(3,-3,4,3)
wall(-6,3,4,4)
local back=false
for tick=0,1450 do
  march(tick)
  local e=r.entity
  if tick>=240 and e.order.destination then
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
