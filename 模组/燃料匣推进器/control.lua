local c = require("nct_config")
local state = defines.space_platform_state
local diode = defines.entity_status_diode
local legacy_stats = script.active_mods.base:match("^2%.0%.") ~= nil

-- 只登记装有燃料匣推进器的平台。余量保存在推进器的内置液槽中，存读档、停船或改线时保留。
local function track(entity)
  if not (entity and entity.valid and entity.name == c.engine) then return end
  local surface = entity.surface
  if not surface.platform then return end
  local key = surface.index
  local ship = storage.ships[key]
  if not ship then
    ship = {surface = surface, engines = {}}
    storage.ships[key] = ship
  end
  ship.engines[entity.unit_number] = entity
end

local function scan(surface)
  storage.ships[surface.index] = nil
  for _, engine in pairs(surface.find_entities_filtered{name = c.engine}) do
    track(engine)
  end
end

local function rebuild()
  storage.ships = {}
  storage.grades = {}
  for name, prototype in pairs(prototypes.quality) do
    if name ~= "quality-unknown" and name ~= "unknown" then
      local level = prototype.level
      storage.grades[#storage.grades + 1] = {
        name = name, level = level, charge = c.charge(level),
        id = {name = c.cartridge, quality = name}
      }
    end
  end
  table.sort(storage.grades, function(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return a.name < b.name
  end)
  for _, surface in pairs(game.surfaces) do
    if surface.platform then scan(surface) end
  end
end

-- 每个品质只查一次本平台枢纽的主库存。
local function stock(inventory)
  local reserve = {first = 1, count = 0, units = 0}
  for _, grade in ipairs(storage.grades) do
    local count = inventory.get_item_count(grade.id)
    if count > 0 then
      reserve[#reserve + 1] = {grade = grade, count = count}
      reserve.count = reserve.count + count
      reserve.units = reserve.units + grade.charge * count
    end
  end
  return reserve
end

local function charge_engine(engine, inventory, reserve, previous, remaining)
  local stack = reserve[reserve.first]
  local grade = stack.grade
  local target = remaining + grade.charge
  -- 两种流体均成功注入后才扣除燃料匣。若容量、过滤器或库存有变化导致失败，恢复原液量。
  local function fill(name)
    local needed = target - (previous[name] or 0)
    if needed <= 0 then return true end
    return engine.insert_fluid{name = name, amount = needed} >= needed - 0.001
  end
  if not (fill(c.fuel) and fill(c.oxidizer)
      and inventory.remove{name = c.cartridge, count = 1, quality = grade.name} == 1) then
    engine.clear_fluid_inside()
    for fluid, amount in pairs(previous) do
      engine.insert_fluid{name = fluid, amount = amount}
    end
    return false
  end
  stack.count = stack.count - 1
  if stack.count == 0 then reserve.first = reserve.first + 1 end
  reserve.count = reserve.count - 1
  reserve.units = reserve.units - grade.charge
  local stats = engine.force.get_item_production_statistics(engine.surface)
  stats.on_flow(legacy_stats and c.cartridge or grade.id, -1)
  return true
end

local function is_departing_or_flying(platform)
  local s = platform.state
  return not platform.paused and (s == state.on_the_path or s == state.waiting_for_departure)
end

local function status(engine, color, key, first, second)
  engine.custom_status = {diode = color, label = {"nct." .. key, first, second}}
end

local function service(ship)
  local surface = ship.surface
  if not surface.valid then return false end
  local platform = surface.platform
  if not (platform and platform.valid) then return false end
  local hub = platform.hub
  if not (hub and hub.valid) then return false end
  local inventory = hub.get_inventory(defines.inventory.hub_main)
  if not (inventory and inventory.valid) then return true end

  local running = is_departing_or_flying(platform)
  local tanks, demand, total = {}, 0, 0
  local needs_charge = false
  for unit, engine in pairs(ship.engines) do
    if not engine.valid or engine.surface.index ~= surface.index or engine.name ~= c.engine then
      ship.engines[unit] = nil
    elseif engine.to_be_deconstructed() then
      -- 保留登记，以便取消拆除时恢复供料。
      engine.custom_status = nil
    else
      local fluids = engine.get_fluid_contents()
      local left = math.min(fluids[c.fuel] or 0, fluids[c.oxidizer] or 0)
      local rate = c.multiplier(engine.quality.level)
      tanks[#tanks + 1] = {entity = engine, fluids = fluids, left = left, rate = rate, id = unit}
      demand = demand + rate
      total = total + left
      if left <= (c.step + 1) * rate then needs_charge = true end
    end
  end
  if #tanks == 0 then return next(ship.engines) ~= nil end

  local reserve = stock(inventory)
  -- 优先补给剩余时间最短的推进器。剩余时间相同时按实体编号分配。
  if running and needs_charge and reserve.count > 0 then
    table.sort(tanks, function(a, b)
      local x, y = a.left / a.rate, b.left / b.rate
      if x ~= y then return x < y end
      return a.id < b.id
    end)
    for _, tank in ipairs(tanks) do
      if reserve.count == 0 or tank.left > (c.step + 1) * tank.rate then break end
      local amount = reserve[reserve.first].grade.charge
      if charge_engine(tank.entity, inventory, reserve, tank.fluids, tank.left) then
        tank.left = tank.left + amount
        total = total + amount
      else
        tank.failed = true
      end
    end
  end

  -- 有备匣时显示整组折算的续航时间，备匣耗尽后各自显示本机余量。
  local seconds = math.floor((total + reserve.units) / (60 * demand) + 0.0001)
  for _, tank in ipairs(tanks) do
    local engine = tank.entity
    if tank.failed then
      status(engine, diode.red, "blocked")
    elseif reserve.count == 0 then
      if tank.left < 0.001 then
        status(engine, diode.red, "empty")
      else
        status(engine, diode.yellow, "last", math.ceil(tank.left / (60 * tank.rate)))
      end
    elseif running then
      status(engine, diode.green, "flying", reserve.count, seconds)
    else
      status(engine, diode.yellow, "idle", reserve.count, seconds)
    end
  end
  return true
end

script.on_init(rebuild)
script.on_configuration_changed(rebuild)

local function built(event)
  track(event.entity)
end
for _, event in ipairs({
  defines.events.on_space_platform_built_entity, defines.events.on_built_entity,
  defines.events.on_robot_built_entity, defines.events.script_raised_built,
  defines.events.script_raised_revive
}) do
  script.on_event(event, built, {{filter = "name", name = c.engine}})
end
script.on_event(defines.events.on_entity_cloned, function(event)
  track(event.destination)
end)

script.on_event(defines.events.on_space_platform_changed_state, function(event)
  local platform = event.platform
  if not (platform and platform.valid) then return end
  local hub = platform.hub
  if not (hub and hub.valid) then return end
  local surface = hub.surface
  -- 补登记由其他脚本放置且没有触发建造事件的推进器。
  if platform.state == state.on_the_path then scan(surface) end
  local ship = storage.ships[surface.index]
  if ship and not service(ship) then storage.ships[surface.index] = nil end
end)

script.on_nth_tick(c.step, function()
  for key, ship in pairs(storage.ships) do
    if not service(ship) then storage.ships[key] = nil end
  end
end)
