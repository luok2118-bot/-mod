-- 近处直接查询。远处按地表复用四叉树，索引构建和搜索都允许跨 tick 暂停。
-- 队列、索引和游标均保存在 storage，读档和联机中途加入不会改变执行顺序。
local targeting = {}
local RADIUS, SNAPSHOT_TICKS = 128, 600
local MAX_ORDERS, WORK, LOCAL_LIMIT = 8, 384, 48

local function queue()
  return {first = 1, last = 0}
end

function targeting.reset()
  storage.search = {near = queue(), far = queue(), maps = {}}
end

local function enqueue(q, job)
  q.last = q.last + 1
  q[q.last] = job
end

function targeting.request(key, squad)
  if squad.searching then return end
  enqueue(storage.search.near, {key = key})
  squad.searching = true
end

local function quadrant(x, y, mx, my)
  return (x >= mx and 1 or 0) + (y >= my and 2 or 0) + 1
end

-- 根节点覆盖整张地图。叶节点边长 64 格，同一叶内按查询原序逐一检查。
local function insert(node, entity)
  if not entity.valid then return end
  local pos = entity.position
  while true do
    -- 地图边缘常有大片空白，用实际有虫巢的包围盒而非整个象限计算距离。
    if not node.left or pos.x < node.left then node.left = pos.x end
    if not node.right or pos.x > node.right then node.right = pos.x end
    if not node.top or pos.y < node.top then node.top = pos.y end
    if not node.bottom or pos.y > node.bottom then node.bottom = pos.y end
    if node.size <= 64 then break end
    local h = node.size / 2
    local i = quadrant(pos.x, pos.y, node.x + h, node.y + h)
    if not node[i] then
      node[i] = {x = node.x + (i % 2 == 0 and h or 0), y = node.y + (i > 2 and h or 0), size = h}
    end
    node = node[i]
  end
  node[#node + 1] = entity
end

local function lower_bound(node, pos)
  if not node.left then return math.huge end
  local dx = math.max(node.left - pos.x, 0, pos.x - node.right)
  local dy = math.max(node.top - pos.y, 0, pos.y - node.bottom)
  return dx * dx + dy * dy
end

local function consider(job, entity, squad, tick, hostile)
  if not entity.valid then return end
  local pos = entity.position
  local dx, dy = job.pos.x - pos.x, job.pos.y - pos.y
  local d = dx * dx + dy * dy
  if job.dist and d >= job.dist then return end
  local expiry = squad.blacklist[entity.unit_number]
  if (not expiry or expiry <= tick) and hostile(squad.group.force, entity.force) then
    job.best, job.dist = entity, d
  end
end

local function nearby(job, squad, tick, hostile)
  local group = squad.group
  job.pos = group.position
  local candidates = group.surface.find_entities_filtered{
    type = "unit-spawner", position = job.pos, radius = RADIUS, limit = LOCAL_LIMIT,
  }
  for _, entity in ipairs(candidates) do consider(job, entity, squad, tick, hostile) end
  -- 达到截断数量时仍走精确搜索，不能把列表里的第一个当作最近目标。
  return #candidates < LOCAL_LIMIT and job.dist and job.dist <= RADIUS * RADIUS
end

local function search(job, squad, tick, budget, hostile)
  if not job.map then
    local surface, maps = squad.group.surface, storage.search.maps
    local sid = surface.index
    local map = maps[sid]
    if not map or tick >= map.expires then
      map = {root = {x = -1048576, y = -1048576, size = 2097152},
        pending = surface.find_entities_filtered{type = "unit-spawner"}, cursor = 1,
        expires = tick + SNAPSHOT_TICKS}
      maps[sid] = map
    end
    job.map = map
    job.stack = {map.root}
  end
  local map = job.map
  while map.pending and budget > 0 do
    local item = map.pending[map.cursor]
    if not item then
      map.pending, map.expires = nil, tick + SNAPSHOT_TICKS
    else
      insert(map.root, item)
      map.cursor = map.cursor + 1
      budget = budget - 4
    end
  end
  local stack = job.stack
  while #stack > 0 and budget > 0 do
    local node = stack[#stack]
    budget = budget - 1
    if job.dist and lower_bound(node, job.pos) >= job.dist then
      stack[#stack], job.cursor = nil, nil
    elseif node.size <= 64 then
      local i = job.cursor or 1
      while node[i] and budget > 0 do
        consider(job, node[i], squad, tick, hostile)
        i, budget = i + 1, budget - 1
      end
      if node[i] then job.cursor = i else stack[#stack], job.cursor = nil, nil end
    else
      stack[#stack] = nil
      -- 就近访问子区域，找到候选后可按距离下界跳过整片区域。
      local first, distance
      for i = 1, 4 do
        local child = node[i]
        if child then
          local d = lower_bound(child, job.pos)
          if not job.dist or d < job.dist then
            if not distance or d < distance then
              if first then stack[#stack + 1] = first end
              first, distance = child, d
            else
              stack[#stack + 1] = child
            end
          end
        end
      end
      if first then stack[#stack + 1] = first end
    end
  end
  return #stack == 0, budget
end

local function finish(squad, target, tick, hostile, order)
  squad.searching = nil
  if target and target.valid and hostile(squad.group.force, target.force)
    and (squad.blacklist[target.unit_number] or 0) <= tick then
    order(squad, target, tick)
  else
    -- 搜索期间目标已被别队消灭时尽快重查。空地图按正常周期重试。
    squad.retry_at = tick + (target and 15 or 300)
  end
end

local function process(q, local_search, tick, hostile, order)
  local budget = WORK
  for _ = 1, MAX_ORDERS do
    if q.first > q.last or budget <= 0 then break end
    local job = q[q.first]
    local squad = storage.squads[job.key]
    local group = squad and squad.group
    if group and group.valid and squad.searching then
      if local_search then
        if nearby(job, squad, tick, hostile) then
          finish(squad, job.best, tick, hostile, order)
        else
          enqueue(storage.search.far, job)
        end
      else
        local done
        done, budget = search(job, squad, tick, budget, hostile)
        if not done then return end
        finish(squad, job.best, tick, hostile, order)
      end
    elseif squad then
      squad.searching = nil
    end
    q[q.first], q.first = nil, q.first + 1
  end
  if q.first > q.last then q.first, q.last = 1, 0 end
end

function targeting.run(tick, hostile, order)
  local state = storage.search
  if tick % 300 == 0 then
    for id, map in pairs(state.maps) do
      if tick >= map.expires then state.maps[id] = nil end
    end
  end
  -- 远端建索引时，近处已接敌的小队也能立即得到命令。
  if state.near.first <= state.near.last then process(state.near, true, tick, hostile, order) end
  if state.far.first <= state.far.last then process(state.far, false, tick, hostile, order) end
end

return targeting
