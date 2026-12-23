-- 每台机甲沿自己的可通行路线前进。上层只分配目标，不让原生单位组来回召集成员。
local bay = require("bay")
local balance = require("prototypes.balance")
local upgrades = require("upgrades")
local mobility = {}
local flags = {
  prefer_straight_paths = true, cache = false,
  allow_destroy_friendly_entities = false, allow_paths_through_own_entities = false,
}
local function distance(a, b)
  return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2)
end

local function command(robot, order)
  order.distraction = defines.distraction.none
  robot.entity.commandable.set_command(order)
end

local function cancel(robot)
  local nav = robot.nav
  if nav and nav.request and storage.paths[nav.request] == robot.entity.unit_number then
    storage.paths[nav.request] = nil
  end
  robot.nav = nil
  storage.moving[robot.entity.unit_number] = nil
end

function mobility.stop(robot, reset)
  local unit = robot.entity
  if reset then
    -- 旧档里的 speed 可能仍是上一版的数值，按实体原有底盘等级恢复。
    local level = tonumber(unit.name:match("%-c(%d+)$")) or 0
    robot.cruise = upgrades.stats(robot.type, balance[robot.type], 0, level).speed
    robot.phase = 0
  end
  if not reset and not robot.nav then return end
  cancel(robot)
  robot.last_pos, robot.braced, robot.release_at, robot.throttle = nil, nil, nil, nil
  unit.speed = robot.cruise
  command(robot, {type = defines.command.stop})
end

function mobility.remove(key, robot)
  storage.moving[key] = nil
  if robot.nav and robot.nav.request then storage.paths[robot.nav.request] = nil end
end

-- 引擎丢掉命令时，脚本里的 nav 仍可能显示正在攻击。让正常编队或遭遇战逻辑补发，
-- 不直接命令全队冲锋。等待编队、待命和正常寻路退避均不受影响。
function mobility.audit(robot, tick)
  local nav = robot.nav
  if not nav or nav.retry or nav.failed or tick < (robot.check_at or 0) then return end
  robot.check_at = tick + 120
  local e = robot.entity
  if nav.request then
    if storage.paths[nav.request] == e.unit_number and tick - nav.progress < 600 then return end
  elseif nav.goal or nav.attack then
    local ai = e.commandable
    if ai.has_command ~= false then
      local cmd = ai.command
      if not cmd or (cmd.type ~= defines.command.stop and cmd.type ~= defines.command.wander) then return end
    end
  else
    return
  end
  cancel(robot)
end

-- 行走帧由引擎按距离推进。限速曲线用同样的里程，受阻时不会原地计步。
-- 接触点速度最低，两侧的导数都为零。避免上一帧还在推进，下一帧突然刹停。
local function drive(phase)
  local x = phase / bay.step
  local u = math.min(1, x / 0.39, (1 - x) / 0.36)
  return 0.39 + 0.61 * u*u * (3 - 2*u)
end
function mobility.step(tick)
  for key in pairs(storage.moving) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid and robot.nav then
      local unit, nav = robot.entity, robot.nav
      local pos = unit.position
      local d = distance(pos, robot.last_pos)
      if d < 0.5 then robot.phase = (robot.phase + d) % bay.step end
      robot.last_pos = pos
      local speed = robot.cruise * drive(robot.phase)
      local aiming = nav.attack and nav.target.valid
        and distance(pos, nav.target.position) <= balance[robot.type].range + 0.5
      if aiming then robot.release_at = tick + (robot.type == "deepseek" and 36 or 15) end
      -- 开火立即制动。离开射程后短暂保持，随后液压驱动逐渐恢复，防止在射程边缘抽动。
      robot.braced = tick < (robot.release_at or 0)
      local cap = robot.braced and (robot.type == "deepseek" and 0.14 or 0.22) or 1
      robot.throttle = math.min(cap, (robot.throttle or 0.30) + 0.045)
      unit.speed = math.max(0.006, speed * math.min(robot.throttle, nav.pace))
    else
      storage.moving[key] = nil
    end
  end
end

local function move(robot, nav, pos, radius, tick)
  nav.goal, nav.best, nav.progress = pos, distance(robot.entity.position, pos), tick
  nav.failed, nav.attack = nil, nil
  command(robot, {type = defines.command.go_to_location, destination = pos,
    radius = radius, pathfind_flags = flags})
end

-- 原生路线失败或长期原地踏步时，用实际脚底碰撞框重新查路。排队期间停步，不随机游荡。
local function reroute(robot, nav, tick)
  local unit = robot.entity
  nav.waypoints, nav.failed, nav.attack, nav.retry = nil, nil, nil, nil
  command(robot, {type = defines.command.stop})
  nav.request = unit.surface.request_path{
    bounding_box = unit.prototype.collision_box, collision_mask = unit.prototype.collision_mask,
    start = unit.position, goal = nav.target.position, radius = nav.radius,
    force = unit.force, can_open_gates = true, entity_to_ignore = unit,
    path_resolution_modifier = 1, pathfind_flags = flags,
  }
  storage.paths[nav.request] = unit.unit_number
  nav.progress = tick
