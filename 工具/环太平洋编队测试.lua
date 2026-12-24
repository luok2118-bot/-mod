-- 模拟原生移动指令，每 tick 使用实际步态限速推进。只验证编队控制，不代替引擎碰撞。
package.path = "模组/环太平洋/?.lua;" .. package.path
defines = {command = {go_to_location=1,stop=2,attack=3},distraction={none=0}}
local formation = require("formation")
local mobility = require("mobility")
local encounter = require("encounter")
local team, target, surface, tight, tick, bugs
local force, enemy = {}, {}
game = {forces={force,enemy}}
local function hostile(_,other) return other==enemy end
local function reset()
  storage = {robots={}, moving={}, paths={}}
  tight, tick, bugs = false, 0, {}
  surface = {entity_prototype_collides=function() return tight end,find_entities_filtered=function() return bugs end}
  target = {position={x=1500,y=0},valid=true,type="unit-spawner",health=200,unit_number=100,force=enemy,surface=surface}
  team={target=target,members={},zone={mode=5,revision=1},revision=1}
  for id=1,10 do
    local model=id<=4 and "gpt" or id<=7 and "claude" or "deepseek"
    local e={unit_number=id,position={x=0,y=((id-1)%4-1)*2.65},surface=surface,valid=true,
      name="pacific-rim-"..model.."-mech",force=force,commandable={},prototype={}}
    e.commandable.set_command=function(c) e.order=c end
    local r={entity=e,type=model}
    team.members[id],storage.robots[id]=true,r
    mobility.stop(r,true)
  end
  team.leader=storage.robots[5].entity
end
local function run(n,check)
  for i=1,n do
    if tick%15==0 then formation.march(team,tick) end
    mobility.step(tick)
    for key in pairs(team.members) do
      local e=storage.robots[key].entity
      assert(e.speed<=storage.robots[key].cruise,"移动速度超出底盘上限")
      local goal=e.order.destination
      if goal and not e.blocked then
        local p=e.position
        local dx,dy=goal.x-p.x,goal.y-p.y
        local d=math.sqrt(dx*dx+dy*dy)
        if d>e.order.radius then
          local m=math.min(e.speed,d)/d
          e.position={x=p.x+dx*m,y=p.y+dy*m}
        end
      end
    end
    if check then check(tick,team) end
    tick=tick+1
  end
end
local function bounds(model)
  local lo,hi=math.huge,-math.huge
  for _,r in pairs(storage.robots) do
    if r.type==model then lo=math.min(lo,r.entity.position.x) hi=math.max(hi,r.entity.position.x) end
  end
  return lo,hi
end
reset()
run(1200)
local front,head=bounds("gpt")
local middle,gun=bounds("claude")
local tail,rocket=bounds("deepseek")
assert(front>gun+1 and middle>rocket+1 and head-tail<12,"纵深失控或后排超车")
local guide=team.formation.guide
local lead=storage.robots[guide].entity
local axis={gpt=0,claude=0,deepseek=0}
for _,slot in ipairs(team.formation.slots) do
  local r=storage.robots[slot.key]
  local p=r.entity.position
  axis[r.type]=axis[r.type]+p.y/(r.type=="gpt" and 4 or 3)
  assert(math.abs(p.y-lead.position.y-slot.side)<.5)
  assert(math.abs(lead.position.x-p.x-slot.back)<1.5)
end
assert(math.abs(axis.gpt-axis.claude)<.2 and math.abs(axis.gpt-axis.deepseek)<.2, "奇偶排偏离队形中轴")
print(("通过：4/3/3 队形行军 20 秒，三线有序，队伍纵深 %.2f 格"):format(head-tail))
tight=true
run(950)
assert(team.formation.width==0)
for i,slot in ipairs(team.formation.slots) do
  local p=storage.robots[slot.key].entity.position
  assert(math.abs(p.y-lead.position.y)<.8 and math.abs(lead.position.x-p.x-((slot.rank or i)-1)*2.1)<1.6)
end
tight=false
local lastSlot=team.formation.slots[10]
local gateEnd=team.formation.step
repeat run(15) until team.formation.width==1 or team.formation.step-gateEnd>=18.9
assert(team.formation.width==1 and team.formation.step-gateEnd<18.9 and lastSlot.width==0,
  "前导离开窄路时队尾不应提前展开")
