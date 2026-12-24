-- 近处直接查询。远处按地表复用四叉树，索引构建和搜索都允许跨 tick 暂停。
-- 队列、索引和游标均保存在 storage，读档和联机中途加入不会改变执行顺序。
local targeting = {}
local sectors = require("sectors")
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

function targeting.request(key, squad, tick)
  if squad.searching then return end
  local zone = squad.zone
  if zone.quiet then
    -- 一支队伍代表整个休眠战区复查。若该队在排队时消失，下一秒由其他队接替。
    squad.sleeping = true
    if tick < (zone.renew or 0) then return end
    zone.renew = tick + 60
  end
  enqueue(storage.search.near, {key = key, revision = squad.zone.revision})
  squad.searching = true
end

-- 出仓前也走同一个限流队列，不凭过期目标出仓。
function targeting.ready(fl, tick, hostile)
  local zone = fl.zone
  if sectors.accept(zone, fl.entity.force, fl.contact, tick, hostile) then return true end
  fl.contact = nil
  if not fl.searching and tick >= (zone.quiet or 0) then
    enqueue(storage.search.near, {front = fl.entity.unit_number, revision = zone.revision})
    fl.searching = true
  end
  return false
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
  if job.dist and (d > job.dist or (d == job.dist and job.best.valid
    and (entity.unit_number or math.huge) >= job.best.unit_number)) then return end
  if sectors.eligible(squad.zone, squad.leader.force, entity, tick, hostile) then
    job.best, job.dist = entity, d
  end
end

-- 同一前线的防守小队共享一秒的来袭单位列表。已锁定的移动目标不再重复分派。
function targeting.intercept(squad, tick, hostile)
  local zone, leader = squad.zone, squad.leader
  if zone.mode ~= 1 then return end
  if tick >= (zone.watch_at or 0) then
    local enemies = {}
    for _, other in pairs(game.forces) do
      if hostile(leader.force, other) then enemies[#enemies + 1] = other end
    end
    zone.intruders = #enemies > 0 and leader.surface.find_entities_filtered{
      type = {"unit", "spider-unit"}, force = enemies, position = zone.center, radius = RADIUS, limit = LOCAL_LIMIT,
    } or {}
    zone.watch_at = tick + 60
  end
  if #zone.intruders == 0 then return end
  local job = {pos = leader.position}
  for _, entity in ipairs(zone.intruders) do consider(job, entity, squad, tick, hostile) end
  return job.best
end

local function nearby(job, squad, tick, hostile)
  local leader, zone = squad.leader, squad.zone
  local assault = sectors.assault(zone)
  job.pos = assault and zone.center or leader.position
  if not assault and zone.alert and tick <= zone.alert_until then
    consider(job, zone.alert, squad, tick, hostile)
    if job.best then return true end
  end
  job.best = targeting.intercept(squad, tick, hostile)
  if job.best then return true end
  if sectors.radii[zone.mode] ~= 0 then return false end
  local candidates = leader.surface.find_entities_filtered{
    type = "unit-spawner", position = job.pos, radius = RADIUS, limit = LOCAL_LIMIT,
  }
  for _, entity in ipairs(candidates) do consider(job, entity, squad, tick, hostile) end
  return #candidates < LOCAL_LIMIT and job.dist and job.dist <= RADIUS * RADIUS
end

local function search(job, squad, tick, budget, hostile)
  -- 新建虫巢会使正在分帧构建的旧索引失效，丢弃旧候选一并重查。
  if job.map and sectors.assault(squad.zone)
    and job.map ~= storage.search.maps[squad.leader.surface.index] then
    job.map, job.cursor, job.best, job.dist = nil, nil, nil, nil
  end
  if not job.map then
    local surface, zone = squad.leader.surface, squad.zone
    local sid, r = surface.index, sectors.radii[zone.mode]
    local map = zone.map
    if r == 0 then map = storage.search.maps[sid] end
    if not map or (not map.pending and tick >= map.expires) then
      local query = {type = "unit-spawner"}
      if r > 0 then query.position, query.radius = zone.center, r end
      map = {root = {x = -1048576, y = -1048576, size = 2097152},
        pending = surface.find_entities_filtered(query), cursor = 1, expires = tick + SNAPSHOT_TICKS}
      if r == 0 then storage.search.maps[sid] = map else zone.map = map end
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
    if job.dist and lower_bound(node, job.pos) > job.dist then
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
          if not job.dist or d <= job.dist then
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
  local zone = squad.zone
  -- 全地表确实无巢才扫尾。只缓存一轮查询结果，锁定和战斗均由各队独立处理。
  if not target and sectors.assault(zone) then
    local leader = squad.leader
    local job = {pos = zone.center}
    local index = storage.search.maps[leader.surface.index]
    if not index.sweep or tick >= index.sweep.expires then
      index.sweep = {expires = tick+60, list = leader.surface.find_entities_filtered{
        type = {"unit","spider-unit","turret"}}}
    end
    for _, e in ipairs(index.sweep.list) do consider(job,e,squad,tick,hostile) end
    target = job.best
  end
  local ok = sectors.accept(zone, squad.leader.force, target, tick, hostile)
  if ok then
    zone.quiet = nil
  elseif not target then
    -- 同一战区首队已经确认无目标，其余小队共享结论。正在执行的命令不受影响。
    zone.quiet = tick + 300
  end
  if squad.front then
    squad.front.searching, squad.front.contact = nil, ok and target or nil
  else
    squad.searching, squad.sleeping = nil, not ok
    if ok then
      order(squad, target, tick)
    else
      squad.retry_at = target and tick + 15 or tick
    end
  end
end

local function process(q, local_search, tick, hostile, order)
  local budget = WORK
  for _ = 1, MAX_ORDERS do
    if q.first > q.last or budget <= 0 then break end
    local job = q[q.first]
    local squad = storage.squads[job.key]
    if job.front then
      local fl = storage.frontlines[job.front]
      if fl then squad = {front = fl, leader = fl.entity, zone = fl.zone, searching = fl.searching} end
    end
    local leader = squad and squad.leader
    if leader and leader.valid and squad.searching and job.revision == squad.zone.revision then
      if tick < (squad.zone.quiet or 0) then
        if squad.front then squad.front.searching = nil
        else squad.searching, squad.sleeping = nil, true end
      elseif local_search then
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
    elseif squad and job.revision == squad.zone.revision then
      local owner = squad.front or squad
      owner.searching = nil
    end
    q[q.first], q.first = nil, q.first + 1
  end
  if q.first > q.last then q.first, q.last = 1, 0 end
end

function targeting.run(tick, hostile, order)
  local state = storage.search
  if tick % 300 == 0 then
    for id, map in pairs(state.maps) do
      if not map.pending and tick >= map.expires then state.maps[id] = nil end
    end
  end
  -- 远端建索引时，近处已接敌的小队也能立即得到命令。
  if state.near.first <= state.near.last then process(state.near, true, tick, hostile, order) end
  if state.far.first <= state.far.last then process(state.far, false, tick, hostile, order) end
end

return targeting
