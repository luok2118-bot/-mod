-- 原生全局寻路失效后，在真实碰撞层上做局部 A*。半格网格，按足底膨胀障碍。
-- 规划只返回路点。移动、开门和碰撞仍交由游戏的单位 AI 执行。
local navigation = {}
local floor, ceil, abs, min, max = math.floor, math.ceil, math.abs, math.min, math.max
local diagonal = math.sqrt(2) - 1
local function octile(x, y)
  x, y = abs(x), abs(y)
  return max(x, y) + diagonal * min(x, y)
end

-- 二叉最小堆，等总代价时优先离出口近的节点。
local function before(a, b)
  return a.f < b.f or (a.f == b.f and a.h < b.h)
end
local function push(heap, node)
  local i = #heap + 1
  while i > 1 do
    local parent = floor(i / 2)
    if not before(node, heap[parent]) then break end
    heap[i], i = heap[parent], parent
  end
  heap[i] = node
end
local function pop(heap)
  local result, last = heap[1], table.remove(heap)
  if #heap == 0 then return result end
  local i = 1
  while 2*i <= #heap do
    local j = 2*i
    if heap[j+1] and before(heap[j+1], heap[j]) then j = j+1 end
    if not before(heap[j], last) then break end
    heap[i], i = heap[j], j
  end
  heap[i] = last
  return result
end

