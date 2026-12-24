-- 只有玩家主动请求才采样。每人仅记录自己阵营的一队，按秒写入发起者的本地文件。
local trace = {}
local function xy(pos)
  if not pos then return "-" end
  return ("%.2f,%.2f"):format(pos.x,pos.y)
end

local function ref(e)
  if not (e and e.valid) then return "-" end
  return (e.unit_number or "?").."@"..xy(e.position)
end

local function write(job, tick, text, append)
  helpers.write_file(job.file, (tick-job.start).." "..text.."\n", append, job.player)
end

local function snapshot(job, tick)
  local squad = storage.squads[job.key]
  if not squad then return false end
  local f = squad.formation or {}
  local slots = {}
  for _,s in ipairs(f.slots or {}) do slots[s.key] = s end
  local mode = squad.battle and "combat" or squad.sleeping and "idle" or
    squad.searching and "search" or f.reform_at and "split" or f.assault and "assault" or "march"
  local lines = {table.concat({"squad",job.key, mode, "zone",squad.zone.mode,
    "target",ref(squad.target),"guide",f.guide or "-", "leader",ref(squad.leader),
    "width",f.width or "-", "waiting",f.waiting or 0,
    "noProgress", tick-(squad.progress_tick or tick), "focus",ref(squad.battle and squad.battle.focus)}, " ")}
  for id in pairs(squad.members) do
    local r = storage.robots[id]
    if r and r.entity.valid then
      local e, nav = r.entity, r.nav or {}
      local ai = e.commandable
      local cmd = ai and ai.command
      local w=r.watch or {}
      local state = r.clearing and "clear" or r.flight and "flight" or slots[id] and slots[id].waiting and "wait" or nav.attack and "fire"
        or nav.station and "follow" or nav.request and "request" or nav.retry and "retry"
        or nav.waypoints and (nav.local_route and "astar" or "native") or nav.goal and "direct" or "hold"
      lines[#lines+1] = table.concat({"unit",ref(e),r.type,state,"cmd",cmd and cmd.type or "-",
        "target",ref(nav.target),"goal",xy(nav.goal),"age",tick-(nav.progress or tick),
        "waypoint",nav.cursor or 0,nav.waypoints and #nav.waypoints or 0,
        "request",nav.request or "-", "attempt",nav.attempt or 0,"failed",nav.failed and 1 or 0,
        "still",tick-(w.moved or tick),"localAge",tick-(w.since or tick),"escape",w.rounds or 0,
        "cell",r.cell or "-","solo",r.solo and 1 or 0,"boost",r.boost or 0,
        "obstacle",r.obstacle or "-","crossed",r.crossing and r.crossing.cursor or 0,
        "airTicks",r.flight and r.flight.duration or 0,"flight",r.flight_result or "-","landing",xy(r.flight and r.flight.to)}, " ")
    end
  end
  write(job,tick,table.concat(lines,"\n"),true)
  return true
end

function trace.begin(event)
  if not event.player_index then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  local jobs = storage.traces or {}
  local current = jobs[player.index]
  if current then
    jobs[player.index] = nil
    player.print({"pacific-rim.trace-done",current.file})
    return
  end
  local selected = player.selected
  local robot = selected and selected.valid and selected.force == player.force and storage.robots[selected.unit_number]
  if not robot then
    local best = 64*64
    local p = player.position
    for _, r in pairs(storage.robots) do
      local e = r.entity
      if e.valid and e.surface == player.surface and e.force == player.force then
        local pos = e.position
        local d = (p.x-pos.x)^2+(p.y-pos.y)^2
        if d < best then best,robot = d,r end
      end
    end
  end
  if not robot or not storage.squads[robot.squad_key] then
    player.print({"pacific-rim.trace-missing"})
    return
  end
  local tick, key = game.tick, robot.squad_key
  local job = {player=player.index, key=key, start=tick, file="pacific-rim-path-"..tick.."-"..key..".txt"}
  jobs[player.index], storage.traces = job, jobs
  write(job,tick,table.concat({"pacific-rim",script.active_mods[script.mod_name],"tick",tick,
    "surface",robot.entity.surface.index,"selected",robot.entity.unit_number}," "),false)
  snapshot(job,tick)
  player.print({"pacific-rim.trace-start",job.file})
end

function trace.step(tick)
  for index,job in pairs(storage.traces) do
    if (tick-job.start)%60==0 then
      local player = game.get_player(index)
      if not player or not player.connected then
        storage.traces[index] = nil
      elseif not snapshot(job,tick) or tick-job.start>=4200 then
        write(job,tick,"end",true)
        player.print({"pacific-rim.trace-done",job.file})
        storage.traces[index] = nil
      end
    end
  end
  if not next(storage.traces) then storage.traces = nil end
end

function trace.event(event, key, is_path)
  local r = storage.robots[key]
  if not r then return end
  for _,job in pairs(storage.traces) do
    if r.squad_key==job.key then
      local line
      if is_path then
        local block = "-"
        for _,waypoint in ipairs(event.path or {}) do
          if waypoint.needs_destroy_to_reach then block=xy(waypoint.position) break end
        end
        line=table.concat({"path",key,event.id,"length",event.path and #event.path or 0,
          "busy",event.try_again_later and 1 or 0, "obstacle",block}," ")
      else
        line=table.concat({"command",key,"result",event.result,"distracted",event.was_distracted and 1 or 0}," ")
      end
      write(job,event.tick,line,true)
    end
  end
end

return trace
