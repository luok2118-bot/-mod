-- 在仓库根目录用 Lua 5.4 运行。仅测脚本和合成几何，时间不包含游戏的原生寻路与渲染。
-- 用同一驱动对比旧版时，首个参数指定模组目录。旧版只报告指标。
local race_mode=arg and (arg[1]=="行军" or arg[2]=="行军")
local heading_mode=arg and (arg[1]=="转向" or arg[2]=="转向")
local old=arg and arg[1]~="行军" and arg[1]~="转向" and arg[1]
package.path=(old or "模组/环太平洋").."/?.lua;"..package.path
defines={command={go_to_location=1,stop=2,attack=3},distraction={none=0},behavior_result={fail=1},
  build_check_type={script=1}}
local mobility=require("mobility")
-- 对照 1.2.0 时仅在转向实验关闭旧版行军和追赶倍率，再加载避碰预测。
if heading_mode and old and mobility.march_factor then mobility.march_factor=1 end
local formation=require("formation")
local flight=require("flight")
local encounter=require("encounter")
local navigation=require("navigation")
local function p(x,y) return {x=x,y=y or 0} end
local function box(l,t,r,b) return {left_top=p(l,t),right_bottom=p(r,b)} end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function inside(q,b)
  return q.x+.5>b.left_top.x and q.y+.5>b.left_top.y and q.x-.5<b.right_bottom.x and q.y-.5<b.right_bottom.y
