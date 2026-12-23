local upgrades = require("upgrades")
-- 面板附着在原版容器右侧。每位玩家保留独立的视图和控件引用。
local records = require("records")
local capacity = require("capacity")
local sectors = require("sectors")
local panel = {}
local models = {"gpt", "claude", "deepseek"}
local gold, green, red, muted = {1, 0.78, 0.35}, {0.53, 0.95, 0.65}, {1, 0.49, 0.36}, {0.76, 0.80, 0.85}
local colors = {gpt = gold, claude = {1, 0.59, 0.46}, deepseek = {0.49, 0.85, 1}, total = gold}
local fields = {"deployed", "alive", "lost", "kills", "nests"}

local function tr(key, ...)
  return {"pacific-rim.gui-" .. key, ...}
end

local function label(parent, caption, width, color, name)
  local obj = parent.add{type = "label", name = name, caption = caption}
  if width then obj.style.width = width end
  if color then obj.style.font_color = color end
  return obj
end

local function row(parent)
  local flow = parent.add{type = "flow", direction = "horizontal"}
  flow.style.vertical_align = "center"
  flow.style.horizontal_spacing = 5
  return flow
end

local function button(parent, caption, name, key, action, width)
  local obj = parent.add{type = "button", name = name, caption = caption, tags = {frontline = key, action = action}}
  obj.style.width = width
  return obj
end

local function section(parent)
  local frame = parent.add{type = "frame", direction = "vertical"}
  frame.style.horizontally_stretchable = true
  frame.style.padding = 8
  return frame
end

local function model_row(parent, kind, key)
  local line = row(parent)
  local icon = line.add{type = "sprite", sprite = "item/pacific-rim-" .. kind, tooltip = {"item-description.pacific-rim-" .. kind}}
  icon.style.size = 38
  label(line, kind:upper(), 90, colors[kind]).style.font = "default-bold"
  local function adjust(text, suffix, delta)
    local obj = button(line, text, "pr-" .. kind .. suffix, key, "cap", 30)
    obj.tags = {frontline = key, action = "cap", kind = kind, delta = delta}
    obj.tooltip = tr("adjust")
    return obj
  end
  local controls = {}
  controls.minus = adjust("−", "-minus", -1)
  controls.need = label(line, "", 26, nil, "pr-" .. kind .. "-need")
  controls.need.style.horizontal_align = "center"
  controls.plus = adjust("+", "-plus", 1)
  controls.stock = label(line, "", 54, nil, "pr-" .. kind .. "-stock")
  controls.short = label(line, "", 50, nil, "pr-" .. kind .. "-label")
  controls.batch = label(line, "", 54, muted, "pr-" .. kind .. "-batch")
  return controls
end

function panel.build(player, key)
  local root = player.gui.relative.add{type = "frame", direction = "vertical", name = "pacific-rim-frontline-frame",
    caption = tr("title"), anchor = {gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right}}
  root.tags = {frontline = key}
  local view = {units = {}, scores = {}, global = false}
  storage.open_guis[player.index], storage.views[player.index] = root, view
  local header = row(root)
  header.add{type = "sprite", sprite = "item/pacific-rim-frontline"}.style.size = 42
  local status = header.add{type = "flow", direction = "vertical"}
  view.status = label(status, "", 306, gold, "pr-status-label")
  view.status.style.font = "default-bold"
  view.progress = status.add{type = "progressbar", name = "pr-progress", value = 0}
  view.progress.style.width = 306
  view.percent = label(header, "", 48, muted)
  local policy = row(root)
  view.strength = label(policy, "", 195, gold, "pr-strength")
  view.strength.tooltip = tr("capacity-hint")
  view.zone = button(policy, "", "pr-zone", key, "zone", 210)
  view.zone.tooltip = tr("zone-hint")
  local orders = section(root)
  local titles = row(orders)
  label(titles, tr("model"), 138, muted)
  label(titles, tr("next"), 96, gold)
  label(titles, tr("stock"), 54, muted)
  label(titles, tr("short"), 50, muted)
  label(titles, tr("batch"), 54, muted)
  for _, kind in ipairs(models) do view.units[kind] = model_row(orders, kind, key) end
  local actions = row(orders)
  view.count = label(actions, "", 194, gold)
  button(actions, tr("modules"), "pr-modules", key, "modules", 212)
  view.research = label(root, "", 404, muted, "pr-research")
  view.research.tooltip = tr("research-hint")
  local report = section(root)
  local head = row(report)
  view.title = label(head, "", 252, gold, "pr-report-title")
  view.title.style.font = "default-bold"
  view.title.tooltip = tr("report-hint")
  view.scope = button(head, "", "pr-scope", key, "scope", 154)
  local grid = report.add{type = "table", column_count = 6}
  grid.style.horizontal_spacing = 5
  label(grid, tr("model"), 92, muted)
  for _, field in ipairs(fields) do label(grid, tr(field), 58, muted) end
  for _, kind in ipairs({"gpt", "claude", "deepseek", "total"}) do
    label(grid, kind == "total" and tr("total") or kind:upper(), 92, colors[kind])
    view.scores[kind] = {}
    for _, field in ipairs(fields) do
      local color = field == "alive" and green or field == "lost" and red or nil
      view.scores[kind][field] = label(grid, "", 58, color, "pr-" .. kind .. "-" .. field)
    end
  end
  local footer = row(root)
  view.ratio = label(footer, "", 310, gold, "pr-ratio")
  view.ratio.tooltip = tr("report-hint")
  button(footer, tr("close"), "pr-close-button", key, "close", 92)
