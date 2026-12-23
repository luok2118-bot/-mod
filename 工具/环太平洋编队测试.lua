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
