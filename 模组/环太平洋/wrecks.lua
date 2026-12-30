-- 爆炸由死亡事件触发，保留原版残骸及其随机外观、建造清除和自然过期机制。
local wrecks = {}
local models = {}
local upgrades = require("upgrades")
for _, kind in ipairs({"gpt", "claude", "deepseek"}) do
  for w = 0, #upgrades.branches[1] do
    for c = 0, #upgrades.branches[2] do models[upgrades.name(kind, w, c)] = kind end
  end
end
models["pacific-rim-frontline"] = "frontline"

function wrecks.after_death(event)
  local kind = models[(event.prototype.name:gsub("%-air$",""))]
  if not kind then return end
  local id, tick = event.surface_index, event.tick
  local surface = game.surfaces[id]
  if not (surface and surface.valid) then return end
  local all = storage.debris
  all[id] = all[id] or {}
  local bucket = kind == "frontline" and "building" or "unit"
  local state = all[id][bucket] or {blasts = {}, next_blast = 1, remains = {}, next_wreck = 1}
  all[id][bucket] = state
  -- 以动画实际时长为滑动窗口。机库和机甲独立限额，避免相互挤占。
  local building = bucket == "building"
  local slot = state.next_blast
  if (state.blasts[slot] or 0) <= tick then
    surface.create_entity{name = "pacific-rim-" .. kind .. "-explosion", position = event.position}
    state.blasts[slot] = tick + (building and 128 or 80)
    state.next_blast = slot % (building and 16 or 96) + 1
  end
  for _, corpse in pairs(event.corpses) do
    if corpse.valid and corpse.name == "pacific-rim-" .. kind .. "-remnants" then
      local i = state.next_wreck
      local old = state.remains[i]
      if old and old.valid then old.destroy() end
      state.remains[i] = corpse
      state.next_wreck = i % (building and 64 or 384) + 1
    end
  end
end
return wrecks
