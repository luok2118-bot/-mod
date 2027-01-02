local c = require("nct_config")
local state = defines.space_platform_state
local diode = defines.entity_status_diode
local legacy = script.active_mods.base:match("^2%.0%.") ~= nil
local Joules = c.cell_joules
local types = {c.engine, c.generator}
local power_groups = 6

-- 每组复用库存和设备工作表。扣匣前以当次查到的品质和实际扣减结果为准。
local function stock(inv, field, reserve)
  reserve.first, reserve.count, reserve.units = 1, 0, 0
  for i, grade in ipairs(storage.grades) do
    local count = inv.get_item_count(grade[field])
    reserve[i] = count
    reserve.count = reserve.count + count
    reserve.units = reserve.units + grade.charge * count
  end
end

local function lowest(reserve)
  while reserve[reserve.first] == 0 do reserve.first = reserve.first + 1 end
  return storage.grades[reserve.first]
end

local function used(reserve, grade)
  reserve[reserve.first] = reserve[reserve.first] - 1
  reserve.count = reserve.count - 1
  reserve.units = reserve.units - grade.charge
end

local function extinguish(ship, unit)
  local light = ship.lights[unit]
  if light and light.valid then light.destroy() end
  ship.lights[unit] = nil
end

local function status(ship, rec, lamp, label, a, b, d, e)
  local device = rec.entity
  local unit = rec.unit
  local light = ship.lights[unit]
  if rec.label ~= label or rec.a ~= a or rec.b ~= b or rec.d ~= d or rec.e ~= e then
    rec.label, rec.a, rec.b, rec.d, rec.e = label, a, b, d, e
    local color = lamp == "empty" and diode.red or lamp == "flying" and diode.green or diode.yellow
    device.custom_status = {diode = color, label = {"nct." .. label, a, b, d, e}}
  end
  if rec.lamp == lamp and light and light.valid then return end
  rec.lamp = lamp
  local sprite = "nct-indicator-" .. lamp
  if light and light.valid then
    light.sprite = sprite
  else
    local opts = {
      sprite = sprite, surface = ship.surface, render_layer = "higher-object-above",
      target = {entity = device, offset = {0, rec.watts and -1.09 or -1.75}},
      x_scale = 0.5, y_scale = 0.5, only_in_alt_mode = true
    }
    if not legacy then opts.light_mode = "glow" end
    ship.lights[unit] = rendering.draw_sprite(opts)
  end
end

local function usable(ship, group, rec)
  local e = rec.entity
  if not e.valid or e.surface.index ~= ship.surface.index then
    extinguish(ship, rec.unit)
    group[rec.unit] = nil
    return false
  end
  if e.to_be_deconstructed() then
    extinguish(ship, rec.unit)
    if rec.label then e.custom_status = nil end
    rec.label, rec.sample = nil, nil
    return false
  end
  return true
end

local function fill_engine(rec, inv, grade)
  local engine, before = rec.entity, rec.fluids
  local target = rec.left + grade.charge
  local function fill(name)
    local need = target - (before[name] or 0)
    return need <= 0 or engine.insert_fluid{name = name, amount = need} >= need - 0.001
  end
  if not (fill(c.fuel) and fill(c.oxidizer)
      and inv.remove{name = c.cartridge, quality = grade.name, count = 1} == 1) then
    engine.clear_fluid_inside()
    for fluid, amount in pairs(before) do engine.insert_fluid{name = fluid, amount = amount} end
    return false
  end
  rec.left = target
  local stats = engine.force.get_item_production_statistics(engine.surface)
  stats.on_flow(legacy and c.cartridge or grade.propellant, -1)
  return true
end

local function shorter(a, b)
  local x, y = a.left / a.rate, b.left / b.rate
  if x == y then return a.unit < b.unit end
  return x < y
end

local function running(p)
  local s = p.state
  return not p.paused and (s == state.waiting_for_departure or s == state.on_the_path)
end

