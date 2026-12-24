-- 大编队按正面宽度分排。局部让路、越障和攻巢准备只改变参与成员的行为。
local ground=require("ground")
local frontage={}
local ceil,min,max,abs,sqrt=math.ceil,math.min,math.max,math.abs,math.sqrt
local function dist(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

-- 按前中后兵种顺序填满每排，避免兵种交界处出现只有一人的整排。
-- 30 台排成 8/8/7/7，中心附近的前排领行，右侧和左侧交替排位。
function frontage.pack(slots)
  local n=#slots
  if n<12 then
    -- 常规 4/3/3 编制保留原来的兵种排位，同样参与协同越障。
    for _,slot in ipairs(slots) do slot.row=math.floor(slot.back/3.4)+1 end
    return
  end
  local rows=ceil(n/ceil(sqrt(n*2)))
  local index=1
  for row=1,rows do
    local count=ceil((n-index+1)/(rows-row+1))
    for j=1,count do
      local slot=slots[index]
      local side=math.floor(j/2)*(j%2==0 and 1 or -1)
      slot.side=side*2.4
      slot.back=(row-1)*2.55+abs(side)*.22
      slot.row=row
      index=index+1
    end
  end
  return rows
end

-- 观测窗口向目标平移，覆盖前方探测线和两侧队位，避免每台单独重复搜地。
local function reach(f)
  return min(48,max(32,(f.depth or 1)*3+18))
end

function frontage.view(f,pilot)
  if #f.slots<2 then return end
  local p,goal=pilot.position,f.target.position
  local length=dist(p,goal)
  local advance=min(10,length*.5)
  local t=advance/max(.1,length)
  local center={x=p.x+(goal.x-p.x)*t,y=p.y+(goal.y-p.y)*t}
  return ground.view(pilot,center,max(24,reach(f)-advance+3,f.extent+advance+5))
end

-- 沿整队的进攻方向同时看各机脚下的通道。斜岸、错列厂房、分段城墙
-- 往往没有共同平面，只要先头已经抵达，就让各自确实受阻的成员同时跨越。
function frontage.observe(f,view)
  if not view then return end
  local pilot=storage.robots[f.guide].entity
  local a,goal=pilot.position,f.target.position
  local length=max(.1,dist(a,goal))
  local fx,fy=(goal.x-a.x)/length,(goal.y-a.y)/length
  local horizon=reach(f)
  local records,n,near={},0,false
  for _,slot in ipairs(f.slots) do
    local r=storage.robots[slot.key]
    if not (r.engaged or r.braced or r.flight or r.nav and r.nav.attack) then
      local b=ground.barrier(r.entity,goal,nil,horizon,view)
      records[slot.key]={block=b}
      if b and not b.clear then
        n=n+1
        if b.entry<=9 or r.crossing then near=true end
      end
    end
  end
  if not near or n<2 then return records end
  local wave={origin=a,fx=fx,fy=fy,rows=f.depth or f.slots[#f.slots].row,
    view=view,horizon=horizon,size=n}
  for _,v in pairs(records) do if v.block and not v.block.clear then v.wave=wave end end
  return records,wave
end

-- 只让引擎计算到达障碍近侧的这一小段路，避免提前围着长墙、湖岸绕行。
-- 开阔地的领队也只提交已探测的直线段。进攻目标始终留在原小队。
function frontage.runup(f,obs,r,d,lead)
  if not obs or f.assault or f.reform_at or f.corridor or r.solo or r.flight or r.braced
    or r.nav and (r.nav.attack or r.nav.waypoints or r.nav.planning or r.nav.request or r.nav.retry)
    or d<=35 then return end
  local p=r.entity.position
  local block=obs.block
  if block then
    if block.entry<=3.5 or obs.wave or block.object and not block.object.valid then return end
    local step=block.entry-1
    return {x=p.x+step*block.dx,y=p.y+step*block.dy}
  end
  if lead and f.depth and d>86 then
    local t=(reach(f)-2)/d
    local q=f.target.position
    return {x=p.x+(q.x-p.x)*t,y=p.y+(q.y-p.y)*t}
  end
end

-- 一侧有墙就将队位向可通行侧平移。只有脚下这一排需要收窄，其余排继续保持正面。
function frontage.station(f,slot,aim,r,view)
  local side=slot.side
  -- 先按这一排左右侧各自的可用宽度等比收肩，避免最外侧的两台挤向同一个点。
  if view and side~=0 then
    local sign=side>0 and 1 or -1
    local cache=view.shoulders or {}
    view.shoulders=cache
    local key=slot.row*sign
    if not cache[key] then
      local extent=f.wings[key]
      local scale=1
      while scale>.64 do
        local q={x=aim.x-aim.fy*extent*scale,y=aim.y+aim.fx*extent*scale}
        if not ground.blocked(r.entity,q,view) then break end
        scale=scale-.12
      end
      cache[key]=scale
    end
    side=side*cache[key]
  end
  local function at(x)
    local q={x=aim.x-aim.fy*x,y=aim.y+aim.fx*x}
    if not ground.blocked(r.entity,q,view) then return q end
  end
  local sign=side>=0 and 1 or -1
  local q=at(side)
  if q then return q end
  for j=1,4 do
    q=at(side-sign*j*1.65) or at(side+sign*j*1.65)
    if q then return q end
  end
  return at(0)
end

-- 只压缩过大的纵深。后排边跑边补位，先头始终前进，交火立即解除队形限速。
function frontage.prepare(f,squad,distances,closest,tick)
  local since=f.staging
  f.staging,f.bulk=nil,nil
  if not f.depth or f.width<.9 or f.assault or squad.battle or squad.supporting or closest<=33 then return end
  local bulk=distances[ceil(#distances*.8)]
  f.bulk=bulk
  if bulk-closest<=max(11,2.55*f.depth+1) then return end
  if closest<80 then f.staging=since or tick end
  return bulk-max(8,2.55*f.depth)
end

function frontage.pace(d,limit)
  if not limit or d>=limit then return 1 end
  return max(.36,1-(limit-d)*.045)
end

-- 在巢前预先横向展开。落后者向前冲，先到者在交火前留出合围时间。
function frontage.approach(f,slot,r,d,view)
  if not (f.rows or f.staging) or f.assault or r.solo or r.flight or r.braced or d>86 or d<=35
    or r.nav and (r.nav.attack or r.nav.planning or r.nav.request or r.nav.waypoints) then return end
  if f.target.type~="unit-spawner" then return end
  if slot.row==1 and slot.side==0 then return end
  local center=f.target.position
  if not f.axis then
    local p=storage.robots[f.guide].entity.position
    local l=max(.1,dist(center,p))
    f.axis={x=(center.x-p.x)/l,y=(center.y-p.y)/l}
  end
  local x,y=f.axis.x,f.axis.y
  local side=slot.side*1.18
  local radius=27+slot.back*.5
  if d<=radius+1 then return end
  local q={x=center.x-x*radius-y*side,y=center.y-y*radius+x*side}
  if dist(q,center)>=d or ground.blocked(r.entity,q,view)
    or ground.barrier(r.entity,q,nil,12,view) then return end
  return q
end

return frontage