end

function panel.refresh(view, fl, counts)
  local force = fl.entity.force
  local used, limit = capacity.used(force), capacity.limit(force)
  if view.used ~= used or view.limit ~= limit then
    view.strength.caption = tr("strength", used, limit == 0 and "∞" or limit)
    view.strength.style.font_color = limit ~= 0 and used >= limit and red or gold
    view.used, view.limit = used, limit
  end
  local mode = fl.zone.mode
  if view.mode ~= mode then
    local r = sectors.radii[mode]
    view.zone.caption = r == 0 and tr("global-mode") or mode == 1 and tr("guard", r) or tr("sweep", r)
    view.mode = mode
  end
  local state = fl.state
  if state == "capacity" and fl.batch and limit > 0 then
    local count = 0
    for _, stack in ipairs(fl.batch) do count = count + stack.count end
    if count > limit then state = "oversize" end
  end
  local core = fl.core and fl.core.valid and fl.core
  if fl.batch and not fl.finished and not (core and core.energy > 0) then state = "unpowered" end
  if state ~= view.state then
    local color = (state == "blocked" or state == "unpowered") and red or state == "deploying" and green or gold
    view.status.caption, view.status.style.font_color = tr("state-" .. state), color
    view.progress.style.color = color
    view.state = state
  end
  local progress = fl.finished and 1 or (core and core.crafting_progress or 0)
  if progress ~= view.last_progress then
    view.progress.value, view.last_progress = progress, progress
    view.percent.caption = math.floor(progress * 100) .. "%"
  end
  local current, total = {}, 0
  for _, stack in ipairs(fl.batch or {}) do current[stack.name] = (current[stack.name] or 0) + stack.count end
  for _, kind in ipairs(models) do
    local r, item, need = view.units[kind], "pacific-rim-" .. kind, fl.caps[kind]
    total = total + need
    local stock, batch = counts[item] or 0, fl.batch and (current[item] or 0) or false
    if need ~= r.last_need or stock ~= r.last_stock then
      r.need.caption, r.stock.caption = tostring(need), tostring(stock)
      r.minus.enabled, r.plus.enabled = need > 0, need < 50
      r.short.caption = stock < need and tostring(need - stock) or "—"
      r.short.style.font_color = stock < need and red or green
      r.last_need, r.last_stock = need, stock
    end
    if batch ~= r.last_batch then
      r.batch.caption, r.last_batch = batch and tostring(batch) or "—", batch
    end
  end
  if total ~= view.total then view.count.caption, view.total = tr("squad", total), total end
  local weapon, chassis = upgrades.levels(fl.entity.force)
  if weapon ~= view.weapon or chassis ~= view.chassis then
    view.research.caption = tr("research", weapon, chassis)
    view.weapon, view.chassis = weapon, chassis
  end
  local book = records.book(fl, view.global)
  -- 区分切换战报与当前战报内容变化，空闲时不触碰表格控件。
  if view.book == book and view.revision == book.total.revision then return end
  if view.book ~= book then
    view.title.caption = tr(view.global and "force" or "local")
    view.scope.caption = tr(view.global and "show-local" or "show-force")
  end
  view.book, view.revision = book, book.total.revision
  for kind, scores in pairs(view.scores) do
    for field, widget in pairs(scores) do
      local n = book[kind][field]
      widget.caption = n >= 100000 and string.format("%.1fk", n / 1000) or tostring(n)
      widget.tooltip = tostring(n)
    end
  end
  local t = book.total
  view.ratio.caption = tr("ratio", t.lost > 0 and string.format("%.2f", t.kills / t.lost) or "—",
    t.deployed > 0 and string.format("%.1f%%", 100 * t.lost / t.deployed) or "—")
end

return panel
