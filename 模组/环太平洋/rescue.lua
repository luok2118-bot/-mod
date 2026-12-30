-- 脱困计时属于机甲。换前导、改队位、换寻路请求和队友推进都不会替它刷新。
local mobility = require("mobility")
local flight = require("flight")
local ground = require("ground")
local sectors = require("sectors")
local navigation = require("navigation")
local rescue = {}
local function d2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- 优先向同一队走出瓶颈的真实成员靠拢。用位置快照，不向友军下达攻击指令。
local function rally(robot,squad)
  if robot.solo then return end
  local e=robot.entity
  local p,goal=e.position,squad.target.position
  local best,score
  for key in pairs(squad.members) do
    local r=storage.robots[key]
    if r and r~=robot and r.entity.valid and not r.flight and not (r.watch and r.watch.detached)
      and r.entity.force==e.force and r.entity.surface==e.surface then
      local q=r.entity.position
      local dist=d2(p,q)
      if dist>=64 and d2(q,goal)<d2(p,goal) and (not best or dist<score) then
        best,score=q,dist
      end
    end
  end
  return best
end

local function begin(p,tick)
  return {origin=p,anchor=p,since=tick,moved=tick,rounds=0,next=tick,avoid={}}
end

-- 一轮观测中其他成员可能已经撞毁同一个实体。失效的 LuaEntity 只允许访问 valid。
-- 撞击会同步触发伤害和死亡事件，返回后连机甲自身也要重新检查。
local function ram(robot,block,goal,tick,view,horizon)
  local unit=robot.entity
  if block and block.object and (not block.object.valid or block.clear and not ground.breakable(block.clear)) then
    block=ground.barrier(unit,goal,nil,horizon,view)
  end
  if tick<(robot.ram_at or 0) then return block end
  for _=1,4 do
    if not (block and block.entry<=3.5 and unit.valid) then break end
    local obstacle=block.clear
    if not ground.breakable(obstacle) then break end
    robot.ram_at=tick+5
    obstacle.damage(math.max(480,obstacle.health*2),unit.force,"physical",unit)
    if not unit.valid then return end
    block=ground.barrier(unit,goal,nil,horizon,view)
    if obstacle.valid then break end
  end
  return block
end

-- 追击时仅清除脚下中立树石，不改变武器命令。
function rescue.breach(robot,goal,tick)
  if not robot.braced and tick>=(robot.ram_at or 0) then
    ram(robot,ground.barrier(robot.entity,goal),goal,tick)
  end
end

local function crossing(robot,squad,tick,w,view,obs,slot)
  local unit,nav=robot.entity,robot.nav
  local goal=squad.target.position
  local wave=obs and obs.wave
  local horizon=wave and wave.horizon or robot.crossing and robot.crossing.horizon or 8
  local block
  if obs then block=obs.block else block=ground.barrier(unit,goal,nil,horizon,view) end
  block=ram(robot,block,goal,tick,view,horizon)
  if not unit.valid then return true end
  if block and block.entry>horizon then block=nil end
  if nav and nav.goal and d2(nav.goal,goal)>.25 and tick>=(robot.ram_at or 0) then
    local route=ground.barrier(unit,nav.goal,nil,3.5,view)
    if route and route.clear then
      ram(robot,route,nav.goal,tick,view,3.5)
      if not unit.valid then return true end
    end
  end
  robot.obstacle=block and block.kind
  if not block or block.clear then
    w.obstructed,robot.crossing=nil,nil
    return false
  end
  w.obstructed=w.obstructed or tick
  if obs and obs.advance then return false end
  if tick<(robot.obstacle_at or 0) then return false end
  -- 只有正在走通的独立绕行路线继续沿用。已经确认的障碍无需原地计时。
  if not wave and nav and nav.waypoints and not w.detached and tick-w.moved<120 then return false end
  if flight.try(robot,squad,tick,goal,block,wave,slot,view) then return true end
  if robot.crossing then
    mobility.stop(robot)
    return true
  end
  if robot.flight_result=="no-landing" then robot.obstacle_at=tick+15 end
  return false
end

-- 短窗口检测钉在原地，长窗口检测来回踱步。真正在推进的机甲走出 6 格就恢复队列。
function rescue.check(robot,squad,tick,waiting,view,obs,slot)
  if robot.flight then return true end
  robot.clearing=nil
  if robot.braced or robot.engaged then robot.watch,robot.crossing=nil,nil return false end
  local e,nav,w=robot.entity,robot.nav,robot.watch
  local p=e.position
  if not w or tick-w.seen>60 or d2(w.origin,p)>=36 then
    w=begin(p,tick)
    robot.watch=w
  end
  w.seen=tick
  if d2(w.anchor,p)>=2.25 then w.anchor,w.moved=p,tick end
  if not (nav and nav.attack) and tick>=(robot.combat_until or 0) then
    if crossing(robot,squad,tick,w,view,obs,slot) then return true end
  else
    w.obstructed,robot.crossing=nil,nil
  end
  if waiting and not w.detached then
    w.held=w.held or tick
    if tick-w.held<900 then return false end
  else
    w.held=nil
  end
  if tick<w.next or (tick-w.moved<240 and tick-w.since<900) then return w.detached end
  -- 正在排队的引擎请求不能当成走不通。超时由指令审计撤销，再重新观察。
  if nav and (nav.request or nav.busy or nav.planning) then return w.detached end
  -- 仅处理已掉队、反复脱困仍困在 6 格内两分钟的个体。等待、交战、推进或
  -- 正在勘察长航线的机甲不会触发。交给控制器在编队遍历结束后按正常死亡结算。
  if sectors.assault(squad.zone) and robot.solo and w.rounds>=12
    and tick-math.max(w.since,robot.isolated or tick)>=7200
    and not waiting and not robot.crossing and tick>=(robot.combat_until or 0)
    and not (nav and nav.attack) then
    robot.stranded=true
    return true
  end
  w.detached,w.next=true,tick+240
  local friend=rally(robot,squad)
  w.rounds=w.rounds+1
  local dir=nav and (nav.goal or nav.waypoints and nav.waypoints[nav.cursor])
  if dir then
    local k=math.min(1,2/math.max(.01,math.sqrt(d2(p,dir))))
    if #w.avoid>=4 then table.remove(w.avoid,1) end
    w.avoid[#w.avoid+1]={x=p.x+(dir.x-p.x)*k,y=p.y+(dir.y-p.y)*k}
  end
  if robot.crowded and e.surface.find_tiles_filtered then
    mobility.detour(robot,squad.target,tick,w.rounds,w.avoid)
    return true
  end
  local points
  if e.surface.find_tiles_filtered then
    if friend then points=navigation.plan(e,friend,2,w.rounds,w.avoid) end
    if not points then points=navigation.plan(e,squad.target.position,3,w.rounds,w.avoid) end
  end
  mobility.breakaway(robot,squad.target,points,tick)
  return true
end

return rescue
