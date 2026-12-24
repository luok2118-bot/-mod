-- 战区由前线设置，已出仓的小队共享同一份策略。拆除后保留最后的中心和范围。
local sectors = {radii = {128, 256, 512, 1024, 0}, default = 3}

function sectors.new(entity, mode)
  return {center = entity.position, surface = entity.surface.index, mode = mode or sectors.default,
    revision = 1, blacklist = {}}
end

function sectors.configure(zone, delta)
  zone.mode = (zone.mode - 1 + delta) % #sectors.radii + 1
  zone.revision = zone.revision + 1
  zone.map, zone.quiet, zone.alert = nil, nil, nil
  zone.watch_at, zone.intruders, zone.renew = nil, nil, nil
end

function sectors.assault(zone)
  return zone and zone.mode == 5
end

function sectors.inside(zone, pos)
  local r = sectors.radii[zone.mode]
  if r == 0 then return true end
  local x, y = pos.x - zone.center.x, pos.y - zone.center.y
  return x*x + y*y <= r*r
end

-- 同阵营最多三支小队锁定同一巢。一个移动目标只牵动一支小队。
function sectors.available(force, entity)
  local id = entity.unit_number
  if not id then return false end
  local counts = storage.commitments[force.index]
  local limit = entity.type == "unit" or entity.type == "spider-unit"
  return not counts or (counts[id] or 0) < (limit and 1 or 3)
end

function sectors.release(squad)
  local id = squad.claim
  if not id then return end
  local counts = storage.commitments[squad.owner]
  if counts and counts[id] then
    counts[id] = counts[id] - 1
    if counts[id] == 0 then counts[id] = nil end
  end
  squad.claim, squad.owner = nil, nil
end

function sectors.claim(squad, target)
  sectors.release(squad)
  -- 总攻只共享前线坐标和地形索引。其他小队不会占用或封锁本队任务。
  if sectors.assault(squad.zone) then return end
  local owner, id = squad.leader.force.index, target.unit_number
  local counts = storage.commitments[owner] or {}
  storage.commitments[owner] = counts
  counts[id] = (counts[id] or 0) + 1
  squad.owner, squad.claim = owner, id
end

function sectors.eligible(zone, force, entity, tick, hostile)
  if not (entity.unit_number and hostile(force, entity.force)) then return false end
  if sectors.assault(zone) then return true end
  if not sectors.inside(zone, entity.position) or not sectors.available(force, entity) then return false end
  return (zone.blacklist[entity.unit_number] or 0) <= tick
end

function sectors.accept(zone, force, entity, tick, hostile)
  return entity and entity.valid and sectors.eligible(zone, force, entity, tick, hostile)
end

function sectors.alarm(zone, source, tick)
  if not zone or sectors.assault(zone) or not (source and source.valid and source.unit_number) then return end
  local t = source.type
  if t ~= "unit" and t ~= "spider-unit" and t ~= "turret" and t ~= "unit-spawner" then return end
  if not sectors.inside(zone, source.position) then return end
  zone.alert, zone.alert_until, zone.quiet = source, tick + 300, nil
end
return sectors
