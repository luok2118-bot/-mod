-- 每台机甲沿自己的可通行路线前进。上层只分配目标，不让原生单位组来回召集成员。
local bay = require("bay")
local balance = require("prototypes.balance")
local upgrades = require("upgrades")
local navigation = require("navigation")
local ground = require("ground")
local mobility = {}
local flags = {
  prefer_straight_paths = true, cache = false,
  allow_destroy_friendly_entities = false, allow_paths_through_own_entities = false,
}
local function distance(a, b)
  return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2)
end

-- 交战锁由本机所在的战斗组授予和释放。所有低优先级行为都要在改写 nav
-- 之前让行，包括异步路径、临时让路和站位。主动换敌也只用另一条攻击命令。
function mobility.locked(robot)
  local nav=robot.nav
  return nav and nav.fight and nav.target.valid
end

function mobility.release(robot)
  if robot.nav then robot.nav.fight=nil end
  robot.role,robot.intercept=nil,nil
end

-- 武器瞄准大型虫子和虫巢时，目标中心仍在射程外也可能已经接触碰撞边缘。
function mobility.range_distance(pos,target)
  local center=distance(pos,target.position)
  if center>40 then return center end
  local box=target.bounding_box
  if not box then return center end
  local a,b=box.left_top,box.right_bottom
  local x=math.max(0,a.x-pos.x,pos.x-b.x)
  local y=math.max(0,a.y-pos.y,pos.y-b.y)
  return math.sqrt(x*x+y*y)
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

local function fire(robot,nav,tick)
  nav.attack,nav.failed,nav.retry,nav.progress=true,nil,nil,tick
  nav.best=distance(robot.entity.position,nav.target.position)
  command(robot,{type=defines.command.attack,target=nav.target})
end

function mobility.engage(robot,target,tick,role)
  robot.passage=nil
  local nav,unit=robot.nav,robot.entity
  robot.role=role
  if nav and nav.target==target and nav.attack then
    nav.fight,nav.pace=true,1
    if nav.failed then fire(robot,nav,tick) end
    return
  end
  cancel(robot)
  nav={target=target,fight=true,pace=1,radius=math.max(3,balance[robot.type].range-1)}
  robot.nav,robot.last_pos=nav,unit.position
  storage.moving[unit.unit_number]=true
  fire(robot,nav,tick)
end

function mobility.stop(robot, reset)
  if not reset and mobility.locked(robot) then return end
  robot.passage=nil
  local unit = robot.entity
  if reset then
    -- 旧档里的 speed 可能仍是上一版的数值，按实体原有底盘等级恢复。
    local level = tonumber(unit.name:match("%-c(%d+)")) or 0
    robot.cruise = upgrades.stats(robot.type, balance[robot.type], 0, level).speed
    robot.phase,robot.role,robot.intercept,robot.lane = 0,nil,nil,nil
    robot.station,robot.exhausted,robot.yielded,robot.crowded,robot.wide=nil,nil,nil,nil,nil
  end
  if robot.flight and robot.flight.airborne then return end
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
  if not nav or nav.planning or nav.retry or nav.failed or tick < (robot.check_at or 0) then return end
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
  if nav.attack and nav.target.valid then
    fire(robot,nav,tick)
  else
    cancel(robot)
  end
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
      -- 交火时引擎报错只补发攻击。不能在射程内发 stop 等待一次全局寻路。
      if nav.attack and nav.target.valid and tick%5==0 then
        local ai=unit.commandable
        local current=ai.command
        if ai.has_command==false or (current and current.type~=defines.command.attack) then
          nav.failed=true
        end
      end
      if nav.failed and nav.attack and nav.target.valid and (nav.fight
        or mobility.range_distance(pos,nav.target)<=balance[robot.type].range+.5) then
        fire(robot,nav,tick)
      end
      -- 算上本机足底到中心的距离，只提前制动，实际命中仍由引擎决定。
      local aiming = nav.attack and nav.target.valid
        and mobility.range_distance(pos,nav.target) <= balance[robot.type].range + 0.625
      if aiming then
        robot.combat_until = tick + 300
        robot.release_at = tick + (robot.type == "deepseek" and 36 or 15)
      end
      -- 开火立即制动。离开射程后短暂保持，随后液压驱动逐渐恢复，防止在射程边缘抽动。
      robot.braced = tick < (robot.release_at or 0)
      local cap = robot.braced and (robot.type == "deepseek" and 0.14 or 0.22) or 1
      -- 跟队、追赶和接敌都以本机实际底盘为上限。只允许减速，不叠加赶路倍率。
      robot.throttle = math.min(cap, (robot.throttle or 0.30) + .045)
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

