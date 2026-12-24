-- 用机甲实际的足底和碰撞层做四邻域连通分量。网格为半格，斜角不视为出口。
local navigation = require("navigation")
local ground = {}
local floor, abs, max = math.floor, math.abs, math.max

local function regions(unit, center, radius)
  local n = radius*2
  local stride = 2*n+3
  local origin = {x=floor(center.x*2+.5)/2, y=floor(center.y*2+.5)/2}
  local solid = navigation.terrain(unit,origin,n,stride)
  -- 加一圈不可行走的哨兵，避免在行尾错误地连到下一行。
  for i=-n,n do
    solid[i*stride+n+1],solid[i*stride-n-1]=true,true
    solid[i+(n+1)*stride],solid[i-(n+1)*stride]=true,true
  end
  local component,queue,main = {},{}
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
        if block.exit and block.doors>0 and (not main or block.doors>main.doors
          or (block.doors==main.doors and block.count>main.count)) then main=block end
      end
    end
  end
  local function region(p)
    return component[floor((p.x-origin.x)*2+.5)+stride*floor((p.y-origin.y)*2+.5)]
  end
  return region,main
end

-- 出仓区既要靠着前线外沿，又要通到 24 格布阵区以外，不能把建筑背后的孤岛当坡道。
function ground.outlet(front, name)
  local unit={surface=front.surface,force=front.force,prototype=prototypes.entity[name]}
  local region,main=regions(unit,front.position,30)
  return function(p) return main~=nil and region(p)==main end
end

local function available(unit,p)
  return not unit.surface.entity_prototype_collides(unit.name,p,false)
    and unit.surface.can_place_entity{name=unit.name,position=p,force=unit.force,
      build_check_type=defines.build_check_type.script}
end

-- 降落场必须能步行走出本地窗口。若本来就能走到外沿，只在同一片陆地上脱困。
local margins = {{-1,0},{1,0},{0,-1},{0,1}}
local function field(unit)
  local region=regions(unit,unit.position,20)
  local home=region(unit.position)
  return function(p)
    local r=region(p)
    if not (r and r.exit) or (home and home.exit and r~=home) then return false end
    for _,v in ipairs(margins) do
      if region{x=p.x+v[1],y=p.y+v[2]}~=r then return false end
    end
    return true
  end
end

function ground.recheck(unit,p)
  return available(unit,p) and field(unit)(p)
end

function ground.landing(unit,goal,reserved,last)
  local pass=field(unit)
  local p,best,score=unit.position,nil,math.huge
  for dy=-12,12 do
    for dx=-12,12 do
      local d2=dx*dx+dy*dy
      if d2>=16 and d2<=144 then
        local q={x=p.x+dx,y=p.y+dy}
        local value=math.sqrt((q.x-goal.x)^2+(q.y-goal.y)^2)+.06*d2
        if value<score and pass(q) and (not last or (q.x-last.x)^2+(q.y-last.y)^2>16)
          and not reserved(q) and available(unit,q) then
          best,score=q,value
        end
      end
    end
  end
  return best
end

return ground
