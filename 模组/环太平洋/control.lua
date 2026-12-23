-- 环太平洋 Mod 运行时逻辑：机甲生产、前线集结、派发进攻、视野揭开与自定义 GUI。

local hangar = require("hangar")
local damage = require("damage")
local lighting = require("lighting")
local FRONTLINE_NAME = "pacific-rim-frontline"

local TYPE_ORDER = {"gpt", "claude", "deepseek"}
local DEFAULT_CAPS = {gpt = 4, claude = 3, deepseek = 3}
local MIN_CAP = 0
local MAX_CAP = 50

local UNIT_BY_TYPE = {
  gpt = "pacific-rim-gpt-mech",
  claude = "pacific-rim-claude-mech",
  deepseek = "pacific-rim-deepseek-mech",
}
local CORE_NAME = "pacific-rim-deployer"
local RETRY_TICKS = 300
local DISPATCH_RETRY_TICKS = 120
local ATTACK_STUCK_TIMEOUT = 3600
local BLACKLIST_TICKS = 1800
local VISION_INTERVAL = 60
local VISION_RADIUS = 16
local VISION_REFRESH_TICKS = 300

local GUI_FRAME_NAME = "pacific-rim-frontline-frame"

local DISTRACTION = defines.distraction
  and (defines.distraction.by_anything or defines.distraction.by_enemy)


local function init_storage()
  storage.frontlines = storage.frontlines or {}
  storage.robots = storage.robots or {}
  storage.squads = storage.squads or {}
  storage.open_guis = storage.open_guis or {}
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
    entity = entity,
    caps = {gpt = DEFAULT_CAPS.gpt, claude = DEFAULT_CAPS.claude, deepseek = DEFAULT_CAPS.deepseek},
    state = "gathering",
    retry_at = 0,
  }
end

local function close_frontline_gui(player_index)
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

local function attack_command(target)
  return {
    type = defines.command.attack,
    target = target,
    distraction = DISTRACTION,
  }
end
local function spawn_mech(surface, position, force, type_key, quality, exit)
  local unit_name = UNIT_BY_TYPE[type_key]
  if not unit_name then
    return nil
  end
  local pos = exit and surface.find_non_colliding_position(unit_name, exit, 0.5, 0.25)
  if not pos then pos = surface.find_non_colliding_position(unit_name, position, 24, 0.5) end
  if not pos then
    return nil
  end
  local unit = surface.create_entity{name = unit_name, position = pos, force = force, quality = quality}
  if not unit then
    return nil
  end
  storage.robots[unit.unit_number] = {entity = unit, type = type_key,
    next_vision = game.tick + (unit.unit_number % 4) * 15, last_vision_tick = game.tick}
  return unit
end

local spawner_cache_tick
local spawner_cache = {}

local function nearest(candidates, position, force, tick, blacklist)
  local best, best_dist = nil, math.huge
  for _, spawner in pairs(candidates) do
    if spawner.valid and is_hostile(force, spawner.force) then
      local expiry = blacklist and blacklist[spawner.unit_number]
      if not expiry or expiry <= tick then
        local pos = spawner.position
        local dx, dy = position.x - pos.x, position.y - pos.y
        local d = dx * dx + dy * dy
        if d < best_dist then best, best_dist = spawner, d end
      end
    end
  end
  return best, best_dist
end

local function find_nearest_spawner(surface, position, force, tick, blacklist)
  if spawner_cache_tick ~= tick then
    spawner_cache_tick = tick
    spawner_cache = {}
  end
  local spawners = spawner_cache[surface.index]
  if not spawners then
    -- 先查附近的虫巢。若没有可选目标，再在同一帧内共享全图查询结果。
    local radius = 128
    local nearby = surface.find_entities_filtered{type = "unit-spawner", position = position, radius = radius}
    local target, d = nearest(nearby, position, force, tick, blacklist)
    if target and d <= radius * radius then return target end
    spawners = surface.find_entities_filtered{type = "unit-spawner"}
    spawner_cache[surface.index] = spawners
  end
  local target = nearest(spawners, position, force, tick, blacklist)
  return target