function navigation.terrain(unit, origin, size, stride, avoid, want_clear)
  local blocked, cost = {}, {}
  local box = unit.prototype.collision_box
  local hw, hh = box.right_bottom.x, box.right_bottom.y
  local function stamp(x1, y1, x2, y2, weight)
    -- 恰好贴边时允许穿过一格宽的通道。
    local l = max(-size, floor((x1 - hw - origin.x)*2)+1)
    local r = min(size, ceil((x2 + hw - origin.x)*2)-1)
    local t = max(-size, floor((y1 - hh - origin.y)*2)+1)
    local b = min(size, ceil((y2 + hh - origin.y)*2)-1)
    for y = t, b do
      for i = stride*y+l, stride*y+r do
        if weight then cost[i] = (cost[i] or 0) + weight else blocked[i] = true end
      end
    end
  end
  local edge = size/2 + 2
  local area = {{origin.x-edge, origin.y-edge}, {origin.x+edge, origin.y+edge}}
  local surface, mask = unit.surface, unit.prototype.collision_mask.layers
  for _, tile in pairs(surface.find_tiles_filtered{area=area, collision_mask=mask}) do
    local p = tile.position
    stamp(p.x,p.y,p.x+1,p.y+1)
  end
  for _, e in pairs(surface.find_entities_filtered{area=area, collision_mask=mask}) do
    if e.valid and e ~= unit and not (e.type == "gate" and e.force == unit.force) then
      local bbox = e.bounding_box
      local a,b = bbox.left_top, bbox.right_bottom
      local mobile = e.type == "unit" or e.type == "character" or e.type == "spider-unit"
      stamp(a.x,a.y,b.x,b.y,mobile and 4 or nil)
      if mobile then stamp(a.x-.75,a.y-.75,b.x+.75,b.y+.75,.8) end
      -- 队外只按当前实体碰撞处理，绝不读取其意图或预留路线。
      local ally = e.type=="unit" and e.force==unit.force and storage.robots[e.unit_number]
      local self=ally and storage.robots[unit.unit_number]
      local nav = self and self.squad_key and self.squad_key==ally.squad_key and ally.nav
      if nav and nav.waypoints then
        local from, left = e.position, 7
        for i=nav.cursor, #nav.waypoints do
          local to = nav.waypoints[i]
          local dx,dy = to.x-from.x, to.y-from.y
          local steps = ceil(math.sqrt(dx*dx+dy*dy))
          for j=1,min(left,steps) do
            local x,y = from.x+dx*j/steps, from.y+dy*j/steps
            stamp(x-.3,y-.3,x+.3,y+.3,1.2)
          end
          left,from = left-steps,to
          if left<=0 then break end
        end
      end
    end
  end
  -- 对已走失败的出口加临时代价，仍允许唯一的可行通路。
  for _, p in ipairs(avoid or {}) do stamp(p.x-.9,p.y-.9,p.x+.9,p.y+.9,9) end
  if not want_clear then return blocked, cost end
  -- 以所有障碍为源做有限步广度优先，得到每个可通行半格到最近障碍的距离。
  -- 路径规划据此偏好能容纳队形的宽通道，窄路只在必要时通过。
  local clear, queue, head = {}, {}, 0
  for y = -size, size do
    local row = y*stride
    for x = -size, size do
      local id = x+row
      if blocked[id] then
        clear[id] = 0
        queue[#queue+1] = id
      end
    end
  end
  while head < #queue do
    head = head+1
    local id = queue[head]
    local d = clear[id]
    if d < 6 then
      local k = id + size
      local y = floor(k/stride)
      local x = k - y*stride - size
      local nd = d+1
      if x < size then
        local nid = id+1
        if not clear[nid] and not blocked[nid] then clear[nid], queue[#queue+1] = nd, nid end
      end
      if x > -size then
        local nid = id-1
        if not clear[nid] and not blocked[nid] then clear[nid], queue[#queue+1] = nd, nid end
      end
      if y < size then
        local nid = id+stride
        if not clear[nid] and not blocked[nid] then clear[nid], queue[#queue+1] = nd, nid end
      end
      if y > -size then
        local nid = id-stride
        if not clear[nid] and not blocked[nid] then clear[nid], queue[#queue+1] = nd, nid end
      end
    end
  end
  return blocked, cost, clear
end

local offsets = {{1,0},{0,1},{-1,0},{0,-1},{1,1},{-1,1},{-1,-1},{1,-1}}
function navigation.begin(unit, goal, radius, attempt, avoid)
  local p = unit.position
  local origin = {x=floor(p.x*2+.5)/2,y=floor(p.y*2+.5)/2}
  local size = min(72, 32 + (attempt-1)*16)
  local stride = 2*size+5
  local blocked, cost, clear = navigation.terrain(unit, origin, size, stride, avoid, true)
  local gx, gy = (goal.x-origin.x)*2, (goal.y-origin.y)*2
  local heap, best, closed = {}, {}, {}
  local start = {x=0, y=0, id=0, g=0, h=octile(gx,gy), f=octile(gx,gy)}
  push(heap, start)
  best[0] = 0
  return {origin=origin, size=size, stride=stride, radius=radius, blocked=blocked, cost=cost,
    clear=clear, gx=gx, gy=gy, heap=heap, best=best, closed=closed, start=start}
end

-- 可跨 tick 的搜索只保存数值和普通表。用固定出堆次数分帧，联机时不读取本机时钟。
function navigation.advance(s,quota)
  local origin,size,stride,radius=s.origin,s.size,s.stride,s.radius
  local blocked,cost,clear=s.blocked,s.cost,s.clear
  local gx,gy,heap,best,closed,start=s.gx,s.gy,s.heap,s.best,s.closed,s.start
  local finish,frontier,nearest=nil,s.frontier,s.nearest
  while #heap > 0 do
    if quota then
      if quota<=0 then
        s.frontier,s.nearest=frontier,nearest
        return nil,"pending"
      end
      quota=quota-1
    end
    local n = pop(heap)
    if frontier and n.f >= frontier.f then break end
    if not closed[n.id] then
      closed[n.id] = true
      local x,y = n.x,n.y
      if (x-gx)^2+(y-gy)^2 <= (radius*2)^2 then finish = n break end
      if abs(x)==size or abs(y)==size then
        -- 目标在视窗外，选总成本最低的出口。U 形死路允许先往反方向撤。
        if not frontier or before(n,frontier) then frontier = n end
      else
        if not nearest or n.h < nearest.h then nearest = n end
        for k, step in ipairs(offsets) do
          local dx,dy = step[1],step[2]
          local id = n.id+dx+dy*stride
          if not (closed[id] or blocked[id]) and
            (k <= 4 or not (blocked[n.id+dx] or blocked[n.id+dy*stride])) then
            -- 单位到点有停止半径。贴墙拐弯时给足底预留半格转向余量，狭缝为唯一出路时仍可走。
            local wall = blocked[id+1] or blocked[id-1] or blocked[id+stride] or blocked[id-stride]
              or blocked[id+stride+1] or blocked[id+stride-1] or blocked[id-stride+1] or blocked[id-stride-1]
            local bend = n.dx and (dx~=n.dx or dy~=n.dy)
            local clearance = clear and (clear[id] or 6) or 6
            local narrow = clearance <= 1 and 4 or clearance == 2 and 2 or clearance == 3 and .8 or 0
            local g = n.g + (k<=4 and 1 or 1+diagonal) + (cost[id] or 0)
              + (wall and 3.5 or 0) + (bend and .25 or 0) + narrow
            if not best[id] or g < best[id] then
              best[id] = g
              local h = octile(gx-x-dx,gy-y-dy)
              push(heap,{id=id,x=x+dx,y=y+dy,g=g,h=h,f=g+h,parent=n,dx=dx,dy=dy})
            end
          end
        end
      end
    end
  end
  -- 近处封闭目标不能把队员引到视窗外。先尝试扩大搜索，再交给战略超时重新选巢。
  if not finish and max(abs(gx),abs(gy))<size then
    if size < 72 and frontier then return nil,"expand" end
    return
  end
  finish = finish or frontier or (nearest and nearest.h < start.h-4 and nearest)
  if not finish or not finish.parent then return end
  -- 只合并同向的连续线段，不跨过障碍角点。
  local reverse, points, child = {}, {}, nil
  while finish.parent do
    if not child or child.dx~=finish.dx or child.dy~=finish.dy then
      reverse[#reverse+1] = {x=origin.x+finish.x/2, y=origin.y+finish.y/2}
    end
    child, finish = finish, finish.parent
  end
  for i=#reverse,1,-1 do points[#points+1]=reverse[i] end
  return points
end

function navigation.plan(unit,goal,radius,attempt,avoid)
  local points,status
  repeat
    points,status=navigation.advance(navigation.begin(unit,goal,radius,attempt,avoid))
    attempt=attempt+1
  until status~="expand"
  return points
end

return navigation
