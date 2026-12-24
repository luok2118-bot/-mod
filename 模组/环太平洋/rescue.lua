-- 脱困计时属于机甲。换前导、改队位、换寻路请求和队友推进都不会替它刷新。
local mobility = require("mobility")
local flight = require("flight")
local navigation = require("navigation")
local rescue = {}
local function d2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- 优先向同一队走出瓶颈的真实成员靠拢。用位置快照，不向友军下达攻击指令。
local function rally(robot,squad)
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

-- 短窗口检测钉在原地，长窗口检测来回踱步。真正在推进的机甲走出 6 格就恢复队列。
function rescue.check(robot,squad,tick,waiting)
  if robot.flight then return true end
  if robot.braced then robot.watch=nil return false end
  local e,nav,w=robot.entity,robot.nav,robot.watch
  local p=e.position
  if not w or tick-w.seen>60 or d2(w.origin,p)>=36 then
    w=begin(p,tick)
    robot.watch=w
  end
  w.seen=tick
  if d2(w.anchor,p)>=2.25 then w.anchor,w.moved=p,tick end
  if waiting and not w.detached then
    w.held=w.held or tick
    if tick-w.held<900 then return false end
  else
    w.held=nil
  end
  if tick<w.next or (tick-w.moved<240 and tick-w.since<900) then return w.detached end
  -- 正在排队的引擎请求不能当成走不通。超时由指令审计撤销，再重新观察。
  if nav and (nav.request or nav.busy) then return w.detached end
  -- 解除排队后先完整走两轮。缓慢恢复前进时，不能仅凭长期计时触发短跳。
  local stalled=tick-w.moved>=240 or (w.last and d2(w.last,p)<2.25)
  w.detached,w.next,w.last=true,tick+240,p
  local friend=rally(robot,squad)
  local goal=friend or squad.target.position
  if stalled and w.rounds>=2 and flight.try(robot,squad,tick,goal) then return true end
  w.rounds=w.rounds+1
  local dir=nav and (nav.goal or nav.waypoints and nav.waypoints[nav.cursor])
  if dir then
    local k=math.min(1,2/math.max(.01,math.sqrt(d2(p,dir))))
    if #w.avoid>=4 then table.remove(w.avoid,1) end
    w.avoid[#w.avoid+1]={x=p.x+(dir.x-p.x)*k,y=p.y+(dir.y-p.y)*k}
  end
  local points
  if e.surface.find_tiles_filtered then
    w.checked=true
    if friend then points=navigation.plan(e,friend,2,w.rounds,w.avoid) end
    if not points then points=navigation.plan(e,squad.target.position,3,w.rounds,w.avoid) end
  end
  mobility.breakaway(robot,squad.target,points,tick)
  return true
end

return rescue