local function request(unit,nav,tick)
  local p=unit.position
  nav.progress=tick
  nav.request = unit.surface.request_path{
    bounding_box = unit.prototype.collision_box, collision_mask = unit.prototype.collision_mask,
    start = p, goal = nav.target.position, radius = nav.radius,
    force = unit.force, can_open_gates = true, entity_to_ignore = unit,
    path_resolution_modifier = 1, pathfind_flags = flags,
  }
  storage.paths[nav.request] = unit.unit_number
end

-- 同一批机甲集体报错时，原生请求和局部搜索分开排队。队列只调度工作量，
-- 不共享目标和结果。导航表身份变化即取消，不能让迟到的路线覆盖战斗或起飞。
local function enqueue(robot,nav,native)
  if nav.planning then return end
  local name=native and "route_requests" or "local_searches"
  local q=storage[name] or {first=1,last=0}
  storage[name]=q
  q.last=q.last+1
  q[q.last]={id=robot.entity.unit_number,nav=nav}
  nav.planning=true
end

local function next_job(name)
  local q=storage[name]
  if not q then return end
  while q.first<=q.last do
    local job=q[q.first]
    local r=storage.robots[job.id]
    local nav=job.nav
    if r and r.nav==nav and nav.planning and nav.target.valid and r.entity.valid
      and not (r.flight or r.engaged or nav.attack) then return q,job,r end
    nav.planning=nil
    q[q.first],q.first=nil,q.first+1
  end
  storage[name]=nil
end

function mobility.work(tick)
  for _=1,2 do
    local q,job,r=next_job("route_requests")
    if not q then break end
    q[q.first],q.first=nil,q.first+1
    job.nav.planning=nil
    request(r.entity,job.nav,tick)
  end
  local q,job,r=next_job("local_searches")
  if not q then return end
  local nav=job.nav
  if not job.search then
    job.goal=nav.target.position
    job.search=navigation.begin(r.entity,job.goal,nav.radius,nav.attempt,nav.avoid)
  end
  local points,status=navigation.advance(job.search,240)
  if status=="pending" then return end
  if status=="expand" then
    nav.attempt,job.search=nav.attempt+1,nil
    return
  end
  q[q.first],q.first=nil,q.first+1
  nav.planning,nav.progress=nil,tick
  if points and distance(job.goal,nav.target.position)<6 and distance(job.search.origin,r.entity.position)<3 then
    route(nav,points,true)
  else
    nav.retry=tick+45
  end
end

function mobility.detour(r,target,tick,attempt,avoid)
  if r.flight or mobility.locked(r) or r.nav and (r.nav.request or r.nav.planning or r.nav.attack) then return end
  cancel(r)
  local nav={target=target,radius=3,attempt=attempt,avoid=avoid,pace=1,progress=tick}
  r.nav,r.last_pos=nav,r.entity.position
  storage.moving[r.entity.unit_number]=true
  enqueue(r,nav,false)
  return true
end

-- 保留最近几个失败点。半格 A* 只用于脱离堵区，全程寻路交回原生寻路器。
local function escape(robot, nav, tick)
  local e = robot.entity
  nav.attempt = (nav.attempt or 0) + 1
  if not e.surface.find_tiles_filtered then return false end
  if robot.crowded then enqueue(robot,nav,false) return true end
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
  if robot.crowded then enqueue(robot,nav,true)
  else request(unit,nav,tick) end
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
  if nav and not (nav.request or nav.retry or nav.planning) then nav.failed = true end
end

-- 单机脱困的局部路点与正常寻路共用执行器，战斗仍可随时接管。
function mobility.breakaway(robot,target,points,tick)
  if mobility.locked(robot) then return end
  cancel(robot)
  if not points then return end
  local unit = robot.entity
  local nav = {target=target, radius=math.max(3,balance[robot.type].range-1), pace=1, progress=tick}
  robot.nav,robot.last_pos=nav,unit.position
  storage.moving[unit.unit_number]=true
  route(nav,points,true)
end

-- 编队路点会移动，保留战略目标以便随时切入交战。路点小幅漂移不重发命令。
function mobility.follow(robot, target, point, tick, pace, tactical, side, straight)
  if mobility.locked(robot) then return false end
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
  -- 直线路段只计算向端点取得的进展。原地转圈和来回横移不能刷新计时。
  if nav.line and nav.goal then
    local left=distance(p,nav.goal)
    if left<nav.best-.25 then nav.best,nav.advanced,nav.refocused=left,tick,nil end
  elseif distance(p,nav.last) > .4 then nav.last, nav.advanced = p, tick end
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
  -- 空地端点固定，只有选定了下一段路线才重发。队速调节无需中断原生命令。
  local switch=nav.side~=side or nav.line~=straight
  nav.side,nav.line=side,straight
  if straight then
    if switch or nav.goal~=point then
      nav.advanced,nav.refocused=tick,nil
      move(robot,nav,point,.5,tick)
    elseif not nav.refocused and tick-nav.advanced>=60 and distance(p,point)>10 then
      -- 平地一秒没有净进展时只重试一次已验证的前 8 格。保留原超时，不能以重发掩盖卡死。
      local t=8/distance(p,point)
      nav.refocused=true
      move(robot,nav,{x=p.x+(point.x-p.x)*t,y=p.y+(point.y-p.y)*t},.5,tick)
    end
  else
    local threshold=robot.wide and not side and 4.4 or 2.4
    if not nav.goal or switch or distance(nav.goal,point)>=threshold or
      (distance(p,nav.goal)<1.25 and distance(nav.goal,point)>.6) then
      move(robot,nav,point,.5,tick)
    end
  end
  return true