local function propulsion(ship, inv, p, tick)
  local active = running(p)
  local reserve, work = ship.fuel, ship.tanks
  local k, total, rate, refill = 0, 0, 0, false
  for _, rec in pairs(ship.engines) do
    if usable(ship, ship.engines, rec) then
      local fluids = rec.entity.get_fluid_contents()
      local left = math.min(fluids[c.fuel] or 0, fluids[c.oxidizer] or 0)
      rec.left, rec.fluids, rec.failed = left, fluids, false
      if left <= (c.step + 1) * rec.rate then refill = true end
      k = k + 1
      work[k] = rec
      total, rate = total + left, rate + rec.rate
    end
  end
  for i = #work, k + 1, -1 do work[i] = nil end
  ship.was_running, ship.checked = active, tick
  if k == 0 then return end
  stock(inv, "propellant", reserve)
  if active and refill and reserve.count > 0 then
    if k > 1 then table.sort(work, shorter) end
    for _, rec in ipairs(work) do
      if reserve.count == 0 or rec.left > (c.step + 1) * rec.rate then break end
      local grade = lowest(reserve)
      if fill_engine(rec, inv, grade) then
        used(reserve, grade)
        total = total + grade.charge
      else
        rec.failed = true
      end
    end
  end

  local seconds = math.floor((total + reserve.units) / (60 * rate) + 0.0001)
  -- 以最先耗尽的液槽预测装填时刻。预留一个完整调度周期，断供时每半秒复查。
  local delay = active and 120 or 300
  for _, rec in ipairs(work) do
    rec.fluids = nil
    if active then delay = math.min(delay, math.floor(rec.left / rec.rate) - c.step - 1) end
    if active and reserve.count == 0 and rec.left <= 180 * rec.rate then delay = math.min(delay, c.step) end
    if rec.failed then
      status(ship, rec, "empty", "blocked")
    elseif reserve.count == 0 then
      if rec.left < 0.001 then
        status(ship, rec, "empty", "empty")
      else
        status(ship, rec, "last", "last", math.ceil(rec.left / (60 * rec.rate)))
      end
    elseif active then
      status(ship, rec, "flying", "flying", reserve.count, seconds)
    else
      status(ship, rec, "idle", "idle", reserve.count, seconds)
    end
  end
  ship.next_drive = tick + math.max(1, delay)
end

-- 燃烧、电网分配和动画全部交给游戏。断电也能由枢纽直接送匣，失败原样退回。
local function add_cell(slot, inv, reserve)
  local grade = lowest(reserve)
  local stack = {name = c.cell, quality = grade.name, count = 1}
  if not slot.can_insert(stack) or inv.remove(stack) ~= 1 then return false end
  if slot.insert(stack) ~= 1 then
    inv.insert(stack)
    return false
  end
  used(reserve, grade)
  return true
end

local function mw(watts)
  return string.format("%.2f", watts / 1000000)
end

local function power(ship, inv, tick)
  local reserve, group = ship.cells, ship.generators
  local total, output = 0, 0
  stock(inv, "electric", reserve)
  for _, rec in pairs(group) do
    rec.online = usable(ship, group, rec)
    if rec.online then
      local burner = rec.entity.burner
      local slot = burner.inventory
      local stack = slot[1]
      local queued = stack.valid_for_read and stack.count or 0
      local remaining = burner.remaining_burning_fuel
      local fuel = remaining + queued * Joules
      -- 热能发电机无上一刻发电量接口。把燃烧室和待用匣合并计量，换匣不会产生负跳变。
      local watts = 0
      if rec.sample and rec.sample < tick then
        watts = math.max(0, math.min(rec.watts, (rec.fuel - fuel) * 60 / (tick - rec.sample)))
      end
      rec.blocked = false
      if queued == 0 and remaining <= 2 * rec.watts and reserve.count > 0 then
        if add_cell(slot, inv, reserve) then fuel = fuel + Joules else rec.blocked = true end
      end
      rec.sample, rec.fuel, rec.output = tick, fuel, watts
      rec.full = watts >= 0.98 * rec.watts and math.min(2, (rec.full or 0) + 1) or 0
      total, output = total + fuel, output + watts
    end
  end
  total = total + reserve.count * Joules
  local eta = output > 1 and tostring(math.floor(total / output)) or "—"
  for _, rec in pairs(group) do
    if rec.online then
      local lamp, key
      if rec.blocked or rec.fuel < 0.001 then
        lamp, key = "empty", rec.blocked and "power-blocked" or "power-empty"
      elseif reserve.count == 0 or (output > 1 and total < output * 60) then
        lamp, key = "last", "power-low"
      elseif rec.full == 2 then
        lamp, key = "full", "power-full"
      elseif rec.output < 1 then
        lamp, key = "idle", "power-idle"
      else
        lamp, key = "flying", "power-online"
      end
      status(ship, rec, lamp, key, mw(rec.output), rec.maximum, reserve.count, eta)
    end
  end
end

