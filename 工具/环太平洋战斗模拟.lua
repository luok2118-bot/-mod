-- 在仓库根目录使用 Lua 5.4。普通品质、无科技加成，按 60 tick/s 模拟正面接敌。
-- 原版基线和减伤规则参考 https://wiki.factorio.com/Enemies 与 https://wiki.factorio.com/Damage
-- 不模拟碰撞、仇恨、绕路或溅射。火箭飞行时间按每秒 30 格估算，目标先死则落空。
local current = dofile("模组/环太平洋/prototypes/balance.lua")
local previous = {
  gpt = {health = 350, speed = 0.22, range = 1, cooldown = 35, damage = 1},
  claude = {health = 200, speed = 0.20, range = 18, cooldown = 6, damage = 1},
  deepseek = {health = 150, speed = 0.18, range = 36, cooldown = 60, damage = 1},
}
local raw = {gpt = 15, claude = 5, deepseek = 200}
local targets = {
  {name = "中型", health = 75, armor = 4, blast = 0, hit = 15, cooldown = 35, speed = 0.24, range = 1, regen = 0.6},
  {name = "大型", health = 375, armor = 8, blast = 0, hit = 30, cooldown = 35, speed = 0.23, range = 1.5, regen = 1.2},
  {name = "巨型", health = 3000, armor = 12, blast = 12, hit = 90, cooldown = 50, speed = 0.30, range = 1.5, regen = 6},
}

local function effective(hit, flat, pct)
  local reduced = hit > flat + 1 and hit - flat or 1 / (flat - hit + 2)
  return reduced * (1 - pct / 100)
end

local function strike(model, stats, enemy)
  return effective(raw[model] * stats.damage, model == "deepseek" and enemy.blast or enemy.armor, 10)
end

local function dps(model, stats, enemy)
  return strike(model, stats, enemy) * 60 / stats.cooldown
end

local function bites(stats, enemy)
  return math.ceil(stats.health / effective(enemy.hit, stats.physical or 0, stats.percent or 0))
end

local models = {"gpt", "claude", "deepseek"}
for _, model in ipairs(models) do
  for _, enemy in ipairs(targets) do
    print(("%s 对%s撕咬虫，持续命中秒伤 %.1f → %.1f，致死所需撕咬 %d → %d 次"):format(
      model, enemy.name, dps(model, previous[model], enemy), dps(model, current[model], enemy),
      bites(previous[model], enemy), bites(current[model], enemy)))
  end
end

-- 一维战线。每个单位攻击最近的对手，同一 tick 的伤害一起结算，允许齐射溢出。
local function fight(config, counts, enemy, number)
  local allies, swarm, projectiles = {}, {}, {}
  for i, model in ipairs(models) do
    for n = 1, counts[i] do
      local stats = config[model]
      allies[#allies + 1] = {model = model, stats = stats, hp = stats.health, x = -(i - 1) * 2, ready = 0}
    end
  end
  for n = 1, number do
    swarm[n] = {hp = enemy.health, x = 30 + (n - 1) * 1.25, ready = 0}
  end
  local function front(side, direction)
    local first, count = nil, 0
    for _, unit in ipairs(side) do
      if unit.hp > 0 then
        count = count + 1
        if not first or direction * (unit.x - first.x) > 0 then first = unit end
      end
    end
    return first, count
  end
  for tick = 0, 3600 do
    local lead, alive = front(allies, 1)
    local target, left = front(swarm, -1)
    if not lead or not target or tick == 3600 then
      return ("%.2f 秒，剩余 %d 台 / %d 只"):format(tick / 60, alive, left)
    end
    local function hit(delay, victim, amount)
      local t = tick + delay
      local bucket = projectiles[t] or {}
      bucket[victim] = (bucket[victim] or 0) + amount
      projectiles[t] = bucket
    end
    local ax, bx = lead.x, target.x
    for _, unit in ipairs(allies) do
      if unit.hp > 0 then
        local stats = unit.stats
        local distance = bx - unit.x
        if distance > stats.range then
          unit.x = unit.x + stats.speed
        elseif tick >= unit.ready then
          local flight = unit.model == "deepseek" and math.ceil(math.max(distance, 0) * 2) or 0
          hit(flight, target, strike(unit.model, stats, enemy))
          unit.ready = tick + stats.cooldown
        end
      end
    end
    for _, bug in ipairs(swarm) do
      if bug.hp > 0 then
        bug.hp = math.min(enemy.health, bug.hp + enemy.regen / 60)
        if bug.x - ax > enemy.range then
          bug.x = bug.x - enemy.speed
        elseif tick >= bug.ready then
          hit(0, lead, effective(enemy.hit, lead.stats.physical or 0, lead.stats.percent or 0))
          bug.ready = tick + enemy.cooldown
        end
      end
    end
    for victim, amount in pairs(projectiles[tick] or {}) do victim.hp = victim.hp - amount end
    projectiles[tick] = nil
  end
end

for _, wave in ipairs({{1, 30}, {2, 12}, {2, 24}, {3, 3}}) do
  local enemy, number = targets[wave[1]], wave[2]
  print(("默认 4/3/3 对 %d 只%s撕咬虫"):format(number, enemy.name))
  print("  0.3.8", fight(previous, {4, 3, 3}, enemy, number))
  print("  当前版", fight(current, {4, 3, 3}, enemy, number))
end
