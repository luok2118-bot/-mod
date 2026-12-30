local upgrades = require("upgrades")
-- 环太平洋 Mod 运行时逻辑：机甲生产、前线集结、派发进攻、视野揭开与自定义 GUI。

local records = require("records")
local recovery = require("recovery")
local panel = require("panel")
local hangar = require("hangar")
local damage = require("damage")
local lighting = require("lighting")
local FRONTLINE_NAME = "pacific-rim-frontline"

local TYPE_ORDER = {"gpt", "claude", "deepseek"}
local DEFAULT_CAPS = {gpt = 4, claude = 3, deepseek = 3}
local MIN_CAP = 0
local MAX_CAP = 50

local function unit_names(force)
  local weapon, chassis = upgrades.levels(force)
  local names = {}
  for _, kind in ipairs(TYPE_ORDER) do names[kind] = upgrades.name(kind, weapon, chassis) end
  return names
end

local CORE_NAME = "pacific-rim-deployer"
local targeting = require("targeting")
local sectors = require("sectors")
local staging = require("staging")
local cadence = require("cadence")
local wrecks = require("wrecks")
local DISPATCH_RETRY_TICKS = 120
local ATTACK_STUCK_TIMEOUT = 3600
local BLACKLIST_TICKS = 1800
local VISION_RADIUS = 24

local trace = require("trace")
local formation = require("formation")
local mobility = require("mobility")
local encounter = require("encounter")
local flight = require("flight")

local function init_storage()
  storage.traces = nil
  storage.frontlines = storage.frontlines or {}
  storage.robots = storage.robots or {}
  flight.reset()
  storage.commitments, storage.paths, storage.moving = {}, {}, {}
  storage.route_requests,storage.local_searches=nil,nil
  storage.debris = storage.debris or {}
  targeting.reset()
  cadence.reset()
  storage.squads = storage.squads or {}
  storage.open_guis = storage.open_guis or {}
  storage.views = storage.views or {}
  storage.reports = storage.reports or {}
end

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function is_hostile(force_a, force_b)
  if not force_a or not force_b or force_a == force_b then
    return false
  end
  return not force_a.get_friend(force_b) and not force_a.get_cease_fire(force_b)
end

local function register_frontline(entity)
  if not (entity and entity.valid and entity.name == FRONTLINE_NAME and entity.unit_number) then
    return
  end
  local key = entity.unit_number
  if storage.frontlines[key] then
    return
  end
  storage.frontlines[key] = {
    entity = entity, zone = sectors.new(entity),
    caps = {gpt = DEFAULT_CAPS.gpt, claude = DEFAULT_CAPS.claude, deepseek = DEFAULT_CAPS.deepseek},
    state = "gathering",
    retry_at = 0,
  }
end

local function close_frontline_gui(player_index)
  storage.views[player_index] = nil
  local frame = storage.open_guis and storage.open_guis[player_index]
  if storage.open_guis then
    storage.open_guis[player_index] = nil
  end
  if frame and frame.valid then
    frame.destroy()
  end
end

local function remove_frontline(key)
  local fl = storage.frontlines[key]
  if not fl then
    return
  end
  hangar.clear(fl)
  damage.clear(fl)
  lighting.clear(fl)
  -- 内部部署机可能已被其他脚本移除。仍能找到前线时照常退回整批机甲。
  local core = fl.core and fl.core.valid and fl.core
  local source = core or fl.entity
  if source and source.valid then
    local function drop(stack)
      source.surface.spill_item_stack{position = source.position, stack = stack, enable_looted = true}
    end
    local modules = core and core.get_module_inventory()
    if modules then
      for _, stack in pairs(modules.get_contents()) do drop(stack) end
    end
    for _, stack in ipairs(fl.batch or {}) do drop(stack) end
  end
  if core then core.destroy() end
  storage.frontlines[key] = nil
  for player_index, frame in pairs(storage.open_guis) do
    if frame and frame.valid and frame.tags and frame.tags.frontline == key then
      close_frontline_gui(player_index)
    end
  end
