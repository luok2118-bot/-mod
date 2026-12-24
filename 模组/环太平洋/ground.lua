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
local function natural(e)
  return e.force.name=="neutral" and e.destructible and e.health and e.health>0 and
    (e.type=="tree" or (e.type=="simple-entity" and e.prototype.count_as_rock_for_filtered_deconstruction))
end

function ground.barrier(unit,goal,from,horizon)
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
    local clear=entity and natural(entity)
    if first and a==first.entry and not clear then return end
    first={entry=a,exit=z,dx=x,dy=y,range=d,kind=entity and entity.type or "tile",
      object=entity,clear=clear and entity or nil}
  end
  for _,tile in pairs(s.find_tiles_filtered{area=area,collision_mask=mask}) do
    local q=tile.position
    check(q.x,q.y,q.x+1,q.y+1)
  end
  for _,e in pairs(s.find_entities_filtered{area=area,collision_mask=mask}) do
    if e.valid and e~=unit and not moving[e.type] and not (e.type=="gate" and e.force==unit.force)
      and e.type~="unit-spawner" and e.type~="turret" then
      local b=e.bounding_box
      check(b.left_top.x,b.left_top.y,b.right_bottom.x,b.right_bottom.y,e)
    end
  end
  return first
end

-- 在目标一侧就地验证连通分量，四周均能落脚且走得出去。允许跨到另一片陆地。
local margins = {{-1,0},{1,0},{0,-1},{0,1}}
function ground.recheck(unit,p)
  if not available(unit,p) then return false end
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
function ground.landing(unit,goal,reserved,last,state,block)
  block=block or ground.barrier(unit,goal)
  if not block or block.clear then return end
  local p,s=unit.position,unit.surface
  if not state or (state.from.x-p.x)^2+(state.from.y-p.y)^2>.01
    or (state.goal.x-goal.x)^2+(state.goal.y-goal.y)^2>.01 then
    state={from=p,goal=goal,cursor=math.max(3,math.ceil(block.exit+1))}
  end
  for _=1,48 do
    local d=state.cursor
    if d>=block.range or (state.open and d>state.open+5) then return end
    local q={x=p.x+d*block.dx,y=p.y+d*block.dy}
    if s.is_chunk_generated and not s.is_chunk_generated({x=floor(q.x/32),y=floor(q.y/32)}) then return end
    if ground.recheck(unit,q) then
      state.open=state.open or d
      if not reserved(q) and (not last or (q.x-last.x)^2+(q.y-last.y)^2>4) then return q end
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
      local crossed=ground.barrier(unit,q)
      if crossed and not crossed.clear and crossed.kind==block.kind and crossed.object==block.object
        and crossed.exit+1<=math.sqrt((q.x-from.x)^2+(q.y-from.y)^2)
        and ground.recheck(unit,q) then return q end
    end
  end
end

return ground
