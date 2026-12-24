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
  target = {position={x=300,y=0},valid=true,type="unit-spawner",health=200,unit_number=100,force=enemy,surface=surface}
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
  assert(math.abs(p.y-lead.position.y)<.8 and math.abs(lead.position.x-p.x-(i-1)*2.1)<1.6)
end
tight=false
local lastSlot=team.formation.slots[10]
local gateEnd=team.formation.step
run(180)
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
assert(not follower.nav.station and follower.bypass_until and team.formation.narrow_until)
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

-- 让每种底盘分别落后 60 格，验证追赶、独立攻巢及回归。模拟器按真实速度积分。
for _,id in ipairs({4,7,10}) do
  reset()
  target.position.x=1000
  run(600)
  local straggler=storage.robots[id]
  local guide=storage.robots[team.formation.guide]
  local pace=guide.nav.pace
  local initial=straggler.entity.position
  straggler.entity.position={x=initial.x-60,y=initial.y}
  run(615)
  assert(straggler.solo and straggler.boost==.35 and straggler.nav.target==target)
  assert(not straggler.nav.station and guide.nav.pace==pace)
  local count=615
  while count<6000 and straggler.solo do run(15) count=count+15 end
  assert(count<6000 and not straggler.solo and straggler.nav.station)
  print(("通过：%s 落后 60 格，主力未减速，独立突击后 %.2f 秒重回编队"):format(straggler.type,count/60))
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
assert(lone.solo and lone.boost==.35 and lone.nav.target==target and lone.watch.rounds>=2)
print("通过：主力九台持续接敌，唯一行军的后卫保持加速、独立突击和脱困计时")
