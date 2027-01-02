-- LK资源分布自定义（data-final-fixes）
--
-- 启动设置里填的是“分布情况”百分比：
--   -1      不覆盖
--    0      关闭资源生成
--    1~600  自定义频率（大于 0 小于 1 时按 1% 处理）
--
-- 这一阶段修改星球/地图预设的默认值，让新建游戏的预览和初始地图按自定义值生成。
-- control.lua 还会在开新游戏时再检查一次，防止原版创建界面把非原版数值重置成滑块档位。
--
-- 关于 0：
--   Factorio 2.1 把资源频率直接设为 0 时，部分生成表达式会算出 NaN 并崩溃。
--   所以对能安全设 0 的资源同时覆盖 entity:<资源>:probability / richness 为 0；
--   对太空时代里频率还被地形/装饰公式引用的资源（钨矿、方解石、硫酸喷泉、
--   玄冥星三种资源），改为“大小 = 0”关闭，效果同样是不生成矿脉。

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

-- 地图生成控制名 → 真正生成资源的实体原型名。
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

-- 可以直接把频率设为 0 的控制项（不会让其它地形/装饰生成公式崩溃）。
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

local MIN_POSITIVE_PERCENT = 1
local MAX_PERCENT = 600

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
local active_individual = false
for _, setting_name in pairs(known_setting_by_control) do
  if read_setting(setting_name) >= 0 then
    active_individual = true
    break
  end
end
if global_target == nil and not active_individual then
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
  local control = data.raw["autoplace-control"][control_name]
  return type(control) == "table" and control.category == "resource"
end

-- 建立 控制名 → 资源实体 映射。
local entities_by_control = {}
local function add_entity(control_name, entity_name)
  if type(control_name) ~= "string" or type(entity_name) ~= "string" then
    return
  end
  local set = entities_by_control[control_name]
  if not set then
    set = {}
    entities_by_control[control_name] = set
  end
  set[entity_name] = true
end

for control_name, entities in pairs(known_entities) do
  for _, entity_name in ipairs(entities) do
    add_entity(control_name, entity_name)
  end
end

for entity_name, prototype in pairs(data.raw.resource or {}) do
  local autoplace = prototype.autoplace
  if type(autoplace) == "table" then
    add_entity(autoplace.control, entity_name)
    for _, key in ipairs({"probability_expression", "richness_expression"}) do
      local expression = autoplace[key]
      if type(expression) == "string" then
        for control_name in expression:gmatch("control:([%w_%-]+):") do
          add_entity(control_name, entity_name)
        end
      end
    end
  end
end

local function entities_for(control_name)
  local set = entities_by_control[control_name]
  if set then
    local list = {}
    for entity_name in pairs(set) do
      if data.raw.resource[entity_name] then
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
    if data.raw.resource[entity_name] then
      return {entity_name}
    end
  end
  return nil
end

local function set_zero_expression(holder, entity_name)
  if type(holder.property_expression_names) ~= "table" then
    holder.property_expression_names = {}
  end
  holder.property_expression_names["entity:" .. entity_name .. ":probability"] = "0"
  holder.property_expression_names["entity:" .. entity_name .. ":richness"] = "0"
end

-- 把自定义值写进一个控制项。返回 "custom" / "frequency_zero" / "size_zero"。
local function apply_target(holder, control_name, control_settings, target, write_zero_expressions)
  if target == 0 then
    local entities = entities_for(control_name)
    if frequency_zero_safe[control_name] and entities then
      control_settings.frequency = 0
      if write_zero_expressions then
        for _, entity_name in ipairs(entities) do
          set_zero_expression(holder, entity_name)
        end
      end
      return "frequency_zero"
    end

    control_settings.size = 0
    return "size_zero"
  end

  control_settings.frequency = target / 100
  return "custom"
end

local counts = {custom = 0, frequency_zero = 0, size_zero = 0}
local patched_planets = 0
local patched_presets = 0

-- 1) 各星球的默认地图生成设置
for _, planet in pairs(data.raw.planet or {}) do
  local map_gen_settings = planet.map_gen_settings
  if type(map_gen_settings) == "table" and type(map_gen_settings.autoplace_controls) == "table" then
    local changed = false
    for control_name, control_settings in pairs(map_gen_settings.autoplace_controls) do
      if is_resource_control(control_name) and type(control_settings) == "table" then
        local target = target_for(control_name)
        if target ~= nil then
          local mode = apply_target(map_gen_settings, control_name, control_settings, target, true)
          counts[mode] = counts[mode] + 1
          changed = true
        end
      end
    end
    if changed then
      patched_planets = patched_planets + 1
    end
  end
end

-- 2) 地图生成预设。
-- 太空时代里预设只改瑙维斯；这里只处理瑙维斯存在的资源控制项，
-- 避免把祝融星的煤（实体名 coal）误加到瑙维斯预设里。
local nauvis_targets = {}
local nauvis = data.raw.planet and data.raw.planet["nauvis"]
if nauvis and type(nauvis.map_gen_settings) == "table" and type(nauvis.map_gen_settings.autoplace_controls) == "table" then
  for control_name in pairs(nauvis.map_gen_settings.autoplace_controls) do
    if is_resource_control(control_name) then
      local target = target_for(control_name)
      if target ~= nil then
        nauvis_targets[control_name] = target
      end
    end
  end
end

local function patch_preset_basic_settings(basic_settings)
  if type(basic_settings) ~= "table" then
    return false
  end

  local changed = false
  local controls = basic_settings.autoplace_controls
  if type(controls) == "table" then
    for control_name, control_settings in pairs(controls) do
      local target = nauvis_targets[control_name]
      if target ~= nil and type(control_settings) == "table" then
        -- 预设里已经显式写出的控制项，套用同样的自定义值。
        if target == 0 then
          if frequency_zero_safe[control_name] and entities_for(control_name) then
            control_settings.frequency = 0
          else
            control_settings.size = 0
          end
        else
          control_settings.frequency = target / 100
        end
        changed = true
      end
    end
  end

  -- 只有预设本来就带 property_expression_names 时，才补上 0 覆盖；
  -- 否则它会继承星球设置，不需要也不能凭空新增这个字段（可能重置其它地形覆盖）。
  if type(basic_settings.property_expression_names) == "table" then
    for control_name, target in pairs(nauvis_targets) do
      if target == 0 and frequency_zero_safe[control_name] then
        local entities = entities_for(control_name)
        if entities then
          for _, entity_name in ipairs(entities) do
            set_zero_expression(basic_settings, entity_name)
          end
          changed = true
        end
      end
    end
  end

  return changed
end

local preset_holders = data.raw["map-gen-presets"]
if type(preset_holders) == "table" then
  for _, holder in pairs(preset_holders) do
    if type(holder) == "table" then
      for _, preset in pairs(holder) do
        if type(preset) == "table" and type(preset.basic_settings) == "table" then
          if patch_preset_basic_settings(preset.basic_settings) then
            patched_presets = patched_presets + 1
          end
        end
      end
    end
  end
end

log(string.format(
  "lk-resource-zero: 资源分布已应用（自定义 %d 项，频率=0 %d 项，大小=0 %d 项；星球 %d 个，地图预设 %d 个）",
  counts.custom, counts.frequency_zero, counts.size_zero, patched_planets, patched_presets
))