end
local force={name="player",get_friend=function() return false end,get_cease_fire=function() return false end}
local enemy={name="enemy"}
local function hostile(_,f) return f==enemy end
local surface={index=1}
game={forces={force,enemy},tick=0}
local proto={collision_box=box(-.5,-.5,.5,.5),collision_mask={layers={player=true}}}
local squad,target,objects,bugs,units,stats,withAllies,water
local function wall(l,t,r,b)
  objects[#objects+1]={valid=true,type="wall",force=force,bounding_box=box(l,t,r,b)}
end
local function blocked(q)
  for _,e in ipairs(objects) do if e.valid and inside(q,e.bounding_box) then return true end end
  if water and q.x+.5>water[1] and q.x-.5<water[2] then return true end
end
surface.entity_prototype_collides=function(_,q)
  if blocked(q) then return true end
  if withAllies then
    for _,r in ipairs(units) do
      local a=r.entity.position
      if r.entity.type=="unit" and math.abs(a.x-q.x)<1 and math.abs(a.y-q.y)<1 then return true end
    end
  end
  return false
end
surface.can_place_entity=function(q) return not surface.entity_prototype_collides(q.name,q.position) end
surface.find_tiles_filtered=function(q)
  stats.scans=stats.scans+1
  local tiles={}
  if water then
    local a,b=q.area[1],q.area[2]
    for x=math.max(water[1],math.floor(a[1])),math.min(water[2]-1,math.floor(b[1])) do
      for y=math.floor(a[2]),math.floor(b[2]) do tiles[#tiles+1]={position=p(x,y)} end
    end
  end
  return tiles
end
surface.find_entities_filtered=function(q)
  if not q.collision_mask then return bugs end
  return objects
end
surface.count_entities_filtered=function(q)
  for _,b in ipairs(bugs) do if b.valid and distance(q.position,b.position)<=q.radius then return 1 end end
  return 0
end
surface.request_path=function() stats.requests=stats.requests+1 return stats.requests end
surface.play_sound=function() end
local function render(q)
  q.valid=true
  q.destroy=function() q.valid=false end
  return q
end
rendering={draw_animation=render,draw_light=render}
local sim=dofile("工具/环太平洋飞行模拟.lua")(surface,proto,function(e,c)
  stats.orders=stats.orders+1
  e.commandable.command=c
end,function(e)
  assert(not blocked(e.position))
  stats.ground=stats.ground+1
end)
local function reset(count,goal,model)
  game.tick=0
  storage={paths={},robots={},moving={},flights={},squads={}}
  stats={waves=0,scans=0,requests=0,orders=0,peak=0,total=0,flown=0,air=0,ground=0}
  objects,bugs,units,withAllies,water={},{},{},false,nil
  target={unit_number=909,valid=true,health=2000,position=p(goal or 300),surface=surface,type="unit-spawner",force=enemy}
  squad={members={},target=target,zone={mode=5,revision=1},revision=1,progress_tick=0}
  storage.squads[1]=squad
  for i=1,count do
    local kind=model or i<=count*.4 and "gpt" or i<=count*.7 and "claude" or "deepseek"
    local e={unit_number=i,valid=true,type="unit",force=force,name="pacific-rim-"..kind.."-mech",health=300,max_health=300,
      position=p(-math.floor((i-1)/6)*2.5,((i-1)%6-2.5)*2.5),surface=surface,commandable={},prototype=proto}
    local r={entity=e,type=kind,squad_key=1}
    units[i],storage.robots[i],squad.members[i]=r,r,true
    sim.attach(e)
    e.commandable.set_command=function(c)
      stats.orders=stats.orders+1
      e.commandable.command=c
    end
    if old then e.teleport=function(q)
      assert(not blocked(q))
      e.position=q
      stats.ground=stats.ground+1
      return true
    end end
    mobility.stop(r,true)
  end
  squad.leader=units[1].entity
end
local function tick(t,freeze,sway)
  game.tick=t
  local before=os.clock()
  sim.step()
  flight.step(t)
  if mobility.work then mobility.work(t) end
  if t%15==0 then
    if not encounter.update(squad,t,hostile) then formation.march(squad,t) end
    for id in pairs(storage.paths) do mobility.finished{id=id,tick=t} end
  end
  if heading_mode and old then for _,r in ipairs(units) do r.boost=nil end end
  mobility.step(t)
  local ms=(os.clock()-before)*1000
  stats.peak=math.max(stats.peak,ms)
  stats.total=stats.total+ms
  local air=0
  for _,r in ipairs(units) do
    local e=r.entity
    if r.flight then
      air=air+1
      if r.flight.start==t and stats.wave~=t then
        stats.wave,stats.waves=t,stats.waves+1
      end
      if not r.lifted then
        r.lifted=r.flight.start
        stats.first=math.min(stats.first or r.lifted,r.lifted)
        stats.last=math.max(stats.last or r.lifted,r.lifted)
        stats.flown=stats.flown+1
      end
    elseif not freeze then
      local c=e.commandable.command
      local q=c.destination or c.target and c.target.position
      if q then
        local a=e.position
        local d=distance(a,q)
        local range=c.radius or require("prototypes.balance")[r.type].range
        if d>range then
          local k=math.min(e.speed,d)/d
          local dx,dy=(q.x-a.x)*k,(q.y-a.y)*k
          -- 只给前导施加横向绕人扰动，旋转速度向量，保证每一步的实际长度不变。
          if sway and squad.formation and squad.formation.guide==e.unit_number then
            local angle=math.sin(t*math.pi/45)*.4
            local c,s=math.cos(angle),math.sin(angle)
            dx,dy=dx*c-dy*s,dx*s+dy*c
          end
          local dest=p(a.x+dx,a.y+dy)
          if not blocked(dest) then e.position=dest end
        end
      end
    end
  end
  stats.air=math.max(stats.air,air)
end
local function span()
  local left,right,top,bottom=math.huge,-math.huge,math.huge,-math.huge
  for _,r in ipairs(units) do
    local q=r.entity.position
    left,right=math.min(left,q.x),math.max(right,q.x)
    top,bottom=math.min(top,q.y),math.max(bottom,q.y)
  end
  return right-left,bottom-top,right
end
local function report(label,extra)
  local depth,width,x=span()
  print(("%s 纵深 %.1f 横宽 %.1f 前锋 %.1f 搜地 %d 指令 %d 累计 %.1f ms 单帧峰值 %.1f ms %s"):format(
    label,depth,width,x,stats.scans,stats.orders,stats.total,stats.peak,extra or ""))
end
local function check(ok,msg) if not old then assert(ok,msg) end end

-- 固定起点和地面移速上限。统计队员的实际步进方向，排除外部干预的前导。
local function bearings(label,n,dy,sway)
  reset(n,430)
  target.position.y=dy
  local last,prev={},{}
  local turns,orders,stops,reverse,walk,progress=0,0,0,0,0,0
  local threshold=math.cos(math.rad(5))
  for t=0,2699 do
    if t==300 then stats.orders=0 end
    tick(t,false,sway and t>=300)
    for id,r in ipairs(units) do
      local e=r.entity
      local q=e.position
      check(e.speed<=r.cruise+1e-9,"超出底盘速度")
      if t>=300 and id~=squad.formation.guide then
        local a=last[id]
        local dx,dy=q.x-a.x,q.y-a.y
        local d=math.sqrt(dx*dx+dy*dy)
        if d<1e-7 then stops=stops+1
        else
          local advance=distance(a,target.position)-distance(q,target.position)
          if advance<0 then reverse=reverse+1 end
          if prev[id] and dx*prev[id].x+dy*prev[id].y<d*threshold then turns=turns+1 end
          walk,progress=walk+d,progress+advance
          prev[id]=p(dx/d,dy/d)
        end
      end
      last[id]=q
    end
  end
  orders=stats.orders
  local excess=100*(walk-progress)/walk
  print(("%s 队员转向≥5度 %d 倒走 %d 机帧 停步 %d 机帧 全队指令 %d 额外路程 %.3f%%"):format(
    label,turns,reverse,stops,orders,excess))
  check(reverse==0 and stops==0 and turns<=n and orders<=n*4 and excess<1.2,"开阔地反复纠偏、停步或绕远")
  check(stats.requests==0 and stats.waves==0,"开阔地不需要申请绕行或起飞")
end
if heading_mode then
  bearings("30 台平地",30,0,false)
  bearings("30 台领队避让",30,0,true)
  bearings("30 台斜向避让",30,238,true)
  bearings("10 台斜向避让",10,-190,true)
  if old then return end
  -- 不让模拟器替机甲推挤或穿人。沿命令积分，检查平地上每对机甲的 1 格足底。
  for _,spec in ipairs({{30,0},{30,180},{100,-371}}) do
    reset(spec[1],430)
    target.position.y=spec[2]
    for t=0,2699 do
      tick(t)
      if t%5==0 then
        for i,r in ipairs(units) do
          local a=r.entity.position
          for j=1,i-1 do
            local b=units[j].entity.position
            assert(math.abs(a.x-b.x)>=1 or math.abs(a.y-b.y)>=1,
              ("空地队位相撞，人数 %d，时刻 %d，编号 %d 和 %d"):format(spec[1],t,i,j))
          end
        end
      end
    end
  end
  print("通过：30 台正向、斜向与 100 台斜向直行，采样足底无重叠")

  reset(30,320)
  tick(0)
  local guide=storage.robots[squad.formation.guide]
  local original=guide.entity.commandable.command
  assert(original.pathfind_flags.prefer_straight_paths and original.destination.x>38)
  wall(20,-30,22,30)
  tick(15)
  assert(guide.nav.goal.x<20 and guide.nav.goal.x>0 and not guide.flight)
  objects={}
  tick(30)
  assert(guide.nav.line and guide.nav.goal.x>38)
  target.position=p(-100,210)
  tick(45)
  for _,r in ipairs(units) do
    assert(r.nav and r.nav.goal.y>r.entity.position.y and r.nav.goal.x<r.entity.position.x)
  end
  bugs[1]={valid=true,unit_number=701,position=p(-2),health=300,
    name="big-biter",type="unit",force=enemy,surface=surface}
  tick(60)
  for _,r in ipairs(units) do assert(r.nav.attack and not r.nav.line and r.entity.speed<=r.cruise) end
  print("通过：临时筑墙立即缩短路段，拆墙后继续直行，改目标立即转向，接敌立即开火")

  reset(10,320)
  tick(0,true)
  local pilot=storage.robots[squad.formation.guide]
  local origin=pilot.entity.position
  for t=15,135,15 do
    pilot.entity.position=p(origin.x,origin.y+(t%30==0 and 0 or .6))
    tick(t,true)
    if t==60 then
      assert(pilot.nav.refocused and math.abs(distance(pilot.nav.goal,origin)-8)<.01)
    end
  end
  assert(stats.orders==30 and pilot.nav.advanced==0,"横摆只重试一次，不能刷新前进时间")
  tick(150,true)
  assert(not pilot.nav.station and pilot.bypass_until,"长期横摆须退出直行并重新寻路")
  print("通过：横向摆动不计为前进，直行重试不掩盖持续受阻")
  return
end

-- 一旦树木死亡，除 valid 外访问任何字段都像游戏中的 LuaEntity 一样抛错。
local function tree(l,t,r,b,kind)
  local hits=0
  local fields={valid=true,type=kind or "tree",force={name="neutral"},health=120,
    destructible=true,prototype={count_as_rock_for_filtered_deconstruction=true},bounding_box=box(l,t,r,b)}
  local e=setmetatable({},{__index=function(_,key)
    if not fields.valid and key~="valid" then error("失效实体访问 "..key) end
    return fields[key]
  end})
  fields.damage=function(amount,owner,damage,source)
    assert(fields.valid and owner==force and damage=="physical" and source.valid)
    hits=hits+1
    fields.health=fields.health-amount
    fields.valid=fields.health>0
  end
  objects[#objects+1]=e
  return e,function() return hits end
end

-- 每台都要越过规定的距离，未到达者不能被平均用时掩盖。
local function race(label,count,limit,waves,layout)
  reset(count,320)
  if layout then layout() end
  local first,bulk,last,stops=nil,nil,nil,0
  local guide
  for t=0,12000 do
    tick(t)
    if waves==7 and stats.wave==t then
      guide=guide or storage.robots[squad.formation.guide]
      check(storage.robots[squad.formation.guide]==guide,"领队状态良好时连续越障不应反复换列")
    end
    local n=0
    for _,r in ipairs(units) do
      check(r.flight and r.flight.airborne or r.entity.speed<=r.cruise+1e-9,"行军速度超出底盘上限")
      if r.entity.position.x>=240 then n=n+1 end
      if not r.flight and r.entity.commandable.command.type==defines.command.stop then stops=stops+1 end
    end
    if n>=1 and not first then first=t end
    if n>=math.ceil(count*.9) and not bulk then bulk=t end
    if n==count then last=t break end
  end
  local function time(t) return t and ("%.2f"):format(t/60) or "超时" end
  report(label,("通过 240 格 首台 %s 秒 九成 %s 秒 末台 %s 秒 停步 %d 机帧 越障落地 %d 次 起飞批次 %d"):format(
    time(first),time(bulk),time(last),stops,stats.ground,stats.waves))
  check(last and last<=60*limit and last-first<=math.ceil(math.sqrt(count)*2.55/.034),label.." 未在时限内全员通过")
  check(stats.ground==count*waves and stats.waves==waves,label.." 不应逐批起飞或跳过无障碍路段")
  check(stats.requests==0,label.." 不应申请额外路径")
  if not layout then check(stops==0 and stats.orders<count*12,"空地不停车、不频繁重发") end
end
if race_mode then
  race("30 台平地",30,125,0)
  race("30 台连续墙",30,100,7,function()
    for x=30,210,30 do wall(x,-60,x+2,60) end
  end)
  race("30 台斜岸",30,125,1,function()
    for y=-22,22,2 do wall(70+y*.65,y,81+y*.65,y+2) end
  end)
  race("30 台宽水面",30,90,1,function() water={30,150} end)
  race("100 台平地",100,130,0)
  race("100 台横墙",100,130,1,function() wall(45,-50,48,50) end)
  if not old then
    race("30 台连续林带",30,130,0,function()
      for x=35,210,35 do
        for k=0,3 do tree(x+k,-40,x+k+.6,40,k%2==1 and "simple-entity" or "tree") end
      end
    end)
  end
  return
end

if not old then
  reset(30)
  -- 足够多的墙段使测试覆盖密集地形的分桶查询。
  for y=-16,15 do wall(25,y,26,y+1) end
  local plant,hits=tree(1,-8,1.5,8)
  local rock,crush=tree(1.8,-8,2.1,8,"simple-entity")
  tick(0)
  assert(not plant.valid and hits()==1 and not rock.valid and crush()==1,"同队清除后同一帧应继续检查下一个障碍")
  assert(stats.air==0)
  print("通过：同帧共享树石失效后不再调用 API，清障不会借机起飞")
end

reset(30)
-- 一侧厂房擦过外翼，中央有足够通行空间。
wall(-10,7.2,130,11)
withAllies=true
for t=0,1499 do tick(t) end
local depth,width,x=span()
report("沿厂房行军 25 秒")
check(depth<19 and width>7 and x>35,"单侧擦障不能将整队挤成一列或原地等待")

reset(30)
wall(3,-50,5,50)
for t=0,299 do tick(t) end
report("横墙 5 秒",("起跳 %d 同时在空中最多 %d 落地 %d"):format(stats.flown,stats.air,stats.ground))
check(stats.flown==30 and stats.air==30 and stats.ground==30,"整队应同时翻越封路墙")
check(stats.last==0 and stats.first==0,"近墙未在第一轮同时起跳")

reset(30,63)
for i,r in ipairs(units) do r.entity.position=p(-(i-1)*2.1) end
local ready,front
for t=0,5999 do
  tick(t)
  local count,active=0,0
  for _,r in ipairs(units) do
    if distance(r.entity.position,target.position)<=47 then count=count+1 end
    if r.nav and r.nav.attack then active=active+1 end
  end
  if active>0 then ready=count front=t break end
end
report("旧档长队首次攻巢",("进入 47 格 %d 首次攻击指令 %d tick"):format(ready or 0,front or -1))
check(ready and ready>=24,"前排首次攻击时主力尚未跟上")

reset(30)
for i=1,120 do
  bugs[i]={valid=true,unit_number=1000+i,position=p(14+i%16,i%19-9),health=300,
    name="big-biter",type="unit",force=enemy,surface=surface}
end
for t=0,45 do tick(t,true) end
report("30 台对 120 只虫，4 轮决策")
for _,r in ipairs(units) do assert(r.nav.attack and r.nav.fight) end

reset(30,63)
for i,r in ipairs(units) do r.entity.position=p(-(i-1)*2.1) end
bugs[1]={valid=true,unit_number=8888,position=p(63),health=2000,
  name="behemoth-biter",type="unit",force=enemy,surface=surface}
local supported,contact
for t=0,3500 do
  tick(t)
  if squad.battle then
    supported,contact=0,t
    for _,r in ipairs(units) do
      if r.engaged and r.nav.attack and r.nav.target==bugs[1] then supported=supported+1 end
    end
    break
  end
end
report("长队首次遭遇虫群",("同时接敌 %d 首次接敌 %d tick"):format(supported or 0,contact or -1))
check(supported and supported>=24,"接敌前必须收拢主力，既有长队不能分批送死")

if old then return end

reset(30)
for y=-30,29 do wall(21,y,22,y+1) end
tick(0)
for _,r in ipairs(units) do
  local order=r.entity.commandable.command
  assert(order.destination and order.destination.x<20.5 and order.destination.x>r.entity.position.x,
    "到墙前只提交通往近侧的路段")
end
for t=1,600 do tick(t) end
assert(stats.ground==30 and stats.waves==1 and stats.requests==0)
print("通过：分段长墙前无隔墙指令，全部成员一次越过")

reset(30)
water={4,29}
withAllies=true
local checked=false
for t=0,440 do
  tick(t)
  if not checked and stats.air==30 then
    checked=true
    for i,r in ipairs(units) do
      assert(r.flight.to.x>=30)
      for j=1,i-1 do
        assert(distance(r.flight.to,units[j].flight.to)>=2.5,"越障落点重叠")
      end
    end
  end
end
report("跨越 25 格水面",("起飞 %d 落地 %d"):format(stats.flown,stats.ground))
assert(checked and stats.ground==30 and not next(storage.flights),"多列跨水未能同批落地")

reset(30)
wall(3,-50,5,50)
for i=1,3 do units[i].combat_until=1000 end
for t=0,10 do tick(t) end
assert(next(storage.flights) and stats.air==27 and not units[1].flight and not units[2].flight and not units[3].flight)
local attacker={valid=true,unit_number=501,position=p(1),health=500,
  name="big-biter",type="unit",force=enemy,surface=surface}
bugs={attacker}
encounter.hit(squad,units[10],attacker,11,hostile)
assert(units[10].flight.interrupted and units[10].flight.order.target==attacker)
for t=11,220 do tick(t) end
assert(not next(storage.flights) and units[10].nav.fight)
for i,r in ipairs(units) do
  encounter.hit(squad,r,attacker,11,hostile)
  assert(not r.flight and r.nav.attack and r.nav.target==attacker)
end
print("通过：整队起飞排除最近受伤者，空中遇袭安全降落后立即保持攻击")

reset(30,320,"deepseek")
water={4,20}
bugs[1]={valid=true,unit_number=8727,position=p(22),health=2000,
  name="behemoth-biter",type="unit",force=enemy,surface=surface}
tick(0)
assert(stats.air==0 and squad.battle and units[1].nav.attack and units[1].braced,
  "能开火的远程机甲应立即隔岸攻击")

reset(30,320,"gpt")
water={4,20}
bugs[1]={valid=true,unit_number=8787,position=p(25),health=2000,
  name="behemoth-biter",type="unit",force=enemy,surface=surface}
for t=0,400 do
  tick(t)
  if t==0 then assert(stats.air==30,"隔水且全队射程外的守军不应导致隔岸空等") end
end
assert(stats.ground==30 and squad.battle,"应先越障，再在对岸交战")
for _,r in ipairs(units) do assert(r.nav.attack and not r.flight and r.nav.target==bugs[1]) end
print("通过：近战全员同帧过河，接敌后保持攻击")

reset(30)
units[29].entity.position=p(-80)
units[30].entity.position=p(-100)
for t=0,719 do tick(t) end
local _,_,advance=span()
assert(advance>21 and units[29].solo and units[30].solo)
assert(not squad.formation.staging and not units[1].flight)
print("通过：两台落后 80 格以上时主力不停步，落后者独立推进")

-- 前排进入战斗，后排在另一个局部分组且还没有射界。后排不能等到
-- 敌人走到自己射程内才响应，也不能为了追上前排放弃原有越障路线。
local function spread(block)
  reset(30)
  for i=22,30 do units[i].entity.position=p(-26,(i-26)*2) end
  if block then wall(-18,-32,-17,32) end
  bugs={{valid=true,unit_number=702,position=p(20),health=500,
    name="big-biter",type="unit",force=enemy,surface=surface}}
  return encounter.update(squad,0,hostile)
end
assert(spread(false))
for i,r in ipairs(units) do
  assert(r.nav.attack and r.nav.fight and r.nav.target==bugs[1] and r.nav.pace==1)
  if i>=22 then assert(r.role=="reinforce" and not r.flight) end
end
local issued=stats.orders
assert(encounter.update(squad,15,hostile) and stats.orders==issued,"未换敌时不反复打断攻击")
assert(not spread(true))
for i=22,30 do assert(not units[i].engaged,"隔墙不能锁死后排") end
objects={}
assert(encounter.update(squad,15,hostile),"清障后后排应立即投入战斗")
bugs[1].valid=false
assert(not encounter.update(squad,30,hostile))
formation.march(squad,30)
for _,r in ipairs(units) do assert(r.nav.target==target and not r.engaged) end
print("通过：30 台分组接敌、后排同轮跟进、隔墙保护和清场后续攻")

reset(30)
local attempts=0
local original=navigation.advance
navigation.advance=function(state,budget)
  attempts=attempts+1
  assert(budget and budget<=240)
  return original(state,budget)
end
for _,r in ipairs(units) do
  r.crowded=true
  assert(mobility.detour(r,target,0,1,{}))
end
mobility.engage(units[2],attacker,1,"cover")
local completed=0
for t=1,600 do
  local before=attempts
  mobility.work(t)
  assert(attempts-before<=1,"同帧集中运行多次局部寻路")
  if not storage.local_searches then completed=t break end
end
navigation.advance=original
assert(completed>0 and units[2].nav.fight and units[2].nav.target==attacker)
for i,r in ipairs(units) do
  assert(i==2 or r.nav.waypoints and not r.nav.planning)
end
print(("通过：30 次同时申请脱困，陈旧任务无效，其余 29 条路线分 %d 帧完成"):format(completed))

reset(30)
for _,r in ipairs(units) do
  r.crowded=true
  mobility.pursue(r,target,0)
  mobility.failed{unit_number=r.entity.unit_number,result=defines.behavior_result.fail}
  mobility.pursue(r,target,1)
end
assert(stats.requests==0)
for t=1,15 do
  mobility.work(t)
  assert(stats.requests==t*2)
end
print("通过：30 次同时报错，每帧最多提交两次原生寻路")

reset(10)
wall(4,-50,6,50)
for t=0,250 do tick(t) end
assert(stats.flown==10 and stats.air==10 and stats.ground==10)
print("通过：常规 4/3/3 小队也能同批越障")

reset(30)
-- 只有最外侧一列被短墙挡住，禁止其他成员借机无障碍起跳。
wall(3,5.65,4,7)
for t=0,60 do tick(t,true) end
for i,r in ipairs(units) do
  if i%6~=0 then assert(not r.flight and not r.lifted) end
end
assert(stats.air>0 and stats.air<=5)
print("通过：局部墙体只触发真实受阻的成员")

for _,model in ipairs({"gpt","claude","deepseek"}) do
  reset(30,240,model)
  wall(14,-40,20,-1.2)
  wall(14,1.2,20,40)
  for t=0,1100 do tick(t) end
  local length,breadth,head=span()
  report(model.." 单兵种穿过窄门",("已越障 %d"):format(stats.ground))
  check(head-length>21 and length<18 and breadth>9,"经过窄口后应恢复多排")
end
