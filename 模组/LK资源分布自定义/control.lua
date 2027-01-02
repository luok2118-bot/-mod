-- LK资源分布自定义（运行时兜底）
--
-- 数据阶段已经改了星球/预设的默认值。但原版“新游戏”界面只认识自己的滑块档位，
-- 可能把非原版的自定义频率重置回最近的档位。这里在开新游戏、或新地表创建时，
-- 再检查并修正 surface.map_gen_settings；已经生成的区块里的受影响资源会删除后
-- 重新生成，保证初始区域也按自定义值。
--
-- 只在启动设置里填了 >= 0 的资源时才工作；默认 -1 不覆盖，不执行任何操作。
-- 已有存档不处理（除非后来又创建了新地表）；只影响新游戏/新地表。

local MIN_POSITIVE_PERCENT = 1
local MAX_PERCENT = 600

local known_setting_by_control = {
  ["iron-ore"] = "lk-dist-iron-ore",
  ["copper-ore"] = "lk-dist-copper-ore",
  ["stone"] = "lk-dist-stone",
  ["coal"] = "lk-dist-coal",
  ["crude-oil"] = "lk-dist-crude-oil",
  ["uranium-ore"] = "lk-dist-uranium-ore",

  ["vulcanus_coal"] = "lk-dist-vulcanus-coal",
  ["tungsten_ore"] = "lk-dist-tungsten-ore",
  ["calcite"] = "lk-dist-calcite",
  ["sulfuric_acid_geyser"] = "lk-dist-sulfuric-acid-geyser",
  ["gleba_stone"] = "lk-dist-gleba-stone",
  ["scrap"] = "lk-dist-scrap",
  ["aquilo_crude_oil"] = "lk-dist-aquilo-crude-oil",
  ["fluorine_vent"] = "lk-dist-fluorine-vent",
  ["lithium_brine"] = "lk-dist-lithium-brine",
}

local known_entities = {
  ["iron-ore"] = {"iron-ore"},
  ["copper-ore"] = {"copper-ore"},
  ["stone"] = {"stone"},
  ["coal"] = {"coal"},
  ["crude-oil"] = {"crude-oil"},
  ["uranium-ore"] = {"uranium-ore"},

  ["vulcanus_coal"] = {"coal"},
  ["tungsten_ore"] = {"tungsten-ore"},
  ["calcite"] = {"calcite"},
  ["sulfuric_acid_geyser"] = {"sulfuric-acid-geyser"},
  ["gleba_stone"] = {"stone"},
  ["scrap"] = {"scrap"},
  ["aquilo_crude_oil"] = {"crude-oil"},
  ["fluorine_vent"] = {"fluorine-vent"},
  ["lithium_brine"] = {"lithium-brine"},
}

local frequency_zero_safe = {
  ["iron-ore"] = true,
  ["copper-ore"] = true,
  ["stone"] = true,
  ["coal"] = true,
  ["crude-oil"] = true,
  ["uranium-ore"] = true,

  ["vulcanus_coal"] = true,
  ["gleba_stone"] = true,
  ["scrap"] = true,
}

local function read_setting(name)
  local setting = settings.startup[name]
  if setting == nil or type(setting.value) ~= "number" then
    return -1
  end
  return setting.value
end

local function normalize_percent(value)
  if value == nil or value < 0 then
    return nil
  end
  if value == 0 then
    return 0
  end
  if value < MIN_POSITIVE_PERCENT then
    return MIN_POSITIVE_PERCENT
  end
  if value > MAX_PERCENT then
    return MAX_PERCENT
  end
  return value
end

local global_target = normalize_percent(read_setting("lk-dist-all"))

local any_override = global_target ~= nil
for _, setting_name in pairs(known_setting_by_control) do
  if read_setting(setting_name) >= 0 then
    any_override = true
    break
  end
end

if not any_override then
  return
end

local function target_for(control_name)
  local setting_name = known_setting_by_control[control_name]
  local individual = setting_name and read_setting(setting_name) or -1
  if individual >= 0 then
    return normalize_percent(individual)
  end
  return global_target
end

local function is_resource_control(control_name)
  local control = prototypes.autoplace_control[control_name]
  return control ~= nil and control.category == "resource"
end

local function is_zero_expression(value)
  return value == "0" or value == 0
end

-- 建立 控制名 → 资源实体 映射（运行时原型）。
local entities_by_control_cache