run(770)
assert(team.formation.width==1 and select(1,bounds("gpt"))>select(2,bounds("claude")))
print("通过：障碍前收为纵列，队尾走出窄路后恢复原阵形")
lead.valid=false
team.members[guide]=nil
mobility.remove(guide,storage.robots[guide])
run(30)
assert(team.formation.guide~=guide and #team.formation.slots==9 and team.target==target)
local nextLead=storage.robots[team.formation.guide].entity
local last=nextLead.position
target.position={x=last.x,y=last.y+300}
run(150)
local trail=team.formation.trail
assert(trail[#trail].fy>.95 and team.formation.fx<.1)
local tailUnit=storage.robots[team.formation.slots[9].key].entity
assert(tailUnit.position.y<nextLead.position.y+2 and tailUnit.order.destination~=target.position)
print("通过：前导阵亡后重新排位，队员沿实际转弯轨迹跟进")
reset()
run(180)
local follower=storage.robots[team.formation.slots[2].key]
follower.nav.failed=true
run(15)
assert(not follower.nav.station and follower.bypass_until)
assert(not team.formation.narrow_until and team.formation.width==1,"单台跟随失败不能迫使全队排成纵列")
run(390)
assert(follower.nav.station)
print("通过：单机受阻后绕开队位，恢复跟队")
local function threat(id,x,y)
  return {type="unit",name="big-biter",force=enemy,position={x=x,y=y},health=300,
    valid=true,unit_number=id,surface=surface}
end
local p=team.leader.position
bugs={threat(11,p.x+15,p.y-2),threat(12,p.x+15,p.y+2)}
assert(encounter.update(team,tick,hostile))
assert(not team.formation and team.battle.guard)
local guard=storage.robots[team.battle.guard]
local assignments={}
for i=1,4 do
  local r=storage.robots[i]
  if r~=guard then assignments[r.nav.target.unit_number]=true end
end
assert(assignments[11] and assignments[12],"前排不能全挤在同一个目标")
local rear=storage.robots[9]
local attacker=threat(13,rear.entity.position.x-2,rear.entity.position.y)
encounter.hit(team,rear,attacker,tick+1,hostile)
assert(team.battle.focus==attacker and guard.nav.target==attacker)
print("通过：分线拦截、后排贴身护卫和受击优先集火")

-- 后卫与主力相隔 60 格，同一 tick 两头同时挨打，彼此不能抢走对方的响应。
reset()
run(450)
local tail=storage.robots[10]
local head=storage.robots[team.formation.guide]
tail.entity.position={x=head.entity.position.x-60,y=head.entity.position.y}
local rearBug=threat(20,tail.entity.position.x-1,tail.entity.position.y)
local headBug=threat(21,head.entity.position.x+1,head.entity.position.y)
local previous=head.entity.position.x
encounter.hit(team,tail,rearBug,tick,hostile)
assert(tail.engaged and tail.nav.attack and tail.nav.target==rearBug)
run(45)
assert(head.entity.position.x>previous and #team.formation.slots==9)
for id=1,9 do assert(storage.robots[id].nav.target~=rearBug) end
headBug.position.x=head.entity.position.x+1
encounter.hit(team,tail,rearBug,tick,hostile)
encounter.hit(team,head,headBug,tick,hostile)
assert(head.engaged and head.nav.attack and head.nav.target==headBug)
assert(tail.nav.attack and tail.nav.target==rearBug and tail.cell~=head.cell)
assert(team.cells[head.cell].focus==headBug and team.cells[tail.cell].focus==rearBug)
headBug.valid=false
bugs={rearBug}
assert(not encounter.update(team,tick+30,hostile))
formation.march(team,tick+30)
assert(not head.engaged and tail.engaged and #team.formation.slots==9)
assert(tail.nav.target==rearBug and head.nav.target==target)
print("通过：9+1 分线作战，后卫遇袭不回拉主力，同帧双向反击，一侧肃清立即续行")

-- 让每种升级底盘分别落后 120 格，验证追赶、独立攻巢及回归。模拟器按真实速度积分。
for _,id in ipairs({4,7,10}) do
  reset()
  target.position.x=1000
  local straggler=storage.robots[id]
  straggler.entity.name=straggler.entity.name.."-w0-c4"
  mobility.stop(straggler,true)
  run(600)
  local guide=storage.robots[team.formation.guide]
  local pace=guide.nav.pace
  local initial=straggler.entity.position
  straggler.entity.position={x=initial.x-120,y=initial.y}
  run(615)
  assert(straggler.solo and straggler.nav.pace==1 and straggler.nav.target==target)
  assert(not straggler.nav.station and guide.nav.pace==pace)
  local count=615
  while count<24000 and straggler.solo do run(15) count=count+15 end
  assert(count<24000 and not straggler.solo and straggler.nav.station)
  print(("通过：%s 落后 120 格，主力未减速，独立突击后 %.2f 秒重回编队"):format(straggler.type,count/60))
end
reset()
run(480)
local isolated=storage.robots[10]
local vanguard=storage.robots[team.formation.guide]
local spot=vanguard.entity.position
isolated.entity.position={x=spot.x-30,y=spot.y}
local flanker=threat(30,spot.x-29,spot.y)
bugs={flanker}
encounter.hit(team,isolated,flanker,tick,hostile)
formation.march(team,tick)
assert(isolated.engaged and storage.robots[8].engaged and storage.robots[8].nav.attack)
assert(not vanguard.engaged and vanguard.nav.target==target)
for i=1,4 do assert(not storage.robots[i].engaged) end
print("通过：远程队友只在射界内协射，主队近战继续前进")

reset()
run(480)
local lone=storage.robots[10]
local frontPos=storage.robots[team.formation.guide].entity.position
lone.entity.position={x=frontPos.x-75,y=frontPos.y}
lone.entity.blocked=true
surface.request_path=function() return 987 end
bugs={threat(31,frontPos.x+1,frontPos.y)}
for i=1,43 do
  if lone.nav and lone.nav.request then mobility.finished{id=lone.nav.request,tick=tick} end
  assert(not encounter.update(team,tick,hostile))
  run(15)
end
assert(#team.formation.slots==1 and team.formation.guide==10)
assert(lone.solo and lone.nav.pace==1 and lone.nav.target==target and lone.watch.rounds>=2)
print("通过：主力九台持续接敌，唯一行军的后卫按底盘上限推进、独立突击和脱困计时")

reset()
local traffic=require("traffic")
local leadUnit,cross=storage.robots[1],storage.robots[2]
leadUnit.cruise,cross.cruise=.065,.065
leadUnit.entity.position,cross.entity.position={x=-2,y=0},{x=0,y=-2}
local schedule=traffic.begin(team,0)
traffic.lead(schedule,leadUnit,{x=4,y=0},1)
local desired={x=0,y=4}
local actual,speed,hold=traffic.route(schedule,cross,desired,1,1)
assert(#schedule.paths==2 and (speed<1 or hold or actual~=desired))
local other=traffic.begin({},0)
assert(#other.paths==0 and other~=schedule and team.traffic==schedule)
print("通过：提前协调十字路口的交叉轨迹，预约随小队隔离")

reset()
target.position.x=45
run(16)
local f=team.formation
local pilot=storage.robots[f.guide]
assert(f.gates[f.guide] and pilot.nav.station and pilot.nav.goal==f.gates[f.guide])
assert(pilot.nav.goal.x>0 and pilot.nav.goal.x<45)
local originalGate=pilot.entity.order
run(45)
assert(pilot.entity.order==originalGate,"进攻入口不能被领行指令反复覆盖")
print("通过：攻巢前面向虫巢分线，领队保留自己的进攻入口")

reset()
run(480)
local ref=team.leader.position
local east=threat(71,ref.x+12,ref.y-1)
local west=threat(72,ref.x+12,ref.y+1)
east.health,west.health=150,150
bugs={east,west}
assert(encounter.update(team,tick,hostile))
local board=team.tactics
assert(board.reserved[71]>=150 and board.reserved[72]>=150)
local hits={}
for id=8,10 do
  local round=assert(board.rounds[id])
  assert(round.impact>tick and round.target==storage.robots[id].nav.target)
  hits[round.target.unit_number]=true
end
assert(hits[71] and hits[72])
east.position={x=ref.x+8,y=ref.y-1}
west.position={x=ref.x+8,y=ref.y+1}
assert(encounter.update(team,tick+15,hostile))
assert(board.tracks[71].vx<0 and storage.robots[1].intercept.x<east.position.x)
print("通过：火箭预计弹着分摊至两目标，后排受威胁时按敌人来向预测拦截点")

reset()
local hazard={type="fire",name="acid-splash-fire-spitter-medium",force=enemy,
  position={x=8,y=0},valid=true,surface=surface}
bugs={hazard,hazard}
assert(not encounter.update(team,tick,hostile) and not team.battle)
local tactics=require("tactics")
assert(tactics.danger(team.tactics,hazard.position)==40,"重叠视野不能重复计算同一滩酸")
hazard.valid=false
assert(tactics.danger(team.tactics,hazard.position)==0)
print("通过：绕开酸液时合并重叠观测，酸液不会被当作作战目标")

reset()
local rocketUnit=storage.robots[10]
rocketUnit.entity.position={x=-27,y=0}
local frontBug=threat(85,31,0)
local rearBug2=threat(86,-26,0)
bugs={frontBug,rearBug2}
assert(encounter.update(team,tick,hostile))
for i=5,7 do assert(storage.robots[i].nav.target==frontBug) end
for i=8,9 do
  local shooter=storage.robots[i]
  assert(shooter.nav.attack and shooter.nav.target==rearBug2 and shooter.role=="cover")
end
assert(storage.robots[1].nav.target==frontBug and rocketUnit.nav.target==rearBug2)
print("通过：本组正在追击射程外敌人时，够得着侧翼的火箭先打，前排继续拦截")

reset()
local armored=threat(87,12,0)
armored.prototype={resistances={explosion={decrease=10,percent=.25}}}
bugs={armored}
assert(encounter.update(team,tick,hostile))
assert(team.tactics.rounds[8].damage==142.5)
print("通过：按运行时抗性比例与固定减伤计算预计火箭伤害")