end

local function spawn_mech(entity, item, names)
  local unit = entity.surface.create_entity{name = names[item.kind], position = item.position,
    force = entity.force, quality = item.quality}
  if not unit then return end
  local robot = {entity = unit, type = item.kind}
  storage.robots[unit.unit_number] = robot
  cadence.track("robots", unit.unit_number, robot)
  return unit
end

local function stock_counts(inventory)
  local counts = {}
  for _, stack in pairs(inventory.get_contents()) do
    counts[stack.name] = (counts[stack.name] or 0) + stack.count
  end
  return counts
end

local function refresh_frontline_gui(player_index, stock_cache)
  local frame, view = storage.open_guis[player_index], storage.views[player_index]
  local fl = frame and frame.valid and storage.frontlines[frame.tags.frontline]
  if not (fl and fl.entity.valid and view) then
    close_frontline_gui(player_index)
    return
  end
  local counts = stock_cache and stock_cache[fl]
  if not counts then
    counts = stock_counts(fl.entity.get_inventory(defines.inventory.chest))
    if stock_cache then stock_cache[fl] = counts end
  end
  panel.refresh(view, fl, counts)
end

local function refresh_open_guis()
  if not next(storage.open_guis) then return end
  local stock_cache = {}
  for player_index in pairs(storage.open_guis) do
    refresh_frontline_gui(player_index, stock_cache)
  end
end


-- ===== 周期处理 =====

-- 以靠近队形中心的真实成员导航，避免引擎预测的集结点漂到厂房或河对岸。
local function select_leader(squad)
  local x, y, count = 0, 0, 0
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if not (robot and robot.entity.valid) then
      squad.members[key] = nil
    else
      local p = robot.entity.position
      x, y, count = x + p.x, y + p.y, count + 1
    end
  end
  if count == 0 then return end
  local center, nearest = {x = x/count, y = y/count}, math.huge
  for key in pairs(squad.members) do
    local unit = storage.robots[key].entity
    local d = distance(center, unit.position)
    if d < nearest then squad.leader, nearest = unit, d end
  end
  return squad.leader
end

local function halt(squad)
  squad.formation = nil
  encounter.reset(squad)
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if robot and robot.entity.valid then
      flight.cancel(robot)
      mobility.stop(robot)
      robot.watch = nil
    end
  end
end

local function order_attack(squad, target, tick)
  sectors.claim(squad, target)
  squad.sleeping = nil
  squad.target = target
  squad.last_health = target.health
  squad.progress_tick = tick
  local _, remaining, closest = formation.march(squad, tick)
  squad.last_dist, squad.closest = remaining, closest
end

local function form_squad(members, zone, target, tick)
  local first = next(members)
  local squad = {members = members, zone = zone, revision = zone.revision,
    blacklist = zone.blacklist, retry_at = tick}
  if not select_leader(squad) then return false end
  for key in pairs(members) do
    local robot = storage.robots[key]
    mobility.stop(robot, true)
    robot.group, robot.squad_key = nil, first
    robot.state, robot.zone = "in_squad", zone
    robot.frontline, robot.idle_mode, robot.target_spawner = nil, nil, nil
  end
  storage.squads[first] = squad
  cadence.track("squads", first, squad)
  squad.next_audit = tick + 60
  if sectors.accept(zone, squad.leader.force, target, tick, is_hostile) then
    order_attack(squad, target, tick)
  else
    targeting.request(first, squad, tick)
  end
  return squad
end

