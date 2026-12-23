-- 数据和运行时共用同一份顺序。每条路线可独立研究，每两个阶段完成一轮。
local upgrades = {}
upgrades.branches = {
  {"impact-i", "cycle-i", "impact-ii", "cycle-ii"},
  {"armor-i", "drive-i", "armor-ii", "drive-ii"},
}
local cycles = {gpt = {28, 24}, claude = {5, 4}, deepseek = {72, 60}}

function upgrades.levels(force)
  local tech = force.technologies
  local function level(branch)
    for i, id in ipairs(branch) do
      local node = tech["pacific-rim-" .. id]
      if not (node and node.researched) then return i - 1 end
    end
    return #branch
  end
  return level(upgrades.branches[1]), level(upgrades.branches[2])
end

function upgrades.name(model, weapon, chassis)
  local name = "pacific-rim-" .. model .. "-mech"
  if weapon == 0 and chassis == 0 then return name end
  return name .. "-w" .. weapon .. "-c" .. chassis
end

function upgrades.stats(model, base, weapon, chassis)
  local result = {}
  for key, value in pairs(base) do result[key] = value end
  local armor = math.ceil(chassis / 2)
  result.health = math.floor(base.health * (100 + 15 * armor) / 100 + 0.5)
  result.percent, result.acid = base.percent + 5 * armor, base.acid + 5 * armor
  result.speed = base.speed * (1 + 0.10 * math.floor(chassis / 2))
  result.damage = base.damage * (1 + 0.15 * math.ceil(weapon / 2))
  result.cooldown = cycles[model][math.floor(weapon / 2)] or base.cooldown
  return result
end

return upgrades
