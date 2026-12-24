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

-- 一批准备越过同一道障碍。每台独立实测射线，不给通路畅通的机甲起飞资格。
-- 只在前排已经临近障碍、至少三台的阻挡面吻合时，才把探测距离扩展到后排。
function frontage.observe(f,view)
  if not (f.depth and view) then return end
  local pilot=storage.robots[f.guide].entity
  local a,goal=pilot.position,f.target.position
  local length=max(.1,dist(a,goal))
  local fx,fy=(goal.x-a.x)/length,(goal.y-a.y)/length
  local records,first={},nil
  for _,slot in ipairs(f.slots) do
    local r=storage.robots[slot.key]
    if not (r.engaged or r.braced or r.flight or r.nav and r.nav.attack) then
      local b=ground.barrier(r.entity,goal,nil,22,view)
      records[slot.key]={block=b}
      if b and not b.clear then
        local p=r.entity.position
        b.plane=(p.x-a.x+b.entry*b.dx)*fx+(p.y-a.y+b.entry*b.dy)*fy
        if b.entry<=6 and (not first or b.entry<first.entry) then first=b end
      end
    end
  end
  local n=0
  if first then
    for _,v in pairs(records) do
      local b=v.block
      if b and b.plane and (abs(b.plane-first.plane)<4 or b.object and b.object==first.object) then
        v.join=true
        n=n+1
      end
    end
  end
  if n<3 then return records end
  local wave={origin=a,fx=fx,fy=fy,rows=f.depth,view=view,count=0}
  for _,v in pairs(records) do if v.join then v.wave=wave end end
  return records,wave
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

-- 以八成成员的进度约束先头部队。少数卡住或在空中的机甲不会让全队停下。
-- 进入警戒距离以前收紧纵深，一旦接敌立即解除限速，任何攻击都不受整队干预。
function frontage.prepare(f,squad,distances,closest,tick)
  if not f.depth or f.width<.9 or f.assault or squad.battle or squad.supporting or closest<=33 then
    f.staging=nil
    return
  end
  local bulk=distances[ceil(#distances*.8)]
  f.bulk=bulk
  local stretched=bulk-closest>max(11,2.55*f.depth+1)
  if closest<80 and stretched and not f.launched then
    f.staging=f.staging or tick
    if tick-f.staging>=900 then f.staging,f.launched=nil,true end
  elseif f.staging and bulk-closest<max(8,2.55*f.depth) then
    f.staging,f.launched=nil,true
  end
  -- 超时只取消停步集结。仍然脱节时保留前排缓行，进入交火后立即解除。
  if not stretched and not f.staging then return end
  return bulk-max(8,2.55*f.depth)
end

function frontage.pace(d,limit)
  if not limit or d>=limit then return 1 end
  return max(.2,1-(limit-d)*.10)
end

-- 在巢前预先横向展开。落后者向前冲，先到者在交火前留出合围时间。
function frontage.approach(f,slot,r,d,view)
  if not (f.rows or f.staging) or f.assault or r.solo or r.flight or r.braced or d>86 or d<=35
    or r.nav and (r.nav.attack or r.nav.planning or r.nav.request or r.nav.waypoints) then return end
  if f.target.type~="unit-spawner" then return end
  if slot.row==1 and slot.side==0 then return nil,f.staging and d<=42 end
  local center=f.target.position
  if not f.axis then
    local p=storage.robots[f.guide].entity.position
    local l=max(.1,dist(center,p))
    f.axis={x=(center.x-p.x)/l,y=(center.y-p.y)/l}
  end
  local x,y=f.axis.x,f.axis.y
  local side=slot.side*1.18
  local radius=f.staging and 41+slot.back or 27+slot.back*.5
  if d<=radius+1 and f.staging then return nil,true end
  if d<=radius+1 then return end
  local q={x=center.x-x*radius-y*side,y=center.y-y*radius+x*side}
  if dist(q,center)>=d or ground.blocked(r.entity,q,view)
    or ground.barrier(r.entity,q,nil,12,view) then return end
  return q
end

return frontage
