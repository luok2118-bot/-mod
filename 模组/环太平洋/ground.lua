-- 用机甲实际的足底和碰撞层做四邻域连通分量。网格为半格，斜角不视为出口。
local navigation = require("navigation")
local ground = {}
local floor, abs, max = math.floor, math.abs, math.max

local function regions(unit, center, radius, enclosed)
  local n = radius*2
  local stride = 2*n+3
  local origin = {x=floor(center.x*2+.5)/2, y=floor(center.y*2+.5)/2}
  local solid = navigation.terrain(unit,origin,n,stride)
  -- 加一圈不可行走的哨兵，避免在行尾错误地连到下一行。
  for i=-n,n do
    solid[i*stride+n+1],solid[i*stride-n-1]=true,true
    solid[i+(n+1)*stride],solid[i-(n+1)*stride]=true,true
  end
  local component,queue,main,yard = {},{}
  local steps = {-1,1,-stride,stride}
  for y=-n,n do
    for x=-n,n do
      local id = x+y*stride
      if not solid[id] and not component[id] then
        local block = {count=0, doors=0}
        local first,last = 1,1
        queue[1],component[id] = id,block
        while first<=last do
          local cell = queue[first]
          first = first+1
          local dy = floor((cell+n+1)/stride)
          local dx = cell-dy*stride
          local rim = max(abs(dx),abs(dy))
          block.count = block.count+1
          if rim==6 then block.doors = block.doors+1 end
          if rim==n then block.exit = true end
          for _,step in ipairs(steps) do
            local i = cell+step
            if not (solid[i] or component[i]) then
              last = last+1
              component[i],queue[last] = block,i
            end
          end
        end
        if enclosed and block.doors>0 and (not yard or block.doors>yard.doors) then yard=block end
        if block.exit and block.doors>0 and (not main or block.doors>main.doors
          or (block.doors==main.doors and block.count>main.count)) then main=block end
      end
    end
  end
  local function region(p)
    return component[floor((p.x-origin.x)*2+.5)+stride*floor((p.y-origin.y)*2+.5)]
  end
  return region,main or yard
end

-- 出仓区既要靠着前线外沿，又要通到 24 格布阵区以外，不能把建筑背后的孤岛当坡道。
function ground.outlet(front, name, enclosed)
  local unit={surface=front.surface,force=front.force,prototype=prototypes.entity[name]}
  local region,main=regions(unit,front.position,30,enclosed)
  return function(p) return main~=nil and region(p)==main end
end

local function available(unit,p)
  return not unit.surface.entity_prototype_collides(unit.name,p,false)
    and unit.surface.can_place_entity{name=unit.name,position=p,force=unit.force,
      build_check_type=defines.build_check_type.script}
end

-- 机甲沿目标方向扫过一个与足底等宽的走廊。线段与膨胀后的碰撞框求交，
-- 排除擦肩而过的树、行人、车辆、可开启的门以及同排队友。
local function interval(x,v,lo,hi)
  if math.abs(v)<1e-8 then
    if x<=lo or x>=hi then return math.huge,-math.huge end
    return -math.huge,math.huge
  end
  local a,b=(lo-x)/v,(hi-x)/v
  return math.min(a,b),math.max(a,b)
end

local moving={unit=true,["spider-unit"]=true,character=true,car=true,["spider-vehicle"]=true,
  locomotive=true,["cargo-wagon"]=true,["fluid-wagon"]=true,["artillery-wagon"]=true}
function ground.breakable(e)
  return e and e.valid and e.force.name=="neutral" and e.destructible and e.health and e.health>0 and
    (e.type=="tree" or (e.type=="simple-entity" and e.prototype.count_as_rock_for_filtered_deconstruction))
end

-- 同一轮行军共用一份静态地形。移动单位交给避碰处理，不能把自己人当作窄路。
-- 窗口只保存在本次调用栈内，下一轮重新观测。边缘外仍按原有掩码查询。
local function fixed(e,unit)
  return e.valid and e~=unit and not moving[e.type] and not (e.type=="gate" and e.force==unit.force)
    and e.type~="unit-spawner" and e.type~="turret"