end

-- ===== 前线 GUI =====

local function gui_find(element, name)
  if element.name == name then
    return element
  end
  local children = element.children
  if children then
    for i = 1, #children do
      local found = gui_find(children[i], name)
      if found then
        return found
      end
    end
  end
  return nil
end

local function stock_counts(inventory)
  local counts = {}
  for _, stack in pairs(inventory.get_contents()) do
    counts[stack.name] = (counts[stack.name] or 0) + stack.count
  end
  return counts
end

local function refresh_frontline_gui(player_index)
  local frame = storage.open_guis[player_index]
  if not (frame and frame.valid) then
    storage.open_guis[player_index] = nil
    return
  end
  local key = frame.tags and frame.tags.frontline
  local fl = key and storage.frontlines[key]
  if not (fl and fl.entity.valid) then
    close_frontline_gui(player_index)
    return
  end
  local counts = stock_counts(fl.entity.get_inventory(defines.inventory.chest))
  for _, kind in ipairs(TYPE_ORDER) do
    local need, stock = fl.caps[kind], counts["pacific-rim-" .. kind] or 0
    local label = "pacific-rim.gui-cap-" .. kind
    gui_find(frame, "pr-" .. kind .. "-label").caption = stock < need
      and {label .. "-short", need, stock, need - stock} or {label, need, stock}
    gui_find(frame, "pr-" .. kind .. "-minus").enabled = need > MIN_CAP
    gui_find(frame, "pr-" .. kind .. "-plus").enabled = need < MAX_CAP
  end
  local state = fl.state
  if fl.batch and not fl.finished and not (fl.core and fl.core.valid and fl.core.energy > 0) then
    state = "unpowered"
  end
  gui_find(frame, "pr-status-label").caption = {"pacific-rim.gui-state-" .. state}
  gui_find(frame, "pr-progress").value = fl.finished and 1 or (fl.core and fl.core.valid and fl.core.crafting_progress or 0)
end

local function build_frontline_gui(player, fl, key)
  local frame = player.gui.relative.add{anchor = {gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right},type = "frame", name = GUI_FRAME_NAME, direction = "vertical"}
  frame.tags = {frontline = key}
  frame.caption = {"pacific-rim.gui-title"}

  for _, type_key in ipairs(TYPE_ORDER) do
    local row = frame.add{type = "flow", name = "pr-" .. type_key .. "-row", direction = "horizontal"}
    row.add{type = "label", name = "pr-" .. type_key .. "-label", caption = {"pacific-rim.gui-cap-" .. type_key, fl.caps[type_key], 0}}
    local minus = row.add{type = "button", name = "pr-" .. type_key .. "-minus", caption = "-"}
    minus.tags = {frontline = key, action = "cap", kind = type_key, delta = -1}
    local plus = row.add{type = "button", name = "pr-" .. type_key .. "-plus", caption = "+"}
    plus.tags = {frontline = key, action = "cap", kind = type_key, delta = 1}
  end

  frame.add{type = "label", name = "pr-status-label", caption = {"pacific-rim.gui-state-gathering"}}
  frame.add{type = "progressbar", name = "pr-progress", value = 0}
  frame.add{type = "button", caption = {"pacific-rim.gui-modules"}, tags = {frontline = key, action = "modules"}}
  frame.add{type = "label", name = "pr-hint-label", caption = {"pacific-rim.gui-close-hint"}}
  local close = frame.add{type = "button", name = "pr-close-button", caption = {"pacific-rim.gui-close"}}
  close.tags = {frontline = key, action = "close"}

  storage.open_guis[player.index] = frame
  refresh_frontline_gui(player.index)
end

local function refresh_open_guis()
  for player_index in pairs(storage.open_guis) do
    refresh_frontline_gui(player_index)
  end
end


-- ===== 周期处理 =====

local function order_attack(squad, target, tick)
  squad.target = target
  squad.last_dist = distance(squad.group.position, target.position)
  squad.last_health = target.health
  squad.progress_tick = tick
  squad.group.set_command(attack_command(target))
end