end

function mobility.finished(event)
  local key = storage.paths[event.id]
  if not key then return end
  storage.paths[event.id] = nil
  local robot = storage.robots[key]
  local nav = robot and robot.nav
  if not nav or nav.request ~= event.id then return end
  nav.request = nil
  if not robot.entity.valid or not nav.target.valid then return end
  local path = event.path
  if not path or #path == 0 then
    nav.retry = event.tick + (event.try_again_later and 30 or 180)
    return
  end
  local points = {}
  for i, point in ipairs(path) do
    if point.needs_destroy_to_reach then
      nav.retry = event.tick + 180
      return
    end
    -- 保留转角，合并一直线上的节点。不要将厂房两侧的折线路径拉直。
    local a, b, c = path[i-1], point.position, path[i+1]
    local keep = not a or not c
    if a and c then
      local dx, dy = b.x - a.position.x, b.y - a.position.y
      local ex, ey = c.position.x - b.x, c.position.y - b.y
      keep = math.abs(dx*ey - dy*ex) > 0.001 or dx*ex + dy*ey <= 0
    end
    if keep then points[#points+1] = b end
  end
  nav.waypoints, nav.cursor, nav.goal = points, 1, nil
end

function mobility.failed(event)
  if event.was_distracted or event.result ~= defines.behavior_result.fail then return end
  local robot = storage.robots[event.unit_number]
  local nav = robot and robot.nav
  if nav and not nav.request and not nav.retry then nav.failed = true end
end

-- 编队路点会移动，保留战略目标以便随时切入交战。路点小幅漂移不重发命令。
function mobility.follow(robot, target, point, tick, pace)
  local unit, nav = robot.entity, robot.nav
  if tick < (robot.bypass_until or 0) then return false end
  if not nav or nav.target ~= target or not nav.station then
    cancel(robot)
    nav = {target = target, station = true, last = unit.position, advanced = tick}
    robot.nav, robot.last_pos = nav, unit.position
    storage.moving[unit.unit_number] = true
  end
  local p = unit.position
  nav.pace = pace
  if distance(p,nav.last) > .4 then nav.last, nav.advanced = p, tick end
  if nav.failed or tick-nav.advanced >= 150 then
    robot.bypass_until = tick+180
    return false
  end
  if not nav.goal or distance(nav.goal,point) >= 2.4 or
    (distance(p,nav.goal) < 1.25 and distance(nav.goal,point) > .6) then
    move(robot,nav,point,.5,tick)
  end
  return true
end

-- 同一目标只在进入火力范围、转过路口或受阻时才换指令。返回值表示已走到新的路点。
function mobility.pursue(robot, target, tick, pace)
  local unit, nav = robot.entity, robot.nav
  local range = balance[robot.type].range
  local pos, goal = unit.position, target.position
  local d = distance(pos, goal)
  if not nav or nav.station or nav.target ~= target then
    cancel(robot)
    nav = {target = target, radius = math.max(3, range - 1), progress = tick}
    robot.nav, robot.last_pos = nav, pos
    storage.moving[unit.unit_number] = true
  end
  nav.pace = pace or 1
  -- 在射程边缘提前交接给原生武器。小幅拉开时保持攻击命令，不来回切换寻路。
  local close = d <= range
  if close and not nav.attack then nav.retry, nav.failed = nil, nil end
  if close or (not (nav.request or nav.waypoints or nav.retry) and d <= nav.radius + 2)
    or (nav.attack and d <= nav.radius + 5) then
    if not nav.attack and not nav.failed and not nav.retry then
      if nav.request then storage.paths[nav.request], nav.request = nil, nil end
      nav.attack, nav.waypoints, nav.progress, nav.best = true, nil, tick, d
      command(robot, {type = defines.command.attack, target = target})
    end
    if nav.attack then
      if d < nav.best - 0.25 or d <= range + 0.5 then nav.best, nav.progress = d, tick end
      if not nav.failed and tick - nav.progress < 180 then return end
      reroute(robot, nav, tick)
      return
    end
  end
  if nav.request then return end
  if nav.retry then
    if tick >= nav.retry then reroute(robot, nav, tick) end
    return
  end
  if nav.failed then reroute(robot, nav, tick) return end
  if nav.waypoints then
    local points, i = nav.waypoints, nav.cursor
    while points[i] and distance(pos, points[i]) <= 0.85 do i = i + 1 end
    nav.cursor = i
    if not points[i] then
      nav.waypoints, nav.goal = nil, nil
    elseif points[i] ~= nav.goal then
      local reached = nav.goal ~= nil
      move(robot, nav, points[i], 0.45, tick)
      return reached
    end
  end
  if not nav.goal or nav.attack or (not nav.waypoints and distance(goal, nav.goal) > 5) then
    move(robot, nav, goal, nav.radius, tick)
  else
    local left = distance(pos, nav.goal)
    if left < nav.best - 0.4 then
      nav.best, nav.progress = left, tick
      return nav.waypoints ~= nil
    end
    if tick - nav.progress >= 180 then reroute(robot, nav, tick) end
  end
end

return mobility
