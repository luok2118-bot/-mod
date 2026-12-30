-- 同一小队内的滚动通行预约。每 15 tick 更新未来两秒，先让前导、已进入
-- 瓶颈的成员通过。用两段相对运动的最近距离检查迎面、追尾、交叉和对换位置。
local ground=require("ground")
local traffic={}
local min,max,sqrt=math.min,math.max,math.sqrt
local H=8

-- 每条预约只存起点、速度与起止时刻。先排除不相交的扫掠框，剩下的
-- 只在等待结束、抵达目标时分段求相对运动最近点，无需逐帧创建预测坐标表。
local function predict(p,q,step,delay,station)
  local dx,dy=q.x-p.x,q.y-p.y
  local d=max(.01,sqrt(dx*dx+dy*dy))
  local span=min(H-delay,(d+(station and 4 or 0))/max(.0001,step))
  local vx,vy=dx*step/d,dy*step/d
  local x,y=p.x+vx*span,p.y+vy*span
  return {x=p.x,y=p.y,vx=vx,vy=vy,start=delay,finish=delay+span,
    l=min(x,p.x),r=max(x,p.x),t=min(y,p.y),b=max(y,p.y)}
end
local function conflict(a,b)
  if a.l>b.r+1.35 or b.l>a.r+1.35 or a.t>b.b+1.35 or b.t>a.b+1.35 then return false end
  local t,x,y=0,a.x-b.x,a.y-b.y
  while t<H do
    local stop,dx,dy=H,0,0
    if t<a.start then stop=a.start
    elseif t<a.finish then stop,dx,dy=a.finish,a.vx,a.vy end
    if t<b.start then stop=min(stop,b.start)
    elseif t<b.finish then stop,dx,dy=min(stop,b.finish),dx-b.vx,dy-b.vy end
    local dot=x*dx+y*dy
    if dot<-.0001 then
      local u=min(stop-t,-dot/max(.000001,dx*dx+dy*dy))
      if (x+dx*u)^2+(y+dy*u)^2<1.35^2 then return true end
    end
    x,y,t=x+dx*(stop-t),y+dy*(stop-t),stop
  end
  return false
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
function traffic.route(frame,r,goal,pace,width,view)
  local e=r.entity
  local p=e.position
  local step=15*r.cruise*.72*pace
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
    if width>.5 and d>1.5 and (not cost or cost>2) then
      for _,s in ipairs({1,-1}) do
        local offset=1.8*s
        local u=min(d,3.5)/d
        local q={x=p.x+dx*u-dy*offset/d,y=p.y+dy*u+dx*offset/d}
        if not ground.blocked(e,q,view) and not ground.barrier(e,q,nil,nil,view) then
          choose(predict(p,q,step,0),q,pace,2+(r.lane and r.lane~=s and 2 or 0),false,s)
        end
      end
    end
  end
  -- 无解时仅短让行，避免预测误差把实际通路封死。后续退回原生避碰与单机脱困。
  if hold or not best then
    r.yielded=r.yielded or frame.tick
    if frame.tick-r.yielded>=30 then
      best,point,speed,hold=direct,goal,pace,false
    end
  else r.yielded=nil end
  if side then r.lane=side end
  book(frame,r,best or predict(p,p,0,0))
  return point or goal,speed or pace,hold or not best,side
end

-- 直线段保持端点不变。只比较相邻机甲在前进轴上的间距及横向收敛速度。
-- 取上一轮指令快照，避免队列遍历顺序和单次踏步速度影响后方成员。
function traffic.lanes(f,records)
  local a=f.axis
  local grid,units={},{}
  for index,slot in ipairs(f.slots) do
    local r=storage.robots[slot.key]
    local nav=r.nav
    local path=records and records[slot.key] and records[slot.key].path
    if nav and nav.goal and (path or nav.line==a or r.solo and nav.target==f.target)
      and not (r.flight or r.engaged or nav.attack or nav.failed or nav.waypoints or nav.request or nav.planning) then
      local p=r.entity.position
      local along=p.x*a.x+p.y*a.y
      local side=p.y*a.x-p.x*a.y
      local q=path and path.point or nav.goal
      local dx,dy=q.x-p.x,q.y-p.y
      local k=r.cruise*min(1,nav.pace)/max(.01,sqrt(dx*dx+dy*dy))
      local i,j=math.floor(along/4),math.floor(side/4)
      local item={x=along,y=side,v=(dx*a.x+dy*a.y)*k,w=(dy*a.x-dx*a.y)*k,rank=index,i=i,j=j}
      item.passing=path~=nil
      grid[i]=grid[i] or {}
      local bucket=grid[i][j] or {}
      grid[i][j]=bucket
      bucket[#bucket+1]=item
      units[slot.key]=item
    end
  end
  return {grid=grid,units=units}
end

function traffic.spacing(lanes,r,pace)
  local u=lanes and lanes.units[r.entity.unit_number]
  if not u then return pace end
  for i=u.i-1,u.i+1 do
    local row=lanes.grid[i]
    if row then
      for j=u.j-1,u.j+1 do
        local cell=row[j]
        if cell then
          for _,v in ipairs(cell) do
            local gap,side=v.x-u.x,v.y-u.y
            -- 交汇前预测相对速度下的最近距离。只有靠后者让速，同排由固定序号破平局。
            if (u.passing or v.passing) and (gap>.35 or math.abs(gap)<=.35 and v.rank<u.rank) then
              local dx,dy=v.v-u.v,v.w-u.w
              local t=min(105,max(0,-(gap*dx+side*dy)/max(.000001,dx*dx+dy*dy)))
              if t>0 and (gap+t*dx)^2+(side+t*dy)^2<1.45^2 then
                pace=min(pace,max(.78,1-1.25/(r.cruise*max(20,t))))
              end
            end
            if gap<3 and (gap>.1 or gap>=-.1 and v.rank<u.rank) then
              -- 预留约一秒的横移余量，已分开的相邻列不互相限速。
              local near=side*(v.w-u.w)<0 and math.abs(side)-math.abs(v.w-u.w)*42 or math.abs(side)
              if near<1.48 then
                local limit=(v.v+(gap-1.65)*.014)/r.cruise
                pace=min(pace,max(.42,limit))
              end
            end
          end
        end
      end
    end
  end
  return pace
end

return traffic