-- 每个平台只加入实际需要的队列。推进器平摊到 30 刻，发电机每 10 刻轮一组。
local function track(e)
  if not (e and e.valid and (e.name == c.engine or e.name == c.generator)) then return end
  local surface = e.surface
  if not surface.platform then return end
  local id, unit = surface.index, e.unit_number
  local ship = storage.ships[id]
  if not ship then
    ship = {
      surface = surface, lights = {}, engines = {}, generators = {}, tanks = {}, cells = {}, fuel = {},
      next_drive = 0, drive_slot = storage.next_ship % c.step + 1,
      power_slot = storage.next_ship % power_groups + 1
    }
    storage.next_ship = storage.next_ship + 1
    storage.ships[id] = ship
  end
  if e.name == c.engine then
    if ship.engines[unit] then return end
    ship.engines[unit] = {entity = e, unit = unit, rate = c.multiplier(e.quality.level)}
    ship.next_drive, ship.checked = 0, nil
    storage.drives[ship.drive_slot][id] = true
  else
    if ship.generators[unit] then return end
    local watts = e.prototype.get_max_energy_production(e.quality.name) * 60
    ship.generators[unit] = {entity = e, unit = unit, watts = watts, maximum = mw(watts)}
    storage.power[ship.power_slot][id] = true
  end
end

local function scan(surface)
  for _, e in pairs(surface.find_entities_filtered{name = types}) do track(e) end
end

local function rebuild()
  -- 兼容旧存档。只移除本模组登记的灯窗，不改动原生液槽、燃烧进度或平台库存。
  for _, ship in pairs(storage.ships or {}) do
    for unit in pairs(ship.lights or {}) do extinguish(ship, unit) end
  end
  storage.ships, storage.grades, storage.next_ship = {}, {}, 0
  storage.drives, storage.power = {}, {}
  for i = 1, c.step do storage.drives[i] = {} end
  for i = 1, power_groups do storage.power[i] = {} end
  for name, proto in pairs(prototypes.quality) do
    if name ~= "quality-unknown" and name ~= "unknown" then
      storage.grades[#storage.grades + 1] = {
        level = proto.level, name = name, charge = c.charge(proto.level),
        propellant = {name = c.cartridge, quality = name}, electric = {name = c.cell, quality = name}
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

local function service(id, ship, tick, is_power)
  local surface = ship.surface
  local p = surface.valid and surface.platform
  local hub = p and p.valid and p.hub
  if not (hub and hub.valid) then
    for unit in pairs(ship.lights) do extinguish(ship, unit) end
    storage.drives[ship.drive_slot][id], storage.power[ship.power_slot][id] = nil, nil
    storage.ships[id] = nil
    return
  end
  local inv = hub.get_inventory(defines.inventory.hub_main)
  if not (inv and inv.valid) then return end
  if is_power then
    power(ship, inv, tick)
    if not next(ship.generators) then storage.power[ship.power_slot][id] = nil end
  else
    propulsion(ship, inv, p, tick)
    if not next(ship.engines) then storage.drives[ship.drive_slot][id] = nil end
  end
  if not next(ship.engines) and not next(ship.generators) then storage.ships[id] = nil end
end

script.on_init(rebuild)
script.on_configuration_changed(rebuild)
local function built(event) track(event.entity) end
for _, event in ipairs({
  defines.events.on_space_platform_built_entity, defines.events.on_built_entity,
  defines.events.on_robot_built_entity, defines.events.script_raised_built,
  defines.events.script_raised_revive
}) do
  script.on_event(event, built, {{filter = "name", name = c.engine}, {filter = "name", name = c.generator}})
end
script.on_event(defines.events.on_entity_cloned, function(event) track(event.destination) end)

script.on_event(defines.events.on_space_platform_changed_state, function(event)
  local p = event.platform
  if not (p and p.valid and p.hub and p.hub.valid) then return end
  local surface = p.hub.surface
  -- 为未发送建造事件的脚本放置补登记。仅切入航行时查一次，跳过紧随起飞的重复装填。
  if p.state == state.on_the_path then scan(surface) end
  local id, tick = surface.index, event.tick
  local ship = storage.ships[id]
  if not ship or not next(ship.engines) then return end
  if ship.checked and tick - ship.checked <= 1 and ship.was_running == running(p) then return end
  service(id, ship, tick, false)
end)

script.on_nth_tick(1, function(event)
  local t = event.tick
  for id in pairs(storage.drives[t % c.step + 1]) do
    local ship = storage.ships[id]
    if t >= ship.next_drive then service(id, ship, t, false) end
  end
  if t % 10 == 0 then
    for id in pairs(storage.power[(t / 10) % power_groups + 1]) do
      service(id, storage.ships[id], t, true)
    end
  end
end)
