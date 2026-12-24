-- 同一小队内的滚动通行预约。每 15 tick 更新未来两秒，先让前导、已进入
-- 瓶颈的成员通过。用两段相对运动的最近距离检查迎面、追尾、交叉和对换位置。
local ground=require("ground")
local traffic={}
local min,max,sqrt=math.min,math.max,math.sqrt
local H=8

local function predict(p,q,step,delay,station)
  local dx,dy=q.x-p.x,q.y-p.y
  local d=max(.01,sqrt(dx*dx+dy*dy))
  local path={p}
  for i=1,H do
    local u=min(station and 1+4/d or 1,max(0,i-delay)*step/d)
    path[i+1]={x=p.x+dx*u,y=p.y+dy*u}
  end
  return path
end
local function conflict(a,b)
  for t=1,H do
    local x=a[t].x-b[t].x
    local y=a[t].y-b[t].y
    local dx=a[t+1].x-b[t+1].x-x
    local dy=a[t+1].y-b[t+1].y-y
    local dot=x*dx+y*dy
    local u=min(1,max(0,-dot/max(.0001,dx*dx+dy*dy)))
    -- 已互相贴近时允许主动拉开，避免起步前互相等待。
    if dot<-.0001 and (x+dx*u)^2+(y+dy*u)^2<1.35^2 then return t end
  end
end
local function free(frame,path)
  for _,entry in ipairs(frame.paths) do
    if conflict(path,entry.path) then return false end
  end
  return true
end
function traffic.begin(squad,tick)
  local frame={tick=tick,paths={}}
  squad.traffic=frame
  return frame
end
local function book(frame,r,path)
  frame.paths[#frame.paths+1]={id=r.entity.unit_number,path=path}
end
function traffic.lead(frame,r,q,pace)
  local step=15*r.cruise*.72*pace
  book(frame,r,predict(r.entity.position,q,step,0))
end

-- 在安全时间窗中找最早可通行时刻；若需长等，比较左右两条绕行轨迹。
function traffic.route(frame,r,goal,pace,width)
  local e=r.entity
  local p=e.position
  local step=15*r.cruise*.72*pace*(1+(r.boost or 0))
  local direct=predict(p,goal,step,0,true)
  local best,point,speed,cost,hold,side
  local function choose(path,q,v,penalty,wait,lane)
    if (not cost or penalty<cost) and free(frame,path) then
      best,point,speed,cost,hold,side=path,q,v,penalty,wait,lane
    end
  end
  choose(direct,goal,pace,0)
  if not best then
    for _,factor in ipairs({.78,.52}) do
      choose(predict(p,goal,step*factor,0,true),goal,pace*factor,(1-factor)*6)
    end
    for delay=1,H do
      choose(predict(p,goal,step,delay,true),goal,pace,delay+.6,true)
      if best then break end
    end
    local dx,dy=goal.x-p.x,goal.y-p.y
    local d=sqrt(dx*dx+dy*dy)
    if width>.5 and d>1.5 then
      for _,s in ipairs({1,-1}) do
        local offset=1.8*s
        local u=min(d,3.5)/d
        local q={x=p.x+dx*u-dy*offset/d,y=p.y+dy*u+dx*offset/d}
        if not e.surface.entity_prototype_collides(e.name,q,false) and not ground.barrier(e,q) then
          choose(predict(p,q,step,0),q,pace,2+(r.lane and r.lane~=s and 2 or 0),false,s)
        end
      end
    end
  end
  -- 无解时仅短让行，避免预测误差把实际通路封死。后续退回原生避碰与单机脱困。
  if hold or not best then
    r.yielded=r.yielded or frame.tick
    if frame.tick-r.yielded>=90 then
      best,point,speed,hold=direct,goal,pace,false
    end
  else r.yielded=nil end
  if side then r.lane=side end
  book(frame,r,best or predict(p,p,0,0))
  return point or goal,speed or pace,hold or not best,side
end

return traffic