end

-- 全队或子队共享一条已验证路线。每个成员独立推进自己的路点游标。
function mobility.shared(robot, target, points, tick, pace)
  if mobility.locked(robot) then return false end
  if not (points and #points > 0) or robot.exhausted==points then return false end
  local unit, nav = robot.entity, robot.nav
  local pos = unit.position
  if nav and (nav.request or nav.planning or nav.attack) then return false end
  if not nav or nav.target ~= target or nav.station or nav.shared ~= points then
    cancel(robot)
    nav = {target = target, radius = math.max(3, balance[robot.type].range - 1),
      progress = tick, pace = pace or 1, shared = points}
    robot.nav, robot.last_pos = nav, pos
    storage.moving[unit.unit_number] = true
    -- 投影到线段，沿最近一段的前方出口汇入；不能把身后的旧拐点当目的地。
    local best,cursor=distance(pos,points[1]),1
    for i=2,#points do
      local a,b=points[i-1],points[i]
      local x,y=b.x-a.x,b.y-a.y
      local u=math.min(1,math.max(0,((pos.x-a.x)*x+(pos.y-a.y)*y)/math.max(.001,x*x+y*y)))
      local d=distance(pos,{x=a.x+x*u,y=a.y+y*u})
      if d<best and u>.02 then best,cursor=d,i end
    end
    -- 投影靠近折返路线另一侧时，隔墙的出口可能更近。逐段退回到本机可达的入口。
    while cursor>0 and ground.barrier(unit,points[cursor],nil,math.min(48,distance(pos,points[cursor]))) do
      cursor=cursor-1
    end
    if cursor==0 then
      robot.exhausted=points
      cancel(robot)
      return false
    end
    nav.cursor, nav.waypoints = cursor, points
  end
  nav.pace = pace or 1
  if nav.goal and distance(pos,nav.goal)<nav.best-.35 then
    nav.progress,nav.best=tick,distance(pos,nav.goal)
  end
  if nav.failed or nav.retry or tick-nav.progress>=150 then
    robot.exhausted=points
    return false
  end
  local points_ = nav.waypoints
  if not points_ then return false end
  local i = nav.cursor or 1
  while points_[i] and distance(pos, points_[i]) <= .65 do i = i + 1 end
  nav.cursor = i
  if not points_[i] then
    robot.exhausted=points
    nav.waypoints, nav.goal = nil, nil
    return false
  end
  -- 已接受的路线途中也可能临时筑墙。只修补本机游标，不修改全队共享的路点。
  local q=points_[i]
  local b=ground.barrier(unit,q,nil,math.min(48,distance(pos,q)))
  if b and not b.clear then
    local next_index
    for j=i+1,math.min(#points_,i+4) do
      local later=points_[j]
      local d=distance(pos,later)
      if d<=48 and d>.65 and not ground.barrier(unit,later,nil,d) then
        next_index=j
        break
      end
    end
    if not next_index then
      robot.exhausted=points
      cancel(robot)
      return false
    end
    nav.cursor,q=next_index,points_[next_index]
  end
  if q ~= nav.goal then move(robot,nav,q,.4,tick) end
  return true
end

-- 同一目标只在进入火力范围、转过路口或受阻时才换指令。
function mobility.pursue(robot, target, tick, pace)
  if mobility.locked(robot) then return end
  local unit, nav = robot.entity, robot.nav
  local range = balance[robot.type].range
  local pos, goal = unit.position, target.position
  local d = mobility.range_distance(pos,target)
  if not nav or nav.station or nav.target ~= target or nav.shared then
    cancel(robot)
    nav = {target = target, radius = math.max(3, range - 1), progress = tick}
    robot.nav, robot.last_pos = nav, pos
    storage.moving[unit.unit_number] = true
  end
  nav.pace = pace or 1
  -- 在射程边缘提前交接给原生武器。小幅拉开时保持攻击命令，不来回切换寻路。
  local close = d <= range
  if close and not nav.attack then nav.retry, nav.failed, nav.planning = nil, nil, nil end
  if nav.planning then return end
  if nav.attack and nav.failed and d<=range+.5 then fire(robot,nav,tick) return end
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
