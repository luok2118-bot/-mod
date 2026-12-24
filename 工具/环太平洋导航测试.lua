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
  for _,a in ipairs(route) do if math.abs(a.y)>4 then return a.y end end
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
local texts={}
script={active_mods={["pacific-rim"]="0.7.0"},mod_name="pacific-rim"}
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
trace.begin{player_index=4}
trace.event({tick=6001,id=52,path={{position=p(3),needs_destroy_to_reach=true}}},1,true)
trace.event({tick=6002,result=1},1,false)
for t=6001,10200 do if storage.traces then trace.step(t) end end
assert(not storage.traces and #texts==75 and observer.message=="pacific-rim.trace-done")
assert(texts[3]:find("obstacle 3.00,0.00",1,true) and texts[4]:find("result 1",1,true))
assert(observer.selected.commandable.command==previous)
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
