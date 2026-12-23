-- 以登记顺序轮转，避免同一批机甲或编号规律造成集中更新。
local cadence = {}
local PERIOD = 15

function cadence.reset()
  storage.rotation = {robots = {cursor = 0}, squads = {cursor = 0}}
  storage.launches = {first = 1, last = 0}
  storage.vision = {}
  for i = 0, PERIOD - 1 do
    storage.rotation.robots[i], storage.rotation.squads[i] = {}, {}
  end
end

function cadence.track(kind, key, state)
  local bins = storage.rotation[kind]
  state.slot = bins.cursor
  bins[state.slot][key] = true
  bins.cursor = (bins.cursor + 1) % PERIOD
end

function cadence.remove(kind, key)
  local state = storage[kind][key]
  if state and state.slot then storage.rotation[kind][state.slot][key] = nil end
  storage[kind][key] = nil
end

function cadence.due(kind, tick)
  return storage.rotation[kind][tick % PERIOD]
end

-- 按所有在线玩家的最近距离分级，使用同步的玩家位置，不读取本地缩放设置。
function cadence.observers()
  local result = {}
  for _, player in pairs(game.connected_players) do
    local id = player.surface.index
    local list = result[id] or {}
    list[#list + 1] = player.position
    result[id] = list
  end
  return result
end

function cadence.detail(observers, id, pos)
  local list = observers[id]
  if not list then return 0 end
  local tier = 0
  for _, p in ipairs(list) do
    local x, y = pos.x - p.x, pos.y - p.y
    local d = x*x + y*y
    if d <= 128*128 then return 2 end
    if d <= 256*256 then tier = 1 end
  end
  return tier
end

-- 全局每 tick 最多一座前线尝试整队出仓。准备顺序在存档里保留。
function cadence.enqueue(fl)
  if fl.queued then return end
  local q = storage.launches
  q.last = q.last + 1
  q[q.last], fl.queued = fl.entity.unit_number, true
end

function cadence.pop()
  local q = storage.launches
  if q.first > q.last then return end
  local key = q[q.first]
  q[q.first], q.first = nil, q.first + 1
  if q.first > q.last then q.first, q.last = 1, 0 end
  local fl = storage.frontlines[key]
  if fl then fl.queued = nil end
  if fl and fl.entity.valid and fl.finished and fl.batch then return fl end
end

return cadence