-- 每队只用领队探图。静止、待命或同一区块内移动时均不刷新。
local function chart_squad(squad)
  local leader = squad.leader
  local p, r = leader.position, VISION_RADIUS
  local x, y = math.floor(p.x / 32), math.floor(p.y / 32)
  if x == squad.chart_x and y == squad.chart_y then return end
  local force, surface = leader.force, leader.surface
  local id = force.index .. "/" .. surface.index .. "/" .. x .. "/" .. y
  if storage.vision[id] or pcall(force.chart, surface, {{p.x-r, p.y-r}, {p.x+r, p.y+r}}) then
    storage.vision[id] = true
    squad.chart_x, squad.chart_y = x, y
  end
end

local function update_squad(key, squad, tick)
  local zone = squad.zone
  if squad.revision ~= zone.revision then
    halt(squad)
    sectors.release(squad)
    squad.revision, squad.searching, squad.sleeping = zone.revision, nil, nil
    squad.retry_at, squad.target = 0, nil
  end
  if not (squad.leader and squad.leader.valid) or tick >= (squad.next_audit or 0) then
    squad.next_audit = tick + (squad.sleeping and 300 or 60)
    if not select_leader(squad) then sectors.release(squad) return false end
  end
  if squad.searching and not (squad.battle or squad.supporting) then return true end
  local leader, target = squad.leader, squad.target
  if target and not (target.valid and is_hostile(leader.force, target.force)
    and sectors.inside(zone, target.position) and (sectors.assault(zone) or squad.claim or sectors.available(leader.force, target))) then
    sectors.release(squad)
    squad.target, squad.retry_at = nil, 0
  end
  if squad.target or squad.battle or squad.supporting then
    chart_squad(squad)
    local engaged = encounter.update(squad, tick, is_hostile)
    -- 防御模式的战略目标也可能是移动单位，不能让它从追击边界外重新牵走全队。
    if not sectors.assault(zone) and squad.target and squad.ignored and (squad.ignored[target.unit_number] or 0) > tick then
      squad.blacklist[target.unit_number] = squad.ignored[target.unit_number]
      sectors.release(squad)
      squad.target, squad.retry_at = nil, 0
    end
    if engaged or squad.searching then return true end
  end
  if squad.target then
    local near, remaining, closest = formation.march(squad, tick)
    if target~=squad.target or not target.valid then return true end
    if sectors.assault(zone) then
      for id in pairs(squad.members) do
        local r=storage.robots[id]
        if r and r.stranded and r.entity.valid then
          r.stranded=nil
          if r.solo and not (r.engaged or r.flight or r.braced) then r.entity.die() end
        end
      end
    end
    if not next(squad.members) then return false end
    if not near and zone.mode == 1 and target.type == "unit-spawner" and tick >= (squad.intercept_at or 0) then
      squad.intercept_at = tick + 60
      local urgent = targeting.intercept(squad, tick, is_hostile)
      if urgent then order_attack(squad, urgent, tick) return true end
    end
    if not squad.last_dist or remaining < squad.last_dist - 0.5 then
      squad.progress_tick, squad.last_dist = tick, remaining
    end
    if not squad.closest or closest < squad.closest - 1 then
      squad.progress_tick, squad.closest = tick, closest
    end
    if not squad.last_health or target.health < squad.last_health then squad.progress_tick = tick end
    squad.last_health = target.health
    if tick - squad.progress_tick < ATTACK_STUCK_TIMEOUT then return true end
    if sectors.assault(zone) then
      -- 长期无进展只重算队形。每台机甲保留自己的脱困进度和已提交的航段。
      squad.formation, squad.progress_tick = nil, tick
      return true
    end
    squad.blacklist[target.unit_number] = tick + BLACKLIST_TICKS
  elseif not target and tick < squad.retry_at then
    return true
  end
  if target then
    if sectors.assault(zone) or squad.battle or squad.supporting then
      -- 主力拆巢不应把后方成员的脱困计时和独立突击资格一起清零。
      squad.formation=nil
      for id in pairs(squad.members) do
        local r = storage.robots[id]
        if r and r.entity.valid and not r.engaged then
          flight.cancel(r)
          mobility.stop(r)
          r.crossing,r.clearing=nil,nil
          if r.watch then r.watch.obstructed=nil end
        end
      end
    else
      halt(squad)
    end
  end
  sectors.release(squad)
  squad.target = nil
  if tick < (zone.quiet or 0) then
    squad.sleeping = true
    return true
  end
  targeting.request(key, squad, tick)
  return true