local function form_squad(members, blacklist, target, tick)
  local first = next(members)
  local leader = storage.robots[first].entity
  local group = leader.surface.create_unit_group{position = leader.position, force = leader.force}
  if not group then return false end
  local squad = {group = group, members = members, blacklist = blacklist, retry_at = tick}
  for key in pairs(members) do
    local robot = storage.robots[key]
    group.add_member(robot.entity)
    robot.group = nil
    robot.state = "in_squad"
    robot.frontline = nil
    robot.idle_mode = nil
    robot.target_spawner = nil
  end
  storage.squads[first] = squad
  if target and target.valid then
    order_attack(squad, target, tick)
  else
    group.set_command{type = defines.command.stop}
  end
  return true
end

local function update_squad(squad, tick)
  local group = squad.group
  local rebuilt = false
  for key in pairs(squad.members) do
    local robot = storage.robots[key]
    if not (robot and robot.entity.valid) then
      squad.members[key] = nil
    else
      local unit = robot.entity
      if not (group and group.valid) then
        group = unit.surface.create_unit_group{position = unit.position, force = unit.force}
        squad.group = group
        rebuilt = true
      end
      if group and unit.commandable.parent_group ~= group then
        group.add_member(unit)
      end
    end
  end
  if not next(squad.members) then return false end
  if not (group and group.valid) then return true end
  local target = squad.target
  if target and target.valid and is_hostile(group.force, target.force) then
    if rebuilt or not (squad.last_dist and squad.last_health and squad.progress_tick) then
      order_attack(squad, target, tick)
    end
    local remaining = distance(group.position, target.position)
    if remaining < squad.last_dist - 0.5 then
      squad.progress_tick = tick
      squad.last_dist = remaining
    end
    if target.health < squad.last_health then squad.progress_tick = tick end
    squad.last_health = target.health
    if tick - squad.progress_tick < ATTACK_STUCK_TIMEOUT then return true end
    if target.unit_number then squad.blacklist[target.unit_number] = tick + BLACKLIST_TICKS end
  elseif not target and not rebuilt and tick < squad.retry_at then
    return true
  end
  local next_target = find_nearest_spawner(group.surface, group.position, group.force, tick, squad.blacklist)
  if next_target then
    order_attack(squad, next_target, tick)
  else
    if target or rebuilt then group.set_command{type = defines.command.stop} end
    squad.target = nil
    squad.retry_at = tick + RETRY_TICKS
  end
  return true
end

local function start_batch(fl, core)
  local inventory = fl.entity.get_inventory(defines.inventory.chest)
  local counts = stock_counts(inventory)
  local total = 0
  for _, kind in ipairs(TYPE_ORDER) do
    total = total + fl.caps[kind]
    if (counts["pacific-rim-" .. kind] or 0) < fl.caps[kind] then
      fl.state = "gathering"
      return
    end
  end
  if total == 0 then
    fl.state = "disabled"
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
  fl.batch = batch
  fl.lock_played = nil
  fl.state = "deploying"
  fl.previous_count = core.products_finished
  core.crafting_progress = 0
  core.disabled_by_script = false
end

