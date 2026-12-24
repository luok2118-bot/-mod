-- 每台机甲沿自己的可通行路线前进。上层只分配目标，不让原生单位组来回召集成员。
local bay = require("bay")
local balance = require("prototypes.balance")
local upgrades = require("upgrades")
local navigation = require("navigation")
local mobility = {}
local flags = {
  prefer_straight_paths = false, cache = false,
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
      if aiming then
        robot.combat_until = tick + 300
        robot.release_at = tick + (robot.type == "deepseek" and 36 or 15)
      end
      -- 开火立即制动。离开射程后短暂保持，随后液压驱动逐渐恢复，防止在射程边缘抽动。
      robot.braced = tick < (robot.release_at or 0)
      local cap = robot.braced and (robot.type == "deepseek" and 0.14 or 0.22) or 1
      robot.throttle = math.min(cap, (robot.throttle or 0.30) + 0.045)
      if not (nav.attack or robot.engaged or robot.braced) and tick >= (robot.combat_until or 0) then
        speed=speed*(1+(robot.boost or 0))
      end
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

local function route(nav, points, local_route)
  nav.waypoints, nav.cursor, nav.goal = points, 1, nil
  nav.local_route, nav.retry, nav.failed, nav.attack = local_route, nil, nil, nil
  nav.partial = nil
  nav.destination = nav.target.position
end

-- 保留最近几个失败点。半格 A* 只用于脱离堵区，全程寻路交回原生寻路器。
local function escape(robot, nav, tick)
  local e = robot.entity
  nav.attempt = (nav.attempt or 0) + 1
  if not e.surface.find_tiles_filtered then return false end
  local points = navigation.plan(e, nav.target.position, nav.radius, nav.attempt, nav.avoid)
  if not points then return false end
  route(nav, points, true)
  nav.progress = tick
  return true
end

local function reroute(robot, nav, tick)
  local unit = robot.entity
  local p = unit.position
  if tick >= (nav.forget or 0) then
    nav.avoid, nav.attempt, nav.forget = {}, 0, tick+1200
  end
  if nav.goal then
    if #nav.avoid >= 4 then table.remove(nav.avoid, 1) end
    local d = math.max(.01, distance(p,nav.goal))
    -- 距离远时记录卡住的行进方向，不能给最终目标本身加上惩罚。
    local f = math.min(1, 2/d)
    nav.avoid[#nav.avoid+1] = {x=p.x+(nav.goal.x-p.x)*f, y=p.y+(nav.goal.y-p.y)*f}
  end
  local repeated = nav.anchor and distance(p,nav.anchor)<5
  nav.anchor = p
  nav.waypoints, nav.failed, nav.attack, nav.retry = nil, nil, nil, nil
  nav.goal, nav.progress = nil, tick
  command(robot, {type = defines.command.stop})
  if repeated and not nav.busy and escape(robot,nav,tick) then return end
  nav.busy = nil
  nav.request = unit.surface.request_path{
    bounding_box = unit.prototype.collision_box, collision_mask = unit.prototype.collision_mask,
    start = p, goal = nav.target.position, radius = nav.radius,
    force = unit.force, can_open_gates = true, entity_to_ignore = unit,
    path_resolution_modifier = 1, pathfind_flags = flags,
  }
  storage.paths[nav.request] = unit.unit_number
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
  if event.try_again_later then
    nav.busy, nav.retry = true, event.tick + 30
    return
  end
  local path = event.path or {}
  local points, blocked = {}, false
  for i, point in ipairs(path) do
    if point.needs_destroy_to_reach then
      blocked = true
      break
    end
    local a, b, c = path[i-1], point.position, path[i+1]
    local keep = not a or not c or c.needs_destroy_to_reach
    if a and c and not keep then
      local dx, dy = b.x - a.position.x, b.y - a.position.y
      local ex, ey = c.position.x - b.x, c.position.y - b.y
      keep = math.abs(dx*ey - dy*ex) > 0.001 or dx*ex + dy*ey <= 0
    end
    if keep then points[#points+1] = b end
  end
  -- 路线后半段若需要拆障，走到障碍之前再绕行，不放弃整条已验证的前缀。
  if #points > 0 and (not blocked or distance(robot.entity.position, points[#points]) > 3) then
    route(nav, points, false)
    nav.partial = blocked
  elseif not escape(robot, nav, event.tick) then
    nav.retry = event.tick + 120
  end
end

function mobility.failed(event)
  if event.was_distracted or event.result ~= defines.behavior_result.fail then return end
  local robot = storage.robots[event.unit_number]
  local nav = robot and robot.nav
  if nav and not nav.request and not nav.retry then nav.failed = true end
end

-- 单机脱困的局部路点与正常寻路共用执行器，战斗仍可随时接管。
function mobility.breakaway(robot,target,points,tick)
  cancel(robot)
  if not points then return end
  local unit = robot.entity
  local nav = {target=target, radius=math.max(3,balance[robot.type].range-1), pace=1, progress=tick}
  robot.nav,robot.last_pos=nav,unit.position
  storage.moving[unit.unit_number]=true
  route(nav,points,true)
end

-- 编队路点会移动，保留战略目标以便随时切入交战。路点小幅漂移不重发命令。
function mobility.follow(robot, target, point, tick, pace, tactical)
  local unit, nav = robot.entity, robot.nav
  if not tactical and tick < (robot.bypass_until or 0) then return false end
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
    if not tactical then
      robot.bypass_until = tick+180
      return false
    end
    -- 作战中不能起飞。与前线失散或正在返回后排的护卫只朝队友绕行，不追出战圈。
    if tick < (robot.cover_retry or 0) or not unit.surface.find_tiles_filtered then return false end
    robot.cover_retry = tick+90
    local points = navigation.plan(unit,point,2,2)
    if not points then return false end
    route(nav,points,true)
    nav.advanced,nav.destination=tick,point
  end
  if nav.waypoints then
    local points,i=nav.waypoints,nav.cursor
    while points[i] and distance(p,points[i])<=.36 do i=i+1 end
    nav.cursor=i
    if tactical and points[i] and distance(point,nav.destination)<6 then
      if nav.goal~=points[i] then move(robot,nav,points[i],.21,tick) end
      return true
    end
    nav.waypoints,nav.goal=nil,nil
  end
  if not nav.goal or distance(nav.goal,point) >= 2.4 or
    (distance(p,nav.goal) < 1.25 and distance(nav.goal,point) > .6) then
    move(robot,nav,point,.5,tick)
  end
  return true
end

-- 全队或子队共享一条已验证路线。每个成员独立推进自己的路点游标。
function mobility.shared(robot, target, points, tick, pace)
  if not (points and #points > 0) then return false end
  local unit, nav = robot.entity, robot.nav
  local pos = unit.position
  if not nav or nav.target ~= target or nav.station or nav.kite or nav.shared ~= points then
    cancel(robot)
    nav = {target = target, radius = math.max(3, balance[robot.type].range - 1),
      progress = tick, pace = pace or 1, shared = points}
    robot.nav, robot.last_pos = nav, pos
    storage.moving[unit.unit_number] = true
    local best, cursor = math.huge, 1
    for i = 1, #points do
      local d = distance(pos, points[i])
      if d < best then best, cursor = d, i end
    end
    nav.cursor, nav.waypoints = cursor, points
  end
  nav.pace = pace or 1
  if nav.failed or nav.retry then return false end
  local points_ = nav.waypoints
  if not points_ then return false end
  local i = nav.cursor or 1
  while points_[i] and distance(pos, points_[i]) <= .65 do i = i + 1 end
  nav.cursor = i
  if not points_[i] then
    nav.waypoints, nav.goal = nil, nil
    return false
  end
  if points_[i] ~= nav.goal then
    move(robot, nav, points_[i], .4, tick)
  end
  return true
end

-- 远程机甲在敌人贴近时短距后撤，保持射程带并避开队友占位。
function mobility.kite(robot, target, point, tick, duration)
  local unit = robot.entity
  cancel(robot)
  local nav = {target = target, radius = 1.2, pace = 1, progress = tick,
    kite_until = tick + (duration or 24), kite = true}
  robot.nav, robot.last_pos = nav, unit.position
  storage.moving[unit.unit_number] = true
  robot.release_at, robot.braced = nil, nil
  move(robot, nav, point, 1.2, tick)
end

-- 同一目标只在进入火力范围、转过路口或受阻时才换指令。
function mobility.pursue(robot, target, tick, pace)
  local unit, nav = robot.entity, robot.nav
  local range = balance[robot.type].range
  local pos, goal = unit.position, target.position
  local d = distance(pos, goal)
  if nav and nav.kite and tick < (nav.kite_until or 0) then return end
  if not nav or nav.station or nav.target ~= target or nav.kite or nav.shared then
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
  if nav.waypoints and distance(nav.destination,goal)>6 then
    nav.waypoints, nav.goal = nil, nil
  end
  if nav.waypoints then
    local points, i = nav.waypoints, nav.cursor
    while points[i] and distance(pos, points[i]) <= (nav.local_route and .36 or .65) do i = i + 1 end
    nav.cursor = i
    if not points[i] then
      nav.waypoints, nav.goal = nil, nil
      if nav.partial and escape(robot,nav,tick) then return end
    elseif points[i] ~= nav.goal then
      move(robot, nav, points[i], nav.local_route and .21 or .4, tick)
      return
    end
  end
  if not nav.goal or nav.attack or (not nav.waypoints and distance(goal, nav.goal) > 5) then
    move(robot, nav, goal, nav.radius, tick)
  else
    local left = distance(pos, nav.goal)
    if left < nav.best - 0.4 then
      nav.best, nav.progress = left, tick
      return
    end
    if tick - nav.progress >= 180 then reroute(robot, nav, tick) end
  end
end

return mobility