end

local function start_batch(fl, core, tick)
  local size = fl.caps.gpt + fl.caps.claude + fl.caps.deepseek
  if size == 0 then
    fl.state = "disabled"
    return
  end
  local inventory = fl.entity.get_inventory(defines.inventory.chest)
  local counts = stock_counts(inventory)
  for _, kind in ipairs(TYPE_ORDER) do
    if (counts["pacific-rim-" .. kind] or 0) < fl.caps[kind] then
      fl.state = "gathering"
      return
    end
  end
  if sectors.assault(fl.zone) and not targeting.ready(fl, tick, is_hostile) then
    fl.state = "standby"
    return
  end
  local batch = {}
  for _, kind in ipairs(TYPE_ORDER) do
    local remaining = fl.caps[kind]
    for slot = 1, #inventory do
      if remaining == 0 then break end
      local stack = inventory[slot]
      if stack.valid_for_read and stack.name == "pacific-rim-" .. kind then
        local count = math.min(stack.count, remaining)
        batch[#batch + 1] = {name = stack.name, quality = stack.quality.name, count = count}
        stack.count = stack.count - count
        remaining = remaining - count
      end
    end
  end
  fl.batch, fl.contact = batch, nil
  fl.lock_played = nil
  fl.state = "deploying"
  fl.previous_count = core.products_finished
  core.crafting_progress = 0
  core.disabled_by_script = false
end

local function deploy(fl, tick)
  local members = {}
  local entity = fl.entity
  local names = unit_names(entity.force)
  local function rollback()
    for key in pairs(members) do
      damage.clear(storage.robots[key])
      lighting.clear(storage.robots[key])
      storage.robots[key].entity.destroy()
      cadence.remove("robots", key)
    end
  end
  local plan = staging.plan(entity, fl.batch, hangar.lanes(fl.batch), names, fl.slot_phase,
    sectors.assault(fl.zone), fl.contact)
  if not plan then
    fl.slot_phase = (fl.slot_phase or 0) + 1
    return false
  end
  for _, item in ipairs(plan) do
    local unit = spawn_mech(entity, item, names)
    if not unit then
      rollback()
      return false
    end
    members[unit.unit_number] = true
  end
  local squad = form_squad(members, fl.zone, fl.contact, tick)
  if squad then
    for key in pairs(members) do
      records.deploy(storage.robots[key], fl)
    end
    squad.report = fl.report
    fl.contact = nil
    return true
  end
  rollback()
  return false
end

local function ensure_core(fl)
  if fl.core and fl.core.valid then return fl.core end
  local entity = fl.entity
  local core = entity.surface.create_entity{name = CORE_NAME, position = entity.position,
    force = entity.force, quality = entity.quality}
  if core then
    core.destructible = false
    core.disabled_by_script = fl.batch == nil or fl.finished == true
    fl.previous_count = core.products_finished
    fl.core = core
  end
  return core
end

-- 出仓排队期间目标可能被消灭或已分派给其他小队。
local function ready(fl, tick)
  if not targeting.ready(fl, tick, is_hostile) then
    fl.state = "standby"
    return false
  end
  return true
end

local function advance_frontline(fl, tick)
  local core = ensure_core(fl)
  if not core then return end
  if not fl.batch then
    start_batch(fl, core, tick)
    return
  end
  if not fl.finished then
    if core.products_finished == fl.previous_count then return end
    core.disabled_by_script = true
    core.crafting_progress = 0
    hangar.finish(fl)
    fl.finished = true
  end
  if tick >= fl.retry_at and ready(fl, tick) then cadence.enqueue(fl) end
end

local function launch(tick)
  local fl = cadence.pop()
  if not fl then return end
  if not ready(fl, tick) then
    hangar.update(fl)
    lighting.frontline(fl, tick)
    return
  end
  if deploy(fl, tick) then
    fl.retry_delay, fl.retry_at, fl.slot_phase = nil, 0, nil
    fl.batch, fl.finished, fl.state = nil, nil, "gathering"
  else
    fl.state = "blocked"
    fl.retry_delay = math.min(600, fl.retry_delay and fl.retry_delay * 2 or DISPATCH_RETRY_TICKS)
    fl.retry_at = tick + fl.retry_delay
  end
  hangar.update(fl)
  lighting.frontline(fl, tick)
end

local function process_robots(tick)
  local due = cadence.due("robots", tick)
  if not next(due) then return end
  local observers = cadence.observers()
  for key in pairs(due) do
    local robot = storage.robots[key]
    local entity = robot.entity
    local squad = storage.squads[robot.squad_key]
    local sleeping = squad and squad.sleeping
    if not (entity and entity.valid) then
      mobility.remove(key, robot)
      records.retire(robot, false)
      damage.clear(robot)
      lighting.clear(robot)
      cadence.remove("robots", key)
    elseif not sleeping or not robot.sleeping or tick >= (robot.next_observe or 0)
      or tick >= (robot.next_visual or 0) then
      if not sleeping and robot.nav then mobility.audit(robot, tick) end
      -- 休眠时每秒复查一次观察距离。唤醒或受损不必等待这一秒。
      if sleeping then robot.next_observe = tick + 60 end
      local pos = entity.position
      local tier = cadence.detail(observers, entity.surface.index, pos)
      if sleeping and tier < 2 then tier = 0 end
      local changed = robot.detail ~= tier or robot.sleeping ~= sleeping
      if changed then
        robot.detail, robot.sleeping = tier, sleeping
        if tier == 0 then lighting.clear(robot) end
      end
      if not robot.flight and (changed or tick >= (robot.next_visual or 0)) then
        local ratio = entity.health / entity.max_health
        damage.update(robot, robot.type, ratio, true)
        if tier > 0 then lighting.robot(robot, tick, ratio, pos, tier) end
        robot.next_visual = tick + (sleeping and (tier == 2 and 60 or 300)
          or tier == 2 and 15 or tier == 1 and 30 or 60)
      end
    end
  end
end

local function clear_expired(blacklist, tick)
  for key, expiry in pairs(blacklist) do
    if tick >= expiry then blacklist[key] = nil end
  end
end

local function cleanup_blacklists(tick)
  for _, fl in pairs(storage.frontlines) do
    if fl.zone then clear_expired(fl.zone.blacklist, tick) end
  end
end


-- ===== 初始化与事件 =====

local function scan_surfaces()
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered{name = FRONTLINE_NAME}) do
      register_frontline(entity)
    end
    recovery.scan(surface)
  end