local function deploy(fl, tick)
  local members = {}
  local entity = fl.entity
  local function rollback()
    for key in pairs(members) do
      damage.clear(storage.robots[key])
      lighting.clear(storage.robots[key])
      storage.robots[key].entity.destroy()
      storage.robots[key] = nil
    end
  end
  -- 先给动画中的各机型安排坡道出口，再按原有规则部署其余成员。
  local leaders = {}
  for _, lane in ipairs(hangar.lanes(fl.batch)) do
    leaders[lane.name] = {x = entity.position.x + lane.x, y = entity.position.y + 3.1}
  end
  local function place(stack, exit)
    local kind = stack.name:sub(#"pacific-rim-" + 1)
    local unit = spawn_mech(entity.surface, entity.position, entity.force, kind, stack.quality, exit)
    if not unit then
      rollback()
      return false
    end
    members[unit.unit_number] = true
    return true
  end
  local placed = {}
  for i, stack in ipairs(fl.batch) do
    local exit = leaders[stack.name]
    if exit then
      if not place(stack, exit) then return false end
      placed[i], leaders[stack.name] = 1, nil
    end
  end
  for i, stack in ipairs(fl.batch) do
    for _ = 1, stack.count - (placed[i] or 0) do
      if not place(stack) then return false end
    end
  end
  fl.spawner_blacklist = fl.spawner_blacklist or {}
  local target = find_nearest_spawner(entity.surface, entity.position, entity.force, tick, fl.spawner_blacklist)
  if form_squad(members, fl.spawner_blacklist, target, tick) then return true end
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

local function advance_frontline(fl, tick)
  local core = ensure_core(fl)
  if not core then return end
  if not fl.batch then
    start_batch(fl, core)
    return
  end
  if not fl.finished then
    if core.products_finished == fl.previous_count then return end
    core.disabled_by_script = true
    core.crafting_progress = 0
    hangar.finish(fl)
    fl.finished = true
  end
  if tick < fl.retry_at then return end
  if deploy(fl, tick) then
    fl.batch, fl.finished, fl.state = nil, nil, "gathering"
  else
    fl.state = "blocked"
    fl.retry_at = tick + DISPATCH_RETRY_TICKS
  end
end

local function process_robots(tick)
  local removed = {}
  for key, robot in pairs(storage.robots) do
    local entity = robot.entity
    if not (entity and entity.valid) then
      damage.clear(robot)
      lighting.clear(robot)
      removed[#removed + 1] = key
    else
      damage.update(robot, robot.type)
      lighting.robot(robot, tick)
      -- 类似重炮/雷达：机甲移动时周期性揭开周围地图
      if tick >= robot.next_vision then
        local pos = entity.position
        local should_chart = (not robot.last_vision_pos)
          or distance(pos, robot.last_vision_pos) > 6
          or (tick - robot.last_vision_tick) >= VISION_REFRESH_TICKS
        if should_chart then
          local r = VISION_RADIUS
          local area = {{pos.x - r, pos.y - r}, {pos.x + r, pos.y + r}}
          local surface = entity.surface
          local force = entity.force
          pcall(function()
            force.chart(surface, area)
          end)
          robot.last_vision_pos = {x = pos.x, y = pos.y}
          robot.last_vision_tick = tick
        end
        robot.next_vision = tick + VISION_INTERVAL
      end

    end
  end
  for _, key in ipairs(removed) do storage.robots[key] = nil end
end

local function clear_expired(blacklist, tick)
  for key, expiry in pairs(blacklist) do
    if tick >= expiry then blacklist[key] = nil end
  end
end

local function cleanup_blacklists(tick)
  for _, fl in pairs(storage.frontlines) do
    if fl.spawner_blacklist then clear_expired(fl.spawner_blacklist, tick) end
  end
end


-- ===== 初始化与事件 =====

local function scan_surfaces()
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered{name = FRONTLINE_NAME}) do
      register_frontline(entity)
    end
  end
end

script.on_init(function()
  init_storage()
  scan_surfaces()
end)

script.on_configuration_changed(function()
  init_storage()
  scan_surfaces()
  for index in pairs(storage.open_guis) do close_frontline_gui(index) end
  for _, fl in pairs(storage.frontlines) do
    hangar.clear(fl)
    damage.clear(fl)
    lighting.clear(fl)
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
  local assigned = {}
  for _, squad in pairs(storage.squads) do
    squad.blacklist = squad.blacklist or {}
    squad.retry_at = squad.retry_at or 0
    for key in pairs(squad.members) do assigned[key] = true end
  end
  for key, robot in pairs(storage.robots) do
    damage.clear(robot)
    lighting.clear(robot)
    local entity = robot.entity
    robot.next_vision = robot.next_vision or game.tick
    robot.last_vision_tick = robot.last_vision_tick or game.tick
    if entity.valid and not assigned[key] then
      -- 部分旧存档保留了在队标记，但小队记录已丢失，重新组队而不复制机甲。
      if storage.squads[key] then
        -- 队伍用首台机甲编号做索引，补回它时不能覆盖原队的其余成员。
        storage.squads[key].members[key] = true
      elseif robot.state == "in_squad" or robot.state == "attacking" or robot.idle_mode == "spawner" then
        form_squad({[key] = true}, {}, robot.target_spawner, game.tick)
      else
        local stack = {name = "pacific-rim-" .. robot.type, count = 1, quality = entity.quality.name}
        local fl = storage.frontlines[robot.frontline]
        if not (fl and fl.entity.valid and fl.entity.insert(stack) == 1) then
          entity.surface.spill_item_stack{position = entity.position, stack = stack, enable_looted = true}
        end
        entity.destroy()
        storage.robots[key] = nil
      end
    end
  end
end)

local function on_event(event_name, handler)
  local event_id = defines.events[event_name]
  if event_id then
    script.on_event(event_id, handler)
  end
end

local function handle_built(event)
  register_frontline(event.entity)
end

local function handle_removed(event)
  local robot = storage.robots[event.entity.unit_number]
  if robot then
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
on_event("on_entity_died", handle_removed)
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
        build_frontline_gui(player, fl, key)
      end
    end
  end
end)