local function get_entities_by_control()
  if entities_by_control_cache then
    return entities_by_control_cache
  end

  local map = {}
  local function add_entity(control_name, entity_name)
    if type(control_name) ~= "string" or type(entity_name) ~= "string" then
      return
    end
    local set = map[control_name]
    if not set then
      set = {}
      map[control_name] = set
    end
    set[entity_name] = true
  end

  for control_name, entities in pairs(known_entities) do
    for _, entity_name in ipairs(entities) do
      add_entity(control_name, entity_name)
    end
  end

  for entity_name, prototype in pairs(prototypes.entity) do
    if prototype.type == "resource" then
      local specification = prototype.autoplace_specification
      if type(specification) == "table" then
        add_entity(specification.control, entity_name)
        for _, key in ipairs({"probability_expression", "richness_expression"}) do
          local expression = specification[key]
          if type(expression) == "string" then
            for control_name in expression:gmatch("control:([%w_%-]+):") do
              add_entity(control_name, entity_name)
            end
          end
        end
      end
    end
  end

  entities_by_control_cache = map
  return map
end

local function entities_for(control_name, map)
  local set = map[control_name]
  if set then
    local list = {}
    for entity_name in pairs(set) do
      local prototype = prototypes.entity[entity_name]
      if prototype and prototype.type == "resource" then
        list[#list + 1] = entity_name
      end
    end
    table.sort(list)
    if #list > 0 then
      return list
    end
  end

  -- 兜底：未知模组的控制名通常与资源实体同名，或只是下划线/连字符不同。
  local candidates = {control_name, (control_name:gsub("_", "-"))}
  for _, entity_name in ipairs(candidates) do
    local prototype = prototypes.entity[entity_name]
    if prototype and prototype.type == "resource" then
      return {entity_name}
    end
  end
  return nil
end

local function has_generated_chunks(surface)
  for _ in surface.get_chunks() do
    return true
  end
  return false
end

local function apply_to_surface(surface)
  if not surface or not surface.valid then
    return
  end

  local map_gen_settings = surface.map_gen_settings
  local controls = map_gen_settings and map_gen_settings.autoplace_controls
  if type(controls) ~= "table" then
    return
  end

  local map = get_entities_by_control()
  local changed_controls = 0
  local regenerate = {}

  local function mark_regenerate(control_name)
    local entities = entities_for(control_name, map)
    if entities then
      for _, entity_name in ipairs(entities) do
        regenerate[entity_name] = true
      end
    end
  end

  for control_name, control_settings in pairs(controls) do
    if type(control_settings) == "table" and is_resource_control(control_name) then
      local target = target_for(control_name)
      if target ~= nil then
        local dirty = false

        if target == 0 then
          local entities = entities_for(control_name, map)
          if frequency_zero_safe[control_name] and entities then
            if control_settings.frequency ~= 0 then
              control_settings.frequency = 0
              dirty = true
            end

            local expressions = map_gen_settings.property_expression_names
            if type(expressions) ~= "table" then
              expressions = {}
              map_gen_settings.property_expression_names = expressions
            end
            for _, entity_name in ipairs(entities) do
              local probability_key = "entity:" .. entity_name .. ":probability"
              local richness_key = "entity:" .. entity_name .. ":richness"
              if not is_zero_expression(expressions[probability_key]) then
                expressions[probability_key] = "0"
                dirty = true
              end
              if not is_zero_expression(expressions[richness_key]) then
                expressions[richness_key] = "0"
                dirty = true
              end
            end
          elseif control_settings.size ~= 0 then
            control_settings.size = 0
            dirty = true
          end
        else
          local desired_frequency = target / 100
          local current_frequency = control_settings.frequency or 0
          -- 地图生成频率按 32 位浮点保存，从表面读回时可能有 1e-9 级误差。
          if math.abs(current_frequency - desired_frequency) > 1e-6 then
            control_settings.frequency = desired_frequency
            dirty = true
          end
        end

        if dirty then
          changed_controls = changed_controls + 1
          mark_regenerate(control_name)
        end
      end
    end
  end

  if changed_controls == 0 then
    return
  end

  surface.map_gen_settings = map_gen_settings

  local entity_names = {}
  for entity_name in pairs(regenerate) do
    entity_names[#entity_names + 1] = entity_name
  end
  table.sort(entity_names)

  if #entity_names > 0 and has_generated_chunks(surface) then
    for _, entity_name in ipairs(entity_names) do
      for _, entity in pairs(surface.find_entities_filtered{type = {"resource"}, name = entity_name}) do
        entity.destroy()
      end
    end
    surface.regenerate_entity(entity_names)
  end

  log(string.format(
    "lk-resource-zero: 地表 %s 的资源分布已修正 %d 项，重建 %d 种资源",
    surface.name, changed_controls, #entity_names
  ))
end

local function apply_to_all_surfaces()
  for _, surface in pairs(game.surfaces) do
    apply_to_surface(surface)
  end
end

-- 新游戏：on_init 时 game.tick == 0。加这个判断，避免把本模组加入已有存档时改动已有地表。
script.on_init(function()
  if game.tick == 0 then
    apply_to_all_surfaces()
  end
end)

-- 之后新建的地表（包括新星球）。
script.on_event(defines.events.on_surface_created, function(event)
  local surface = game.get_surface(event.surface_index)
  if surface then
    apply_to_surface(surface)
  end
end)