end

local function rebuild()
  init_storage()
  scan_surfaces()
  for index in pairs(storage.open_guis) do close_frontline_gui(index) end
  -- 清理 0.6.0 的名额记录，重新评估尚未开工和已完工的批次。
  storage.strength = nil
  local homes = {}
  for _, fl in pairs(storage.frontlines) do
    if fl.entity.valid then
      fl.zone = fl.zone or sectors.new(fl.entity)
      fl.zone.blacklist = fl.spawner_blacklist or fl.zone.blacklist or {}
      fl.zone.map, fl.zone.quiet, fl.searching, fl.contact = nil, nil, nil, nil
      homes[fl.zone], homes[fl.zone.blacklist] = fl, fl
      if fl.report then homes[fl.report] = fl end
      fl.spawner_blacklist = nil
    end
    hangar.clear(fl)
    damage.clear(fl)
    lighting.clear(fl)
    if fl.state == "capacity" or fl.state == "too-large" then
      fl.state = fl.finished and "standby" or fl.batch and "deploying" or "gathering"
      fl.retry_at, fl.retry_delay = 0, nil
    end
    fl.queued = nil
    fl.retry_at = fl.retry_at or 0
    if fl.core and fl.core.valid then
      fl.previous_count = fl.previous_count or fl.core.products_finished
      fl.core.disabled_by_script = fl.batch == nil or fl.finished == true
    end
    if fl.gathered then
      fl.gathered, fl.incoming, fl.priority = nil, nil, nil
      fl.state, fl.retry_at = "gathering", 0
    end
  end
  for _, pending in pairs(storage.pending_launches or {}) do
    if pending.surface.valid then
      for _, batch in pairs(pending.batches) do
        pending.surface.spill_item_stack{position = pending.position,
          stack = {name = "pacific-rim-" .. batch.type, count = batch.count, quality = batch.quality},
          enable_looted = true}
      end
    end
  end
  storage.pending_launches, storage.plants, storage.crafting_events = nil, nil, nil
  recovery.reconcile(homes)
  records.recount()
  for key, robot in pairs(storage.robots) do
    cadence.track("robots", key, robot)
    flight.restore(robot, game.tick)
    robot.next_visual, robot.detail, robot.sleeping, robot.next_observe = nil, nil, nil, nil
    robot.next_vision, robot.last_vision_tick, robot.last_vision_pos, robot.enlisted = nil, nil, nil, nil
    robot.bypass_until, robot.check_at, robot.watch = nil, nil, nil
    robot.jump_after, robot.previous_jump, robot.flight_result = nil, nil, nil
    mobility.stop(robot, true)
  end
  for key, squad in pairs(storage.squads) do
    local zone = squad.zone
    zone.blacklist, zone.revision = zone.blacklist or {}, zone.revision or 1
    zone.quiet, zone.map, zone.watch_at, zone.renew, zone.intruders = nil, nil, nil, nil, nil
    if zone.alert and (not zone.alert.valid or zone.alert.surface.index ~= zone.surface) then
      zone.alert, zone.alert_until = nil, nil
    end
    squad.formation, squad.group, squad.leader = nil, nil, nil
    encounter.reset(squad)
    squad.crossing = nil
    squad.searching, squad.sleeping, squad.next_audit, squad.intercept_at = nil, nil, nil, nil
    squad.claim, squad.owner, squad.retry_at = nil, nil, game.tick
    squad.blacklist, squad.revision = zone.blacklist, zone.revision
    select_leader(squad)
    cadence.track("squads", key, squad)
    -- 先重建全队和目标名额。下一轮调度自动发出新指令，不沿用旧路径或索敌队列。
    local target, leader = squad.target, squad.leader
    if not sectors.assault(zone) and target and target.valid and target.surface == leader.surface
      and sectors.accept(zone, leader.force, target, game.tick, is_hostile) then
      sectors.claim(squad, target)
      squad.progress_tick, squad.last_dist, squad.last_health = game.tick, nil, target.health
    else
      squad.target = nil
    end
  end