script.on_event(defines.events.on_gui_closed, function(event)
  local frame = storage.open_guis[event.player_index]
  if not (frame and frame.valid) then
    storage.open_guis[event.player_index] = nil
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
  if tags.action == "cap" and fl.caps[tags.kind] and (tags.delta == 1 or tags.delta == -1) then
    fl.caps[tags.kind] = math.max(MIN_CAP, math.min(MAX_CAP, fl.caps[tags.kind] + tags.delta))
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
        hangar.update(fl)
        lighting.frontline(fl, tick)
      else
        remove_frontline(key)
      end
    end
    process_robots(tick)
    for key, squad in pairs(storage.squads) do
      if not update_squad(squad, tick) then storage.squads[key] = nil end
    end
  elseif tick % 3 == 0 then
    for _, fl in pairs(storage.frontlines) do
      if fl.batch and fl.entity.valid then
        hangar.update(fl)
        lighting.frontline(fl, tick)
      end
    end
  end
  if tick % 30 == 0 then
    refresh_open_guis()
  end
  if tick % 60 == 0 then
    cleanup_blacklists(tick)
  end
end)


-- ===== 命令 =====

commands.add_command("pacific-rim-status", {"pacific-rim.command-help"}, function(event)
  local message = {"pacific-rim.status", script.active_mods[script.mod_name]}
  if event.player_index then
    game.get_player(event.player_index).print(message)
  else
    log(message)
  end
end)

local function parse_spawn_parameter(parameter)
  local type_key, count = nil, 1
  if parameter and parameter ~= "" then
    local first, rest = string.match(parameter, "^(%S+)%s*(%S*)")
    if first then
      type_key = string.lower(first)
      if rest and rest ~= "" then
        count = tonumber(rest)
      end
    end
  end
  return type_key, count
end

commands.add_command("pacific-rim-spawn", {"pacific-rim.command-spawn-help"}, function(event)
  local player = event.player_index and game.get_player(event.player_index)
  if not player then
    log("环太平洋：该命令只能在游戏内由玩家执行。")
    return
  end
  local type_key, count = parse_spawn_parameter(event.parameter)
  if not player.admin then
    player.print({"pacific-rim.spawn-admin-only"})
    return
  end
  if not type_key or not UNIT_BY_TYPE[type_key] then
    player.print({"pacific-rim.spawn-invalid-type", tostring(type_key or "")})
    return
  end
  if not count then
    count = 1
  end
  count = math.max(1, math.min(50, math.floor(count)))
  local members = {}
  local spawned = 0
  for index = 1, count do
    local unit = spawn_mech(player.surface, player.position, player.force, type_key)
    if not unit then break end
    members[unit.unit_number] = true
    spawned = spawned + 1
  end
  if spawned > 0 then form_squad(members, {}, nil, game.tick) end
  player.print({"pacific-rim.spawn-done", spawned, {"item-name.pacific-rim-" .. type_key}})
end)
