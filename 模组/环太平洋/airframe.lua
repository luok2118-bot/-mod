-- 地面 unit 和空中 combat-robot 只在同一位置交接。任务、编队和战报属于
-- 同一条机甲记录。两端的引擎编号不同，切换必须在编队遍历之外完成。
local airframe = {}

function airframe.swap(robot,squad,f,airborne)
  local old=robot.entity
  local e=old.surface.create_entity{
    name=airborne and f.ground.."-air" or f.ground, position=old.position,
    force=old.force,quality=old.quality,create_build_effect_smoke=false,
    snap_to_grid=false,raise_built=false,move_stuck_players=false,preserve_ghosts_and_corpses=true,
  }
  if not e then return end
  e.health=old.health
  e.destructible=old.destructible
  if not airborne then
    e.orientation=f.heading
    e.speed=robot.cruise
    e.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
  end
  local lead=squad and squad.leader==old
  local id,key=old.unit_number,e.unit_number
  if not old.destroy() then e.destroy() return end
  storage.robots[id],storage.robots[key]=nil,robot
  storage.flights[id],storage.flights[key]=nil,f
  if robot.slot then
    local bin=storage.rotation.robots[robot.slot]
    bin[id],bin[key]=nil,true
  end
  robot.entity,f.id,f.airborne=e,key,airborne
  if squad then
    squad.members[id],squad.members[key]=nil,true
    if lead then squad.leader=e end
    if squad.landing==id then squad.landing=key end
    local form=squad.formation
    if form then
      if form.guide==id then form.guide=key end
      for _,slot in ipairs(form.slots) do
        if slot.key==id then slot.key=key break end
      end
      if form.gates then form.gates[id]=nil end
      if form.team_of then squad.formation=nil end
    end
    if squad.cells and squad.cells[id] then
      squad.cells[key],squad.cells[id]=squad.cells[id],nil
      for member in pairs(squad.members) do
        local mate=storage.robots[member]
        if mate and mate.cell==id then mate.cell=key end
      end
    end
    for _,hit in pairs(squad.incoming or {}) do
      if hit.victim==id then hit.victim=key end
    end
  end
  return e
end

-- 空中无地形碰撞。落点检查一律使用原底盘的足迹、碰撞掩码和阵营。
function airframe.footprint(f,e)
  return {name=f.ground,prototype=prototypes.entity[f.ground],position=f.from,
    force=e.force,surface=e.surface}
end

return airframe