end
function ground.view(unit,p,r)
  local s=unit.surface
  if not s.find_tiles_filtered then return end
  local mask=unit.prototype.collision_mask.layers
  local area={{p.x-r,p.y-r},{p.x+r,p.y+r}}
  local v={x=p.x,y=p.y,r=r,rows={},boxes={}}
  for _,tile in pairs(s.find_tiles_filtered{area=area,collision_mask=mask}) do
    local q=tile.position
    local row=v.rows[q.y] or {}
    row[q.x]=true
    v.rows[q.y]=row
  end
  for _,e in pairs(s.find_entities_filtered{area=area,collision_mask=mask}) do
    if fixed(e,unit) then
      local b=e.bounding_box
      local a,z=b.left_top,b.right_bottom
      v.boxes[#v.boxes+1]={a.x,a.y,z.x,z.y,e}
    elseif e.valid and (e.type=="unit-spawner" or e.type=="turret" or moving[e.type] and
      e.type~="unit" and e.type~="spider-unit" and e.type~="character") then
      -- 可攻击目标和载具不该触发起飞，但验证岸边连通性仍要考虑它们。
      v.detailed=true
    end
  end
  -- 对密林或由许多小墙段组成的厂区按 8 格分桶，查询只检查相交的格子。
  -- 每个桶引用同一个碰撞框，失效后不会留下可用的副本。
  v.empty=not next(v.rows) and #v.boxes==0
  if #v.boxes>=24 then
    v.bins,v.serial={},0
    for _,a in ipairs(v.boxes) do
      for y=floor(max(a[2],p.y-r)/8),floor(math.min(a[4],p.y+r)/8) do
        local row=v.bins[y] or {}
        v.bins[y]=row
        for x=floor(max(a[1],p.x-r)/8),floor(math.min(a[3],p.x+r)/8) do
          local bucket=row[x] or {}
          row[x]=bucket
          bucket[#bucket+1]=a
        end
      end
    end
  end
  return v
end

local function intersects(a,l,t,r,b)
  return l<a[3] and r>a[1] and t<a[4] and b>a[2] and a[5].valid
end

local function obstacles(v,l,t,r,b,visit)
  if not v.bins then
    for _,a in ipairs(v.boxes) do
      if intersects(a,l,t,r,b) then
        if not visit then return true end
        visit(a[1],a[2],a[3],a[4],a[5])
      end
    end
    return false
  end
  v.serial=v.serial+1
  for y=floor(t/8),floor(b/8) do
    local row=v.bins[y]
    if row then
      for x=floor(l/8),floor(r/8) do
        local bucket=row[x]
        if bucket then
          for _,a in ipairs(bucket) do
            if a[6]~=v.serial then
              a[6]=v.serial
              if intersects(a,l,t,r,b) then
                if not visit then return true end
                visit(a[1],a[2],a[3],a[4],a[5])
              end
            end
          end
        end
      end
    end
  end
  return false
end

local function covers(v,l,t,r,b)
  return v and l>=v.x-v.r and t>=v.y-v.r and r<=v.x+v.r and b<=v.y+v.r
end

-- 矩形足底静态校验。只用于队形和落地预选，触地还有实体碰撞与引擎放置检查。
local function solid(v,l,t,r,b)
  if v.empty then return false end
  for y=floor(t),math.ceil(b)-1 do
    local row=v.rows[y]
    if row then
      for x=floor(l),math.ceil(r)-1 do if row[x] then return true end end
    end
  end
  return obstacles(v,l,t,r,b)
end
function ground.blocked(unit,p,v)
  if v then
    local b=unit.prototype.collision_box.right_bottom
    local l,t,r,z=p.x-b.x,p.y-b.y,p.x+b.x,p.y+b.y
    if covers(v,l,t,r,z) then return solid(v,l,t,r,z) end
  end
  return unit.surface.entity_prototype_collides(unit.name,p,false)
end

function ground.barrier(unit,goal,from,horizon,view)
  local p,s=from or unit.position,unit.surface
  local dx,dy=goal.x-p.x,goal.y-p.y
  local d=math.sqrt(dx*dx+dy*dy)
  if d<.1 or not s.find_tiles_filtered then return end
  local x,y=dx/d,dy/d
  local box=unit.prototype.collision_box
  local w,h=box.right_bottom.x,box.right_bottom.y
  local look=math.min(d,horizon or 4.5)
  local area={{p.x+math.min(0,x*look)-w,p.y+math.min(0,y*look)-h},
    {p.x+math.max(0,x*look)+w,p.y+math.max(0,y*look)+h}}
  local mask=unit.prototype.collision_mask.layers
  local first
  local function check(l,t,r,b,entity)
    local ax,bx=interval(p.x,x,l-w,r+w)
    local ay,by=interval(p.y,y,t-h,b+h)
    local a,z=math.max(ax,ay,0),math.min(bx,by,d)
    if a>=z or a>look or (first and a>first.entry) then return end
    local clear=ground.breakable(entity)
    if first and a==first.entry and not clear then return end
    local m=(a+z)*.5
    first={entry=a,exit=z,dx=x,dy=y,x=p.x+m*x,y=p.y+m*y,range=d,kind=entity and entity.type or "tile",
      object=entity,clear=clear and entity or nil}
  end
  local l,t,r,b=area[1][1],area[1][2],area[2][1],area[2][2]
  if covers(view,l,t,r,b) then
    if view.empty then return end
    for ty=floor(t),math.ceil(b)-1 do
      local row=view.rows[ty]
      if row then
        for tx=floor(l),math.ceil(r)-1 do
          if row[tx] then check(tx,ty,tx+1,ty+1) end
        end
      end
    end
    obstacles(view,l,t,r,b,check)
    return first
  end
  for _,tile in pairs(s.find_tiles_filtered{area=area,collision_mask=mask}) do
    local q=tile.position
    check(q.x,q.y,q.x+1,q.y+1)
  end
  for _,e in pairs(s.find_entities_filtered{area=area,collision_mask=mask}) do
    if fixed(e,unit) then
      local b=e.bounding_box
      check(b.left_top.x,b.left_top.y,b.right_bottom.x,b.right_bottom.y,e)
    end
  end
  return first
end

-- 两条视线可能击中同一堵墙的不同实体。沿两个接触点的连线合并底盘碰撞区间，
-- 只有整段连续封闭才视为同一屏障，不能把有通道的两段墙或两片水面合并。
function ground.connected(unit,a,b,view)
  if not a or not b or a.clear or b.clear then return false end
  if a.object and a.object==b.object then return a.object.valid end
  local dx,dy=b.x-a.x,b.y-a.y
  local size=unit.prototype.collision_box.right_bottom
  local w,h=size.x,size.y
  local l,t=math.min(a.x,b.x)-w,math.min(a.y,b.y)-h
  local r,z=max(a.x,b.x)+w,max(a.y,b.y)+h
  if not covers(view,l,t,r,z) then
    view=ground.view(unit,{x=(l+r)/2,y=(t+z)/2},max(r-l,z-t)/2+1)
  end
  if not view then return false end
  local spans={}
  local function add(x,y,u,v,entity)
    if entity and ground.breakable(entity) then return end
    local ax,bx=interval(a.x,dx,x-w,u+w)
    local ay,by=interval(a.y,dy,y-h,v+h)
    local start,finish=max(0,ax,ay),math.min(1,bx,by)
    if start<finish then spans[#spans+1]={start,finish} end
  end
  obstacles(view,l,t,r,z,add)
  for y=floor(t),math.ceil(z)-1 do
    local row=view.rows[y]
    if row then
      for x=floor(l),math.ceil(r)-1 do if row[x] then add(x,y,x+1,y+1) end end
    end
  end
  table.sort(spans,function(i,j) return i[1]<j[1] end)
  local edge=0
  for _,span in ipairs(spans) do
    if span[1]>edge then return false end
    edge=max(edge,span[2])
    if edge>=1 then return true end
  end
  return false
end

-- 在目标一侧就地验证连通分量，四周均能落脚且走得出去。允许跨到另一片陆地。
local margins = {{-1,0},{1,0},{0,-1},{0,1}}
function ground.recheck(unit,p,view)
  if not available(unit,p) then return false end
  -- 空旷岸边先证明四向余量及至少一条直通出口。只有弯曲通道才需要完整连通分量。
  local x,y=floor(p.x*2+.5)/2,floor(p.y*2+.5)/2
  if not covers(view,x-9,y-9,x+9,y+9) then view=ground.view(unit,p,10) end
  local b=unit.prototype.collision_box.right_bottom
  local l,t,r,z=x-b.x,y-b.y,x+b.x,y+b.y
  -- 分别验证十字形的横向和纵向净空，斜岸的角落无需进入连通分量搜索。
  if view and not view.detailed and not solid(view,l-1,t,r+1,z) and not solid(view,l,t-1,r,z+1)
    and (not solid(view,l,t,r+8,z) or not solid(view,l,t,r,z+8)
      or not solid(view,l-8,t,r,z) or not solid(view,l,t-8,r,z)) then return true end
  if view then
    if solid(view,l,t,r,z) then return false end
    for _,v in ipairs(margins) do
      if solid(view,l+v[1],t+v[2],r+v[1],z+v[2]) then return false end
    end
  end
  local region=regions(unit,p,8)
  local r=region(p)
  if not (r and r.exit) then return false end
  for _,v in ipairs(margins) do
    if region{x=p.x+v[1],y=p.y+v[2]}~=r then return false end
  end
  return true
end

-- 每轮沿同一条射线向前探测一段，游标可存档，不限制总距离。只越障到第一个
-- 有纵深的落脚点，不穿越未生成区、不越过目标、不因临时占位跳过整片安全陆地。
function ground.landing(unit,goal,reserved,last,state,block,view,wave)
  block=block or ground.barrier(unit,goal)
  if not block or block.clear then return end
  local p,s=unit.position,unit.surface
  if not state or (state.from.x-p.x)^2+(state.from.y-p.y)^2>.01
    or (state.goal.x-goal.x)^2+(state.goal.y-goal.y)^2>.01 then
    state={from=p,goal=goal,cursor=math.max(3,math.ceil(block.exit+1))}
  end
  local cx,cy
  for _=1,128 do
    local d=state.cursor
    if d>=block.range or (state.open and d>state.open+5) then return end
    local q={x=p.x+d*block.dx,y=p.y+d*block.dy}
    if s.is_chunk_generated then
      local x,y=floor(q.x/32),floor(q.y/32)
      if x~=cx or y~=cy then
        if not s.is_chunk_generated({x=x,y=y}) then return end
        cx,cy=x,y
      end
    end
    local shore=wave and wave.shore or view
    if not ground.blocked(unit,q,shore) then
      -- 长航段在远岸另取一次本轮快照，避免每台机甲都重复读整片水面。
      if wave and not wave.shore and not covers(view,q.x-9,q.y-9,q.x+9,q.y+9) then
        shore=ground.view(unit,{x=q.x+block.dx*5,y=q.y+block.dy*5},24)
        wave.shore=shore
      end
      if ground.recheck(unit,q,shore) then
        state.open=state.open or d
        if not reserved(q) and (not last or (q.x-last.x)^2+(q.y-last.y)^2>4) then return q end
      end
    end
    state.cursor=d+1
  end
  return nil,state
end

-- 只在本机独立测得的对岸附近寻找备用落点。横向让位优先于向前多飞。
local slot_offsets
local function build_slot_offsets()
  local list = {}
  for ring = 0, 2 do
    for ix = -ring, ring do
      for iy = -ring, ring do
        if max(abs(ix), abs(iy)) == ring then
          list[#list+1] = {ix*2.5, iy*2.5, ring}
        end
      end
    end
  end
  return list
end

function ground.slot(unit,base,goal,taken,block)
  slot_offsets=slot_offsets or build_slot_offsets()
  local list,from={},unit.position
  local dx,dy=base.x-from.x,base.y-from.y
  local d=math.sqrt(dx*dx+dy*dy)
  if d<.01 then return end
  for i,o in ipairs(slot_offsets) do
    local q={x=base.x+o[1],y=base.y+o[2]}
    local advance=(o[1]*dx+o[2]*dy)/d
    if advance>=-.2 and (q.x-from.x)^2+(q.y-from.y)^2<(goal.x-from.x)^2+(goal.y-from.y)^2
      and not taken(q) then
      list[#list+1]={p=q,score=o[3]*12+abs(advance)+i*.0001}
    end
  end
  table.sort(list,function(a,b) return a.score<b.score end)
  for _,c in ipairs(list) do
    local q=c.p
    if not unit.surface.is_chunk_generated or unit.surface.is_chunk_generated({x=floor(q.x/32),y=floor(q.y/32)}) then
      local crossed=ground.barrier(unit,q,nil,math.max(4.5,block.entry+2))
      if crossed and not crossed.clear and crossed.kind==block.kind and crossed.object==block.object
        and crossed.exit+1<=math.sqrt((q.x-from.x)^2+(q.y-from.y)^2)
        and ground.recheck(unit,q) then return q end
    end
  end
end

-- 同批起飞的机甲在各自确认的对岸排列。前排落得稍远，给后排让出靠岸位置。
-- 所有备选点都必须仍跨过原障碍，且和本机探明的落点在同一片畅通地面。
function ground.berth(unit,base,goal,taken,block,wave,slot)
  local a,x,y=wave.origin,wave.fx,wave.fy
  local dx,dy=base.x-a.x,base.y-a.y
  local forward,lateral=dx*x+dy*y,dy*x-dx*y
  local pitch=2.6
  wave.bank=wave.bank or forward
  local first=math.ceil((forward-wave.bank-.15)/pitch)
  local lane=floor(lateral/pitch+.5)
  -- 跨过长墙时尽量在原列的延长线上落地，避免不同列在对岸汇成一列又交叉展开。
  if wave.wide then
    local assigned=floor(slot.side/2.4+.5)
    lane=lane+max(-3,math.min(3,assigned-lane))
  end
  local ranks=math.max(5,math.min(12,wave.rows+1))
  local depth=math.min(ranks-1,wave.rows-slot.row)
  local start=unit.position
  local backup
  local function attempt(side,back)
    local z=wave.bank+(first+back)*pitch
    local q={x=a.x+z*x-side*pitch*y,y=a.y+z*y+side*pitch*x}
    if taken(q) or (q.x-goal.x)^2+(q.y-goal.y)^2>=(start.x-goal.x)^2+(start.y-goal.y)^2
      or (q.x-start.x)^2+(q.y-start.y)^2>=block.range^2 then return end
    if unit.surface.is_chunk_generated and not unit.surface.is_chunk_generated({x=floor(q.x/32),y=floor(q.y/32)}) then return end
    local crossed=ground.barrier(unit,q,nil,wave.horizon,wave.view)
    -- 斜墙常由很多段独立实体拼成。允许横移后跨过相邻墙段，落点与
    -- 本机探明的第一处对岸之间必须整段可通行，不能越过第二道障碍。
    if crossed and not crossed.clear and crossed.kind==block.kind
      and (crossed.exit+1)^2<=(q.x-start.x)^2+(q.y-start.y)^2
      and not ground.barrier(unit,q,base,math.huge,wave.shore or wave.view)
      and ground.recheck(unit,q,wave.shore or wave.view) then
      -- 优先给下一步留出路，若全部被挡，保留首个通过落脚核验的备选。
      if not ground.barrier(unit,goal,q,2.4,wave.shore or wave.view) then return q end
      backup=backup or q
    end
  end
  for i=0,math.max(10,math.ceil(wave.size/ranks)+3) do
    local col=lane+math.ceil(i/2)*(i%2==0 and 1 or -1)
    for j=0,ranks-1 do
      local q=attempt(col,(depth+j)%ranks)
      if q then return q end
    end
  end
  return backup
end

return ground
