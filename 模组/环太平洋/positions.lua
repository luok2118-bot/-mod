-- 虚拟队首、阵位继承和攻坚展开。只在抵达射程之前走位，任何接敌立即交还武器。
local positions={}
local assignment=require("assignment")
local balance=require("prototypes.balance")
local ground=require("ground")
local mobility=require("mobility")
local tactics=require("tactics")
local min,max,sqrt,abs=math.min,math.max,math.sqrt,math.abs
local function dist(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

-- 同兵种按距离、换边和旧队位代价做最小费用分配。已选出的领行者单独保留。
function positions.assign(f)
  local groups={}
  local origin=f.trail[1]
  for i,s in ipairs(f.slots) do
    if i>1 then
      local kind=storage.robots[s.key].type
      local row=groups[kind] or {}
      row[#row+1]=s
      groups[kind]=row
    end
  end
  for _,row in pairs(groups) do
    local ids,cost={},{}
    for i,s in ipairs(row) do
      ids[i],cost[i]=s.key,{}
      local r=storage.robots[s.key]
      local p=r.entity.position
      local dx,dy=p.x-origin.x,p.y-origin.y
      local along,side=dx*f.fx+dy*f.fy,dy*f.fx-dx*f.fy
      for j,place in ipairs(row) do
        local transfer=r.station and abs(r.station.side-place.side)+abs(r.station.back-place.back) or 0
        local cross=side*place.side<0 and 4 or 0
        cost[i][j]=(side-place.side)^2+min(20,abs(along+place.back))^2+.8*transfer+cross
      end
    end
    for i,j in pairs(assignment.solve(cost)) do row[j].key=ids[i] end
  end
  for _,s in ipairs(f.slots) do
    storage.robots[s.key].station={back=s.back,side=s.side}
  end
  f.virtual={x=origin.x,y=origin.y,lead=0}
end

-- 把每台机甲的位置换算为它所认定的队首位置，取纵向中位数。
-- 以实走轨迹约束虚拟队首，拐角收回预测量，防止隔墙拉队或跳过弯道。
function positions.advance(f)
  local a=f.trail[#f.trail]
  local offsets={}
  for _,s in ipairs(f.slots) do
    local r=storage.robots[s.key]
    if not (r.flight or r.solo or r.crossing or r.watch and r.watch.detached) then
      local p=r.entity.position
      offsets[#offsets+1]=(p.x-a.x)*f.fx+(p.y-a.y)*f.fy+s.back
    end
  end
  table.sort(offsets)
  local median=offsets[math.ceil(#offsets/2)] or 0
  local v=f.virtual
  local lead=min(3,max(-.65,median*.55))*f.width
  v.lead=v.lead+max(-.35,min(.35,lead-v.lead))
  v.x,v.y=a.x+v.lead*f.fx,a.y+v.lead*f.fy
  v.median=median
end

-- 在靠近本队的一侧沿弧线分配不同进攻入口。先看真实地形与危险，再按同排
-- 到达代价分派。没有合法入口时保留直攻，绝不为了包围而绕到巢后。
function positions.deploy(squad,f,tick,view)
  -- 同一次攻巢保留已分配的入口。反复按瞬时距离重排会让两翼中途交换位置。
  if f.gates then return end
  f.gates={}
  if f.target.type~="unit-spawner" or #f.slots<3 then return end
  local center=f.target.position
  local origin=storage.robots[f.guide].entity.position
  local axis=max(.01,dist(origin,center))
  local fx,fy=(center.x-origin.x)/axis,(center.y-origin.y)/axis
  local rows={}
  for _,slot in ipairs(f.slots) do
    local r=storage.robots[slot.key]
    if not (r.solo or r.flight or r.braced or r.crossing or r.nav and r.nav.attack) then
      local kind=r.type
      rows[kind]=rows[kind] or {}
      table.insert(rows[kind],r)
    end
  end
  for kind,row in pairs(rows) do
    local n=#row
    local range=balance[kind].range
    local radius=max(6,range+3)
    local span=min(2.45,(n-1)*2.7/radius)
    local spots={}
    for i=1,n do
      local angle=n>1 and ((i-1)/(n-1)-.5)*span or 0
      local c,s=math.cos(angle),math.sin(angle)
      local q={x=center.x-radius*(fx*c-fy*s),y=center.y-radius*(fy*c+fx*s)}
      local e=row[1].entity
      if not ground.blocked(e,q,view) then
        spots[#spots+1]={pos=q,hazard=tactics.danger(squad.tactics,q),
          approach=max(0,mobility.range_distance(q,f.target)-range)}
      end
    end
    local cost={}
    for i,r in ipairs(row) do
      local e=r.entity
      local p=e.position
      local speed=(r.cruise or balance[kind].speed)*.68
      local direct=max(0,mobility.range_distance(p,f.target)-range)
      local obstacle=ground.barrier(e,center,nil,direct,view)
      cost[i]={}
      for j,spot in ipairs(spots) do
        local length=dist(p,spot.pos)
        -- 不能只比较到入口的距离。检查到入口、从入口到射程边界两段路。
        local block=ground.barrier(e,spot.pos,nil,length,view)
          or ground.barrier(e,center,spot.pos,spot.approach,view)
        local cost_to_fire=(length+spot.approach)/speed
        cost[i][j]=block and 1e7 or cost_to_fire+spot.hazard*(kind=="gpt" and 3 or 20)
      end
      -- 代价过高时直接向巢推进。为每人留一个互不冲突的后备席位。
      local fallback=(direct+7)/speed+(obstacle and not obstacle.clear and 240 or 0)
      for j=1,n do cost[i][#spots+j]=fallback end
    end
    for i,j in pairs(assignment.solve(cost)) do
      if spots[j] then f.gates[row[i].entity.unit_number]=spots[j].pos end
    end
  end
end

function positions.gate(f,robot,d,view)
  local q=f.gates and f.gates[robot.entity.unit_number]
  if not q or d<=max(7,balance[robot.type].range+4) or d>55
    or robot.solo or robot.braced or (robot.nav and (robot.nav.attack or robot.nav.planning or robot.nav.request
      or robot.nav.waypoints)) then return end
  local p=robot.entity.position
  local goal=f.target.position
  local s=dist(p,q)
  local dot=(q.x-p.x)*(goal.x-p.x)+(q.y-p.y)*(goal.y-p.y)
  if s>1.5 and dot>.55*d*s and dist(q,goal)<d-1 and not ground.barrier(robot.entity,q,nil,s,view) then return q end
  -- 已通过、偏转过大或入口被堵，之后直接攻击，不折返补位。
  f.gates[robot.entity.unit_number]=nil
end
return positions