end

script.on_init(rebuild)
script.on_configuration_changed(rebuild)

local function on_event(event_name, handler)
  local event_id = defines.events[event_name]
  if event_id then
    script.on_event(event_id, handler)
  end
end

local function handle_built(event)
  register_frontline(event.entity)
end

local function handle_removed(event, died)
  local robot = storage.robots[event.entity.unit_number]
  if robot then
    flight.remove(robot)
    mobility.remove(event.entity.unit_number, robot)
    local squad = storage.squads[robot.squad_key]
    if squad then
      squad.members[event.entity.unit_number] = nil
      if not next(squad.members) then
        sectors.release(squad)
        cadence.remove("squads", robot.squad_key)
      end
    end
    records.retire(robot, died)
    damage.clear(robot)
    lighting.clear(robot)
  end
  if event.entity.name == FRONTLINE_NAME then remove_frontline(event.entity.unit_number) end
end

on_event("on_built_entity", handle_built)
on_event("on_robot_built_entity", handle_built)
on_event("script_raised_built", handle_built)
on_event("script_raised_revive", handle_built)
on_event("on_entity_cloned", function(event)
  register_frontline(event.destination or event.entity)
end)
on_event("on_player_mined_entity", handle_removed)
on_event("on_robot_mined_entity", handle_removed)
on_event("on_entity_died", function(event)
  records.kill(event, is_hostile)
  handle_removed(event, true)
end)
script.on_event(defines.events.on_post_entity_died, wrecks.after_death, {
  {filter = "type", type = "unit"}, {filter = "type", type = "container"},
  {filter = "type", type = "combat-robot"},
})
on_event("on_surface_deleted", function(event)
  storage.debris[event.surface_index] = nil
  storage.search.maps[event.surface_index] = nil
end)
on_event("on_forces_merging", function(event)
  records.merge(event)
  for _, squad in pairs(storage.squads) do
    if squad.owner == event.source.index then
      sectors.release(squad)
      squad.target, squad.retry_at = nil, 0
      halt(squad)
    end
  end
end)

