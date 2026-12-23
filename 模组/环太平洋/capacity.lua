-- 容量按实际部署的实体计数，包含旧版调试单位，独立于战报。
local capacity = {levels = {30, 60, 120, 240, 480, 600}}

function capacity.limit(force)
  local setting = settings and settings.global["pacific-rim-capacity"]
  if setting and setting.value >= 0 then return setting.value end
  local tech = force.technologies
  for i = 1, #capacity.levels - 1 do
    local node = tech["pacific-rim-command-" .. i]
    if not (node and node.researched) then return capacity.levels[i] end
  end
  return capacity.levels[#capacity.levels]
end

function capacity.used(force)
  return storage.strength[force.index] or 0
end

function capacity.fits(force, n)
  local limit = capacity.limit(force)
  return limit == 0 or capacity.used(force) + n <= limit
end

function capacity.release(robot)
  local id = robot.enlisted
  if not id then return end
  storage.strength[id] = math.max(0, (storage.strength[id] or 0) - 1)
  robot.enlisted = nil
end

function capacity.enlist(robot)
  local force = robot.entity.force
  if robot.enlisted == force.index then return end
  capacity.release(robot)
  robot.enlisted = force.index
  storage.strength[force.index] = capacity.used(force) + 1
end

function capacity.merge(event)
  local src, dest = event.source.index, event.destination.index
  storage.strength[dest] = (storage.strength[dest] or 0) + (storage.strength[src] or 0)
  storage.strength[src] = nil
  for _, robot in pairs(storage.robots) do
    if robot.enlisted == src then robot.enlisted = dest end
  end
end
return capacity
