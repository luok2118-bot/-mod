-- Lua 5.4，模拟碰撞、AI 指令和路径事件。坐标、障碍和实体编号均为合成用例。
package.path="模组/环太平洋/?.lua;"..package.path
defines={command={go_to_location=1,stop=2,attack=3},distraction={none=0},behavior_result={fail=1}}
local navigation=require("navigation")
local formation=require("formation")
local mobility=require("mobility")
local assignment=require("assignment")
local function p(x,y) return {x=x,y=y or 0} end
local function box(l,t,r,b) return {left_top=p(l,t),right_bottom=p(r,b)} end
local terrain, entities, pending, force, enemy, narrow = {}, {}, {}, {}, {}, false
local surface={index=1}
surface.find_tiles_filtered=function(q) assert(q.collision_mask.player and q.area) return terrain end
surface.find_entities_filtered=function(q) assert(q.collision_mask.player and q.area) return entities end
surface.entity_prototype_collides=function() return narrow end
surface.request_path=function(q)
  assert(not q.pathfind_flags.allow_destroy_friendly_entities and not q.pathfind_flags.allow_paths_through_own_entities)
  pending[#pending+1]=q
  return #pending
end
local function wall(l,t,r,b,kind)
  local e={type=kind or "wall",valid=true,force=force,bounding_box=box(l,t,r,b)}
  entities[#entities+1]=e
  return e
end
local function unit(id,pos,kind)
  local e={name="pacific-rim-"..kind.."-mech",valid=true,position=pos,force=force,
    unit_number=id,commandable={},surface=surface,prototype={collision_box=box(-.5,-.5,.5,.5),
      collision_mask={layers={player=true}}}}
  e.commandable.set_command=function(c) e.commandable.command=c end
  local robot={entity=e,type=kind}
  storage.robots[id]=robot
  mobility.stop(robot,true)
  return robot
end
local function clear()
  storage={paths={},robots={},moving={}}
  terrain,entities,pending,narrow={},{},{},false
end
local function intersects(a,b)
  local l,r=b.left_top,b.right_bottom
  return a.x+.5>l.x and a.x-.5<r.x and a.y+.5>l.y and a.y-.5<r.y
end
local function valid(a)
  for _,e in ipairs(entities) do
    if e.type~="unit" and e.type~="gate" and intersects(a,e.bounding_box) then return false end
  end
  for _,t in ipairs(terrain) do
    local u=t.position
    if intersects(a,box(u.x,u.y,u.x+1,u.y+1)) then return false end
  end
  return true
end
local function verify(path,start)
  local last=start
  for _,to in ipairs(path) do
    for i=1,100 do
      local a=p(last.x+(to.x-last.x)*i/100,last.y+(to.y-last.y)*i/100)
      assert(valid(a), "路径穿越了实体或水面")
    end
    last=to
  end
  return last
end
clear()
local r=unit(1,p(0),"gpt")
wall(-6,-4,4,-3)
wall(3,-3,4,3)
wall(-6,3,4,4)
local path=assert(navigation.plan(r.entity,p(12),.25,1))
assert(verify(path,r.entity.position).x==12 and path[1].x<0)
print("通过：U 形死路先后退再绕出，逐段验证足底与建筑没有交叉")
entities={}
for y=-16,15 do
  if y~=6 then terrain[#terrain+1]={position=p(3,y)} end
end
wall(3,6,4,7,"gate")
path=assert(navigation.plan(r.entity,p(12),.25,1))
assert(verify(path,r.entity.position).x==12)
wall(3,6,4,7)
local around=assert(navigation.plan(r.entity,p(12),.25,1))
assert(verify(around,r.entity.position).x==12)
local outside=false
for _,a in ipairs(around) do if math.abs(a.y)>16 then outside=true end end
assert(outside,"被封死的闸口应扩大搜索范围绕过水面")
entities,terrain={},{}
wall(.5,-1,1.5,1)
wall(-1,.5,1,1.5)
wall(-1.5,-1,-.5,1)
wall(-1,-1.5,1,-.5)
assert(not navigation.plan(r.entity,p(20),.25,1))
print("通过：一格闸门、水面、封闭区域和禁止斜穿墙角")
entities={}
wall(2,-5,3,5)
local function side(route)
  -- 用实际穿过墙体中线的那一段取样。净空代价可能让路径提前开始横移。
  local last=p(0)
  for _,a in ipairs(route) do
    if last.x<2.5 and a.x>=2.5 then
      return last.y+(a.y-last.y)*(2.5-last.x)/(a.x-last.x)
    end
    last=a
  end
  error("未绕过障碍")
end
local y=side(navigation.plan(r.entity,p(12),.5,1))
local other=side(navigation.plan(r.entity,p(12),.5,1,{p(2.5,y)}))
assert(y*other<0)
local busy=other>0 and 6 or -6
wall(2,busy-.5,3,busy+.5,"unit")
assert(y*side(navigation.plan(r.entity,p(12),.5,1))>0)
print("通过：记住失败的出口，避开拥堵一侧")
local function nest(x,y)
  return {unit_number=9999,type="unit-spawner",valid=true,position=p(x,y),health=500,surface=surface,force=enemy}
end
local target=nest(100)
mobility.pursue(r,target,0)
mobility.failed{unit_number=1,result=1}
mobility.pursue(r,target,15)
assert(r.nav.request==1)
mobility.finished{id=1,tick=17}
assert(r.nav.local_route and not storage.paths[1] and not r.nav.retry)
local exit=verify(r.nav.waypoints,r.entity.position)
assert(exit.x>3)
for tick=30,450,15 do
  mobility.pursue(r,target,tick)
  local cmd=r.entity.commandable.command
  assert(cmd.type==1)
  if cmd.destination==target.position then break end
  r.entity.position=cmd.destination
end
assert(r.entity.commandable.command.destination==target.position)
mobility.failed{unit_number=1,result=1}
mobility.pursue(r,target,465)
assert(r.nav.request==2)
mobility.finished{id=2,tick=467,path={{position=p(16)},{position=p(21)},{position=p(22),needs_destroy_to_reach=true}}}
assert(r.nav.partial and r.nav.waypoints[#r.nav.waypoints].x==21)
print("通过：原生寻路失败后接入局部 A*，脱困后续行，遇拆障路线仅走安全前缀")

-- 前导被固定在路口，跟队机甲不能因为等待队位永远停止行动。
clear()
local squad={target=target,members={},progress_tick=0}
for i=1,12 do
  local robot=unit(i,p(0,(i%4-2)*2.5),i<=4 and "gpt" or i<=8 and "claude" or "deepseek")
  squad.members[i]=true
  if i==1 then squad.leader=robot.entity end
end
narrow=true
for t=0,180,15 do formation.march(squad,t) end
local original=squad.formation.guide
assert(squad.formation.reform_at and squad.formation.waiting==0)
for id in pairs(squad.members) do
  local robot=storage.robots[id]
  assert(robot.nav and not robot.nav.station and robot.nav.target==target)
end
local next_id=original==1 and 2 or 1
storage.robots[next_id].entity.position=p(26)
narrow=false
formation.march(squad,900)
assert(squad.formation.guide==next_id and not squad.formation.reform_at)
assert(squad.progress_tick==0,"重复路点不能刷新全队的战略计时")
print("通过：12 台队伍在窄路停滞 180 tick 后分流，绕过瓶颈后重新选前导")

-- 将矩形分配问题逐个与完整枚举的最小值比较，含负成本与并列最优解。
local function exhaustive(c,i,used)
  if i>#c then return 0 end
  local best=math.huge
  for j,v in ipairs(c[i]) do
    if not used[j] then
      used[j]=true
      best=math.min(best,v+exhaustive(c,i+1,used))
      used[j]=nil
    end
  end
  return best
end
for k=1,80 do
  local rows,cols=1+k%5,5+k%3
  local c={}
  for i=1,rows do
    c[i]={}
    for j=1,cols do c[i][j]=(i*47+k*j*31+i*j*43)%57-28 end
  end
  local result,total,seen=assignment.solve(c),0,{}
  for i=1,rows do
    local j=assert(result[i])
    assert(not seen[j])
    seen[j],total=true,total+c[i][j]
  end
  assert(exhaustive(c,1,{})==total)
end
print("通过：80 组矩形拦截分配与穷举最优值一致")

-- 导出只写请求者的本地文件，采集开始、结束和事件记录都不能改变机甲命令。
local trace=require("trace")
local texts,lines={},0
rendering={draw_line=function(q)
  assert(#q.players==1 and q.players[1]==4 and q.time_to_live==15 and q.surface==surface)
  assert(q.from.x and q.to.y and (q.to.x-q.from.x)^2+(q.to.y-q.from.y)^2<=48^2+.001)
  lines=lines+1
end}
script={active_mods={["pacific-rim"]="1.0.0"},mod_name="pacific-rim"}
local observer={index=4,force=force,surface=surface,position=p(1000),connected=true}
observer.print=function(t) observer.message=t[1] end
game={tick=6000,get_player=function(i) assert(i==4) return observer end}
helpers={write_file=function(file,data,append,to)
  assert(to==4 and file=="pacific-rim-path-6000-1.txt" and append==(#texts>0))
  texts[#texts+1]=data
end}
storage.squads={[1]=squad}
squad.zone={mode=3}
for _,r in pairs(storage.robots) do r.squad_key=1 end
trace.begin{player_index=4}
assert(not storage.traces and observer.message=="pacific-rim.trace-missing")
observer.selected=storage.robots[1].entity
local previous=observer.selected.commandable.command
local start_position=observer.selected.position
observer.selected.orientation=0
trace.begin{player_index=4}
trace.event({tick=6001,id=52,path={{position=p(3),needs_destroy_to_reach=true}}},1,true)
trace.event({tick=6002,result=1},1,false)
for t=6001,10200 do
  if t==6015 then observer.selected.orientation=.25 observer.selected.position=p(start_position.x+1,start_position.y) end
  if t==6030 then observer.selected.orientation=0 observer.selected.position=start_position end
  if storage.traces then trace.step(t) end
end
assert(not storage.traces and #texts==75 and observer.message=="pacific-rim.trace-done")
assert(texts[5]:find("face64 0 faceChanges 2 pathTurns 1",1,true))
assert(texts[6]:find("face64 0 faceChanges 0 pathTurns 0",1,true))
assert(texts[3]:find("obstacle 3.00,0.00",1,true) and texts[4]:find("result 1",1,true))
assert(observer.selected.commandable.command==previous)
assert(lines>0 and texts[2]:find("formation ",1,true) and texts[2]:find("locked ",1,true))
rendering=nil
print("通过：诊断覆盖 70 秒，记录寻路回调及引擎指令，仅写发起者文件且不干预命令")

-- 按实际步态推进机甲。模拟引擎对被建筑挡住的直达指令报错，异步寻路也返回空路径。
clear()
wall(-6,-4,4,-3)
wall(3,-3,4,3)
wall(-6,3,4,4)
local walker=unit(1,p(0),"gpt")
local objective=nest(52)
local unitEntity=walker.entity
local entered,retreated,escaped,attacked=false,false,false,false
for tick=0,2800 do
  if tick%15==0 then
    mobility.pursue(walker,objective,tick)
    if walker.nav.request then mobility.finished{id=walker.nav.request,tick=tick} end
    if walker.nav.local_route then entered=true end
  end
  mobility.step(tick)
  local cmd=unitEntity.commandable.command
  if cmd.type==defines.command.attack then
    attacked=cmd.target==objective
    break
  elseif cmd.type==defines.command.go_to_location then
    local a,to=unitEntity.position,cmd.destination
    local d=math.sqrt((to.x-a.x)^2+(to.y-a.y)^2)
    if d>cmd.radius then
      local u=math.min(unitEntity.speed/d,1)
      local next_pos=p(a.x+u*(to.x-a.x),a.y+u*(to.y-a.y))
      if valid(next_pos) then
        unitEntity.position=next_pos
        if next_pos.x< -6 then retreated=true end
        if next_pos.x>4 then escaped=true end
      else
        mobility.failed{unit_number=1,result=1}
      end
    end
  end
end
assert(entered and retreated and escaped and attacked, "未走完脱困、续行、接敌的完整流程")
print("通过：按实际步态绕出 U 形厂区，恢复长途行军，接近虫巢后发出攻击命令")

local corridor=require("corridor")
clear()
local scout=unit(1,p(0),"gpt")
local map={}
local path=assert(corridor.plan(map,scout.entity,p(80)))
verify(path,p(0))
local graph=map.graph
wall(8,-12,10,3)
local bypass,cost=corridor.plan(map,scout.entity,p(80))
assert(bypass and map.graph==graph and graph.changed>0 and graph.changed<#graph.nodes)
verify(bypass,p(0))
local old_exit=bypass[1]
scout.entity.position=p(2)
entities={}
wall(8,-3,10,12)
local updated,newcost=corridor.plan(map,scout.entity,p(80))
assert(updated and map.graph==graph and graph.km>0 and graph.changed>0)
verify(updated,p(2))
assert(old_exit.y*updated[1].y<0 or old_exit.y==0 or updated[1].y==0)
local _,cold=corridor.plan({},scout.entity,p(80))
assert(cold==newcost and cost>0)
local _,unchanged=corridor.plan(map,scout.entity,p(80))
assert(unchanged==newcost and graph.changed==0)
entities={}
local open,lower=corridor.plan(map,scout.entity,p(80))
assert(lower<newcost and #open==1 and map.graph==graph)
print("通过：D* Lite 复用窗口，前导移动和两次封路后重算局部边，拆墙后恢复直行")

clear()
local leader=unit(1,p(0),"gpt")
local mission=nest(80)
local group={members={[1]=true},leader=leader.entity,target=mission}
wall(11,-4,13,4)
formation.march(group,0)
assert(group.formation.corridor and leader.nav.shared and leader.nav.waypoints)
verify(leader.nav.waypoints,p(0))
local once=leader.nav.shared
formation.march(group,45)
assert(leader.nav.shared==once)
entities={}
formation.march(group,90)
assert(not leader.nav.shared and leader.nav.goal==mission.position)
print("通过：行军提前识别前方封路，实际接入共享路线，拆墙后恢复长途任务")

clear()
local follower=unit(1,p(0),"claude")
wall(2,-4,3,4)
assert(not mobility.shared(follower,mission,{p(5,0)},0,1))
local chain={p(0,5),p(4,5),p(4,0)}
assert(mobility.shared(follower,mission,chain,15,1))
assert(follower.nav.goal==chain[1],"不能隔墙切到回折路线的另一边")
print("通过：未走过的队员按自身碰撞验证共享路线入口，拒绝隔墙接入")

-- 同一起点连续增删两道墙与窄门，将增量修复的总代价与每轮全新建图进行比对。
clear()
local probe=unit(1,p(0),"gpt")
local memory={}
for frame=1,32 do
  entities={}
  local gap=(frame*11)%25-12
  wall(6,-26,8,gap-1.5)
  wall(6,gap+1.5,8,26)
  if frame%4~=0 then wall(14,-(frame%5+2),16,frame%9+3) end
  local route,price=corridor.plan(memory,probe.entity,p(80))
  local _,exact=corridor.plan({},probe.entity,p(80))
  assert(route and exact==price,"动态通道代价与重新建图不一致")
  verify(route,p(0))
end
print("通过：32 次窄门移动和临时封路，增量路线无碰撞，总代价逐次与重新建图一致")

do
  clear()
  local ground=require("ground")
  local e=unit(1,p(0),"gpt").entity
  local function continuous()
    local a=assert(ground.barrier(e,p(12),nil,12))
    local b=assert(ground.barrier(e,p(12,8),nil,12))
    return ground.connected(e,a,b)
  end
  for y=-1,5 do wall(6,y,7,y+1) end
  assert(continuous(),"同一道墙的不同墙段应连通")
  entities[4].valid=false
  entities[5].valid=false
  assert(not continuous(),"不能把有通道的两段墙合并")
  entities={}
  for y=-1,5 do terrain[#terrain+1]={position=p(6,y)} end
  assert(continuous(),"连续水面被误判为多道障碍")
  table.remove(terrain,4)
  table.remove(terrain,4)
  assert(not continuous(),"不同水面不能仅凭类型视为同一障碍")
  print("通过：分段墙、连续水面与可通行缺口的识别")
end

do
  clear()
  local a=unit(1,p(0),"claude")
  local b=unit(2,p(0,5),"gpt")
  local points={p(10),p(12,8),p(20,8)}
  assert(mobility.shared(a,mission,points,0,1))
  assert(mobility.shared(b,mission,points,0,1))
  local retained=b.nav.goal
  wall(5,-1,6,1)
  assert(mobility.shared(a,mission,points,15,1))
  assert(a.nav.goal==points[2] and b.nav.goal==retained and #points==3)
  wall(4,-10,5,10)
  assert(not mobility.shared(a,mission,points,30,1) and a.exhausted==points)
  print("通过：临时封路只修补受阻成员的游标，无出口时交还独立寻路")
end

do
  clear()
  local passage=require("passage")
  local ground=require("ground")
  local frontage=require("frontage")
  local f={slots={},axis=p(1),guide=1,target=mission,depth=2,extent=8,speed=.055}
  local team={}
  for i=1,8 do
    local y=(i-1)%4*3
    unit(i,p(i>4 and -3 or 0,y),"gpt")
    f.slots[i]={key=i,row=i>4 and 2 or 1,side=y,back=i>4 and 3 or 0}
  end
  local function inspect(t)
    local view=ground.view(storage.robots[1].entity,p(5),45)
    local records,wave=frontage.observe(f,view)
    passage.plan(f,team,records,wave,view,t)
    return records
  end
  wall(13,-1,14,1)
  local records=inspect(0)
  local first=assert(records[1].path,"短墙未分派绕行出口")
  local intact=assert(records[4].path)
  local q=first.point
  local block=wall(q.x-.6,q.y-.6,q.x+.6,q.y+.6)
  records=inspect(15)
  assert(records[4].path==intact,"局部封路重排了无关成员")
  assert(records[1].path~=first and #team.misses>0,"未记录失效出口")
  block.valid=false
  inspect(30)
  assert(#team.misses==0,"已拆除的障碍不应继续惩罚通道")
  inspect(150)
  assert(#team.misses>0 and #team.misses<=8)
  f.target=nest(120)
  inspect(165)
  assert(#team.misses==0,"换目标时仍沿用旧路径失败记忆")
  print("通过：分排选路、局部修补、临时失败记录和换巢清理")
end