-- 只订阅本模组单位，避免为整张地图上的每次伤害执行 Lua。
local filters = {{filter = "name", name = FRONTLINE_NAME}}
for _, name in ipairs(recovery.names) do
  filters[#filters + 1] = {filter = "name", name = name}
end
script.on_event(defines.events.on_entity_damaged, function(event)
  local entity, cause = event.entity, event.cause
  local id = entity.unit_number
  local robot, fl = storage.robots[id], storage.frontlines[id]
  if robot then
    robot.next_visual, robot.combat_until = 0, event.tick + 300
    flight.cancel(robot)
  end
  local squad = robot and storage.squads[robot.squad_key]
  local zone = squad and squad.zone or fl and fl.zone
  if not zone then return end
  if squad and squad.sleeping then
    squad.retry_at, squad.next_audit, zone.quiet = 0, 0, nil
  end
  if cause and cause.valid and is_hostile(entity.force, cause.force) then
    if squad then encounter.hit(squad, robot, cause, event.tick, is_hostile) end
    if not squad or not squad.battle then sectors.alarm(zone, cause, event.tick) end
  end
end, filters)

on_event("on_script_path_request_finished", function(event)
  if storage.traces then trace.event(event, storage.paths[event.id], true) end
  mobility.finished(event)
end)
on_event("on_ai_command_completed", function(event)
  if storage.traces then trace.event(event, event.unit_number, false) end
  mobility.failed(event)
end)
on_event("on_biter_base_built", function(event)
  local e = event.entity
  if not (e and e.valid and e.type == "unit-spawner") then return end
  storage.search.maps[e.surface.index] = nil
  for _, fl in pairs(storage.frontlines) do
    local zone = fl.zone
    if zone and zone.surface == e.surface.index and sectors.inside(zone, e.position) then
      zone.map, zone.quiet, zone.renew = nil, nil, nil
      if sectors.assault(zone) then fl.contact = nil end
    end
  end
end)
on_event("on_player_removed", function(event) close_frontline_gui(event.player_index) end)
on_event("script_raised_destroy", handle_removed)

script.on_event(defines.events.on_gui_opened, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  close_frontline_gui(event.player_index)
  local entity = event.entity
  if entity and entity.valid and entity.name == FRONTLINE_NAME then
    local key = entity.unit_number
    if key then
      local fl = storage.frontlines[key]
      if not fl then
        register_frontline(entity)
        fl = storage.frontlines[key]
      end
      if fl then
        panel.build(player, key)
        refresh_frontline_gui(player.index)
      end
    end
  end
end)

script.on_event(defines.events.on_gui_closed, function(event)
  local frame = storage.open_guis[event.player_index]
  if not (frame and frame.valid) then
    close_frontline_gui(event.player_index)
    return
  end
  local entity = event.entity
  if entity and entity.valid then
    local key = frame.tags and frame.tags.frontline
    if entity.unit_number and entity.unit_number == key then
      close_frontline_gui(event.player_index)
    end
  else
    close_frontline_gui(event.player_index)
  end
end)

script.on_event(defines.events.on_gui_click, function(event)
  local element = event.element
  if not (element and element.valid) then
    return
  end
  local tags = element.tags
  if not (tags and tags.frontline) then
    return
  end
  local fl = storage.frontlines[tags.frontline]
  local frame = storage.open_guis[event.player_index]
  if not (fl and fl.entity.valid and frame and frame.valid and frame.tags.frontline == tags.frontline) then
    return
  end
  if tags.action == "zone" then
    sectors.configure(fl.zone, event.shift and -1 or 1)
    fl.contact, fl.searching = nil, nil
    for index, other in pairs(storage.open_guis) do
      if other.valid and other.tags.frontline == tags.frontline then refresh_frontline_gui(index) end
    end
    return
  elseif tags.action == "cap" and fl.caps[tags.kind] and (tags.delta == 1 or tags.delta == -1) then
    local step = event.control and MAX_CAP or event.shift and 5 or 1
    fl.caps[tags.kind] = math.max(MIN_CAP, math.min(MAX_CAP, fl.caps[tags.kind] + tags.delta * step))
    for index, other in pairs(storage.open_guis) do
      if other.valid and other.tags.frontline == tags.frontline then refresh_frontline_gui(index) end
    end
    return
  elseif tags.action == "scope" then
    local view = storage.views[event.player_index]
    view.global = not view.global
  elseif tags.action == "modules" then
    local core = ensure_core(fl)
    if core then game.get_player(event.player_index).opened = core end
    return
  elseif tags.action == "close" then
    local player = game.get_player(event.player_index)
    if player then
      if player.opened and player.opened.valid and player.opened.name == FRONTLINE_NAME then
        player.opened = nil
      end
      close_frontline_gui(event.player_index)
    end
    return
  end
  refresh_frontline_gui(event.player_index)
end)

script.on_event(defines.events.on_tick, function(event)
  local tick = event.tick
  if tick % 15 == 0 then
    for key, fl in pairs(storage.frontlines) do
      if fl.entity.valid then
        advance_frontline(fl, tick)
        damage.update(fl, "frontline")
        if not fl.queued then
          hangar.update(fl)
          lighting.frontline(fl, tick)
        end
      else
        remove_frontline(key)
      end
    end
  else
    for _, fl in pairs(storage.frontlines) do
      if (tick % 3 == 0 or fl.phase == "gate") and fl.batch and not fl.finished and fl.entity.valid then
        hangar.update(fl)
        lighting.frontline(fl, tick)
      end
    end
  end
  launch(tick)
  if tick % 15 == 0 then storage.vision = {} end
  flight.step(tick)
  if storage.route_requests or storage.local_searches then mobility.work(tick) end
  process_robots(tick)
  for key in pairs(cadence.due("squads", tick)) do
    if not update_squad(key, storage.squads[key], tick) then cadence.remove("squads", key) end
  end
  targeting.run(tick, is_hostile, order_attack)
  mobility.step(tick)
  if storage.traces then trace.step(tick) end
  if tick % 30 == 0 then
    refresh_open_guis()
  end
  if tick % 60 == 0 then
    cleanup_blacklists(tick)
  end
end)


-- ===== 命令 =====

commands.add_command("pacific-rim-trace", {"pacific-rim.trace-help"}, trace.begin)
commands.add_command("pacific-rim-status", {"pacific-rim.command-help"}, function(event)
  local message = {"pacific-rim.status", script.active_mods[script.mod_name]}
  if event.player_index then
    game.get_player(event.player_index).print(message)
  else
    log(message)
  end
end)
