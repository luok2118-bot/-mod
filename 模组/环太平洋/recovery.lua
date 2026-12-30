-- 只在初始化和配置变更时核对地图。实体编号是唯一身份，恢复过程不制造、回收或替换机甲。
local upgrades = require("upgrades")
local sectors = require("sectors")
local damage = require("damage")
local lighting = require("lighting")
local recovery = {names = {}, models = {}}
for _, kind in ipairs({"gpt", "claude", "deepseek"}) do
  for w = 0, #upgrades.branches[1] do
    for c = 0, #upgrades.branches[2] do
      local name = upgrades.name(kind, w, c)
      recovery.names[#recovery.names + 1] = name
      recovery.names[#recovery.names + 1] = name.."-air"
      recovery.models[name], recovery.models[name.."-air"] = kind, kind
    end
  end
end

function recovery.scan(surface)
  for _, entity in pairs(surface.find_entities_filtered{name = recovery.names}) do
    if entity.valid and recovery.models[entity.name] and entity.unit_number then
      local id = entity.unit_number
      local robot = storage.robots[id] or {}
      robot.entity = entity
      storage.robots[id] = robot
    end
  end
end

-- 0.6.1 及以前用原生单位组。只解散纯机甲组，保留成员和其他模组的混合编组。
local function unlink(group, seen)
  if not (group and group.valid and group.is_unit_group) or seen[group] then return end
  seen[group] = true
  for _, member in pairs(group.members) do
    if not (member.valid and recovery.models[member.name]) then return end
  end
  group.destroy()
end

local function same_side(a, b)
  return a.force == b.force and a.surface == b.surface
end

local function saved_zone(zone, entity, homes)
  if not zone or zone.surface ~= entity.surface.index or not zone.center or not sectors.radii[zone.mode] then return end
  local fl = homes[zone]
  if not fl or same_side(fl.entity, entity) then return zone end
end

-- 有原战区时保留它，前线已拆也一样。没有来源时借用同阵营同地表最近的前线策略，
-- 但不把这台机甲的战绩硬记到该前线。没有前线则共享旧版全面进攻与待命信号。
local function fallback(entity, detached)
  local nearest, best, best_id
  local p = entity.position
  for id, fl in pairs(storage.frontlines) do
    local front = fl.entity
    if front.valid and same_side(front, entity) then
      local pos = front.position
      local d = (pos.x - p.x)^2 + (pos.y - p.y)^2
      if not best or d < best or (d == best and id < best_id) then
        nearest, best, best_id = fl.zone, d, id
      end
    end
  end
  if nearest then return nearest end
  local id = entity.force.index .. "/" .. entity.surface.index
  detached[id] = detached[id] or sectors.new(entity, #sectors.radii)
  return detached[id]
end

local function origin(robot, homes)
  local fl = homes[robot.report] or storage.frontlines[robot.frontline]
  if fl and fl.entity.valid and same_side(fl.entity, robot.entity) then return fl end
end

local function roster(robots, squads)
  local owners, seen = {}, {}
  for id, robot in pairs(robots) do
    damage.clear(robot)
    lighting.clear(robot)
    local e = robot.entity
    if e and e.valid and e.unit_number == id and recovery.models[e.name] then
      robot.type = recovery.models[e.name]
      if e.commandable then unlink(e.commandable.parent_group, seen) end
    else
      robots[id] = nil
    end
  end
  -- 双向核对。优先保留机甲与名单一致的记录，重复登记者也只进一队。
  for key, squad in pairs(squads) do
    unlink(squad.group, seen)
    for id in pairs(squad.members or {}) do
      local robot = robots[id]
      if robot and (not owners[id] or robot.squad_key == key) then owners[id] = key end
    end
    squad.members = {}
  end
  for id, robot in pairs(robots) do
    local key = owners[id] or (squads[robot.squad_key] and robot.squad_key) or (squads[id] and id)
    if key then squads[key].members[id] = true end
  end
end

function recovery.reconcile(homes)
  local robots, squads = storage.robots, storage.squads
  local detached, assigned, pools = {}, {}, {}
  roster(robots, squads)
  for key, squad in pairs(squads) do
    local lead = robots[next(squad.members)]
    if not lead then
      squads[key] = nil
    else
      local e = lead.entity
      local fl = homes[squad.blacklist] or homes[squad.report] or homes[squad.zone]
      if fl and not same_side(fl.entity, e) then fl = nil end
      local zone = saved_zone(squad.zone, e, homes)
      local report = squad.report
      for id in pairs(squad.members) do
        local robot = robots[id]
        if same_side(e, robot.entity) then
          fl = fl or origin(robot, homes)
          zone = zone or saved_zone(robot.zone, e, homes)
          report = report or robot.report
          assigned[id] = key
        else
          squad.members[id] = nil
        end
      end
      if not fl and not zone then squad.borrowed = true end
      squad.zone = fl and fl.zone or zone or fallback(e, detached)
      -- 旧存档只在成员上保存了战报。来源可核实时，补回丢失的双向关联。
      if not squad.borrowed then squad.report = report or (fl and fl.report) end
    end
  end

  -- 整队记录丢失时，优先用原队号重建。连队号也丢失才按附近位置组成十台以内的临时队。
  for id, robot in pairs(robots) do
    if not assigned[id] then
      local e = robot.entity
      local fl = origin(robot, homes)
      local original = fl and fl.zone or saved_zone(robot.zone, e, homes)
      local zone = original or fallback(e, detached)
      local borrowed = not original or robot.borrowed
      local p = e.position
      local tag = robot.squad_key and ("队/" .. robot.squad_key)
        or ("区/" .. math.floor((p.x + 16) / 32) .. "/" .. math.floor((p.y + 16) / 32))
      tag = e.force.index .. "/" .. e.surface.index .. (borrowed and "/托管/" or "/原队/") .. tag
      pools[zone] = pools[zone] or {}
      local pool = pools[zone][tag]
      if not pool or (not robot.squad_key and pool.count >= 10) then
        -- 原队号可能已由另一支幸存队使用。新建的队伍用成员自身编号。
        local key = id
        if squads[key] then
          key = -id
          while squads[key] do key = key - 1 end
        end
        pool = {key = key, count = 0}
        pools[zone][tag] = pool
        squads[key] = {members = {}, zone = zone, target = robot.target_spawner,
          report = robot.report or (fl and fl.report), borrowed = borrowed}
      end
      squads[pool.key].members[id] = true
      assigned[id], pool.count = pool.key, pool.count + 1
    end
    local key = assigned[id]
    local squad = squads[key]
    robot.zone, robot.squad_key, robot.state = squad.zone, key, "in_squad"
    robot.borrowed = squad.borrowed
    robot.report = robot.report or squad.report
    robot.group, robot.frontline, robot.idle_mode, robot.target_spawner = nil, nil, nil, nil
  end
end

return recovery
