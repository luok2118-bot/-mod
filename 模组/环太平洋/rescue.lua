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

-- 近距离碾压只作用于扫掠走廊里的中立树石，不会向地面发射范围武器。
-- 队员在同一轮中清掉了前方障碍时，后续队员会重新检查实际碰撞。
local function ram(robot,block,tick)
  if not (block and block.clear and block.entry<=2.5) or tick<(robot.ram_at or 0) then return false end
  local unit=robot.entity
  robot.ram_at=tick+15
  block.clear.damage(240,unit.force,"physical",unit)
  return true
end

-- 追击中可直接压开拦路树石，保留战斗指令和武器装填。
function rescue.breach(robot,goal,tick)
  if not robot.braced and tick>=(robot.ram_at or 0) then
    ram(robot,ground.barrier(robot.entity,goal),tick)
  end
end

local function crossing(robot,squad,tick,w,view,obs,slot)
  local unit,nav=robot.entity,robot.nav
  local goal=squad.target.position
  local block,wave
  if obs then
    block,wave=obs.block,obs.wave
    if block and block.entry>4.5 and not wave then block=nil end
  else block=ground.barrier(unit,goal,nil,nil,view) end
  if nav and nav.goal and d2(nav.goal,goal)>.25 and (not block or not block.clear) then
    local route=ground.barrier(unit,nav.goal,nil,nil,view)
    if route and route.clear and route.entry<=2.5 then block=route end
  end
  robot.obstacle=block and block.kind
  if not block or block.clear then
    w.obstructed,robot.crossing=nil,nil
    if ram(robot,block,tick) then
      mobility.stop(robot)
      robot.clearing=true
      return true
    end
    return false
  end
  w.obstructed=w.obstructed or tick
  if tick-w.obstructed<(wave and 15 or 60) or tick<(robot.obstacle_at or 0) then return false end
  -- 已经沿有效路径绕出的机甲不用返身起飞。近距离撞墙或反复失败才接管路点。
  if not wave and nav and nav.waypoints and not w.detached and tick-w.moved<120 then return false end
  if flight.try(robot,squad,tick,goal,block,wave,slot,view) then return true end
  if robot.crossing then
    -- 保持测量原点不动。跨大水面时不会因引擎后台重寻路而丢掉远岸游标。
    mobility.stop(robot)
    return true
  end
  if robot.flight_result=="no-landing" then robot.obstacle_at=tick+90 end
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
  if (not waiting or robot.crossing or obs and obs.wave) and not (nav and nav.attack) and tick>=(robot.combat_until or 0) then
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
