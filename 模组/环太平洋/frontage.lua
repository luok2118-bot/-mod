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
  return min(48,max(32,(f.depth or 1)*3+22))
end

function frontage.view(f,pilot)
  if #f.slots<2 then return end
  local p,goal=pilot.position,f.target.position
  local length=dist(p,goal)
  local advance=min(10,length*.5)
  local t=advance/max(.1,length)
  local center={x=p.x+(goal.x-p.x)*t,y=p.y+(goal.y-p.y)*t}
  return ground.view(pilot,center,max(45-advance,reach(f)-advance+3,f.extent+advance+5,(f.depth or 0)*3+19))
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
  local airborne,bank=0,math.huge
  for _,slot in ipairs(f.slots) do
    local r=storage.robots[slot.key]
    local jump=r.flight
    if jump and jump.target==f.target and jump.to and not jump.interrupted then
      airborne=airborne+1
      bank=min(bank,jump.to.x*fx+jump.to.y*fy)
    end
    if not (r.engaged or r.braced or r.flight or r.nav and r.nav.attack) then
      local b=ground.barrier(r.entity,goal,nil,horizon,view)
      records[slot.key]={block=b}
      if b and not b.clear then
        n=n+1
        if b.entry<=9 or r.crossing then near=true end
      end
    end
  end
  -- 队尾刚进入观测范围时，主力可能已经在空中。允许它独自加入尚未落地的
  -- 同一波次，只接受位于已验证岸线之前的真实障碍，仍须自行检查起降与禁飞条件。
  local catchup=not near or n<2
  if n==0 or catchup and (not f.depth or airborne*2<#f.slots) then return records end
  local wave={origin=a,fx=fx,fy=fy,rows=f.depth or f.slots[#f.slots].row,
    view=view,horizon=horizon,size=n,wide=f.rows~=nil}
  local any=false
  for _,v in pairs(records) do
    local b=v.block
    if b and not b.clear and (not catchup or b.x*fx+b.y*fy+1<bank) then
      v.wave,any=wave,true
    end
  end
  if not any then return records end
  wave.catchup=catchup
  return records,wave
end

-- 成队时用领队和静止目标确定行军轴。横向让路只改变本机位置，不旋转整队。
-- 真正改变目标或重新编队时建立新轴。转弯和瓶颈仍然使用实走轨迹。
function frontage.align(f,pilot)
  local a,q=f.axis,f.target.position
  if a and a.goal.x==q.x and a.goal.y==q.y then return end
  local p=pilot.position
  local d=max(.1,dist(p,q))
  f.axis={x=(q.x-p.x)/d,y=(q.y-p.y)/d,goal={x=q.x,y=q.y}}
  f.gates=nil
end

-- 前方有真实阻挡时，先只提交到达近侧的这一小段路，避免提前绕远。
function frontage.runup(f,obs,r,d)
  if not obs or f.assault or f.reform_at or f.corridor or r.solo or r.flight or r.braced
    or r.nav and (r.nav.attack or r.nav.waypoints or r.nav.planning or r.nav.request or r.nav.retry)
    or d<=35 then return end
  local block=obs.block
  if not block or block.entry<=3.5 or obs.wave or block.object and not block.object.valid then return end
  local p=r.entity.position
  local step=block.entry-1
  return {x=p.x+step*block.dx,y=p.y+step*block.dy}
end

-- 各机甲沿本排的平行直线行进。纵向误差只调节步速，横向偏差在一整段内消除。
-- 端点必须在前方且整段足底通畅。新筑墙、引擎绕行或接敌立即交回相应控制。
function frontage.line(f,slot,r,obs,d,view,head)
  local nav=r.nav
  if not obs or obs.path or obs.block or not view or f.width<1 or f.corridor or f.reform_at or f.assault
    or f.open_at and f.step-f.open_at<slot.back or d<=36 or f.gates and d<=55 or r.crossing or r.flight or r.braced
    or f.target.type~="unit-spawner" or nav and (nav.attack or nav.waypoints or nav.planning or nav.request or nav.retry)
    then return end
  local a,p=f.axis,r.entity.position
  local fx,fy=a.x,a.y
  local x,y=a.goal.x-p.x,a.goal.y-p.y
  local along=x*fx+y*fy
  if along<=36 or r.solo and abs(y*fx-x*fy)>f.extent+6 then return end
  -- 领队短暂让路或落到队中时，由多数队员的投影维持纵向进度。
  local lead=min(8,max(0,f.virtual.median or 0))
  local lag=(head.x-p.x)*fx+(head.y-p.y)*fy-slot.back+lead
  local point=nav and nav.line==a and nav.goal
  if point then
    local dx,dy=point.x-p.x,point.y-p.y
    local ahead=dx*fx+dy*fy
    if ahead<=3 or abs(dy*fx-dx*fy)>.55*ahead then point=nil end
  end
  if not point then
    local step=min(42,along-28)
    local shift=max(-step*.32,min(step*.32,slot.side+y*fx-x*fy))
    point={x=p.x+step*fx-shift*fy,y=p.y+step*fy+shift*fx}
  end
  if ground.barrier(r.entity,point,nil,math.huge,view) then
    -- 外翼擦墙时沿本机已经探明的目标方向前进，避免为了凑队形撞墙。
    local t=min(reach(f)-1,d-28)/d
    point={x=p.x+x*t,y=p.y+y*t}
  end
  return point,lag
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

return frontage
