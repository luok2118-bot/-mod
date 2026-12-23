-- 每台出击机甲关联原前线和阵营。战报只在部署、死亡和移除时变化。
local records = {}
local fields = {"deployed", "alive", "lost", "kills", "nests"}

local function empty()
  local book = {}
  for _, kind in ipairs({"gpt", "claude", "deepseek", "total"}) do
    book[kind] = {deployed = 0, alive = 0, lost = 0, kills = 0, nests = 0}
  end
  return book
end

function records.book(fl, global)
  if global then
    local index = fl.entity.force.index
    storage.reports[index] = storage.reports[index] or empty()
    return storage.reports[index]
  end
  fl.report = fl.report or empty()
  return fl.report
end

local function add(book, model, key, amount)
  book[model][key] = book[model][key] + amount
  book.total[key] = book.total[key] + amount
  book.total.revision = (book.total.revision or 0) + 1
end

local function change(robot, key, amount)
  add(storage.reports[robot.report_force], robot.type, key, amount)
  if robot.report then add(robot.report, robot.type, key, amount) end
end

function records.deploy(robot, fl)
  if robot.report_force or robot.debug_spawn then return end
  records.book(robot, true)
  robot.report_force = robot.entity.force.index
  robot.report = fl and records.book(fl, false)
  change(robot, "deployed", 1)
  change(robot, "alive", 1)
end

function records.retire(robot, died)
  if not robot.report_force then return end
  change(robot, "alive", -1)
  if died then change(robot, "lost", 1) end
  robot.report_force, robot.report = nil, nil
end

function records.kill(event, hostile)
  local cause, victim = event.cause, event.entity
  if not (cause and cause.valid) then return end
  local robot = storage.robots[cause.unit_number]
  if not (robot and robot.report_force) then return end
  local kind = victim.type
  if kind ~= "unit" and kind ~= "unit-spawner" and kind ~= "turret" and kind ~= "spider-unit" then return end
  if not hostile(cause.force, victim.force) then return end
  change(robot, "kills", 1)
  if kind == "unit-spawner" then change(robot, "nests", 1) end
end

function records.merge(event)
  local src, dest = event.source.index, event.destination.index
  local from = storage.reports[src]
  if not from then return end
  local into = storage.reports[dest] or empty()
  for kind, row in pairs(from) do
    for _, key in ipairs(fields) do into[kind][key] = into[kind][key] + row[key] end
  end
  into.total.revision = (into.total.revision or 0) + 1
  storage.reports[src], storage.reports[dest] = nil, into
  for _, robot in pairs(storage.robots) do
    if robot.report_force == src then robot.report_force = dest end
  end
end

return records
