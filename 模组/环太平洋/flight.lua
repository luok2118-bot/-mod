-- 只跨越真实障碍，空中时间由实际航程决定。保留原实体、受击判定和战报，直到触地复查通过才提交位置。
local ground = require("ground")
local mobility = require("mobility")
local damage = require("damage")
local lighting = require("lighting")
local flight = {}
local WINDUP, HALF, COOLDOWN = 12,32,60
local prefix = "pacific-rim-jump-"

local function safe(robot,squad,tick)
  local e = robot.entity
  local nav = robot.nav
  if not (squad and squad.target and squad.target.valid) or robot.engaged or squad.sleeping
    or squad.searching or squad.revision~=squad.zone.revision or robot.braced
    or (nav and nav.attack) or tick<(robot.combat_until or 0) then return false end
  -- 当前武器、受击冷却和起飞点附近的真实威胁决定禁飞。远岸守军不能封锁整片水面。
  local hostiles = {}
  for _,force in pairs(game.forces) do
    if force~=e.force and not e.force.get_friend(force) and not e.force.get_cease_fire(force) then
      hostiles[#hostiles+1]=force
    end
  end
  if #hostiles==0 then return true end
  return e.surface.count_entities_filtered{position=e.position,radius=12,force=hostiles,limit=1,
    type={"unit","spider-unit","turret","ammo-turret","electric-turret",
      "fluid-turret","character","spider-vehicle","car"}}==0
end

local function cloud(e,name,pos,duration)
  return rendering.draw_animation{surface=e.surface,animation=prefix..name,render_layer="smoke",
    target=pos,animation_frame=0,animation_speed=1,time_to_live=duration}
end

local function draw(f,e,frame)
  local finish=f.duration-1-frame
  local ramp=math.min(frame,finish,HALF-1)
  local v=ramp/(HALF-1)
  local h=math.min(3.6,2.1+.065*f.distance)*v*(2-v)
  -- 首尾各 32 帧加减速，巡航段匀速。喷焰保持完整循环，姿态只在高空帧间微动。
  local t=(frame-ramp+.5*ramp*v)/(f.duration-HALF)
  if finish<HALF-1 then t=1-.5*finish*v/(f.duration-HALF) end
  local pose=ramp
  if frame>=HALF and finish>=HALF then
    local cycles=math.floor((f.duration-63)/40+.5)
    pose=31-math.floor(1.5*(1-math.cos(2*math.pi*cycles*(frame-31)/(f.duration-63)))+.5)
  end
  local x,y = f.from.x+f.dx*t, f.from.y+f.dy*t
  local pos = {x=x,y=y-h}
  local function layer(key,suffix,point,level,stream)
    local obj = f.layers[key]
    local index = stream and frame%64 or pose
    if obj and obj.valid then
      obj.target, obj.animation_frame = point,index
    else
      obj=rendering.draw_animation{surface=e.surface,animation=stream and prefix.."exhaust" or f.name..suffix,target=point,
        render_layer=level,animation_frame=index,animation_speed=0,time_to_live=f.duration+2}
      f.layers[key]=obj
    end
    return obj
  end
  local shadow = layer("shadow","-shadow",{x=x+h*.72,y=y+h*.2},"lower-object-above-shadow")
  local opacity=1-h*.17
  shadow.color={r=opacity,g=opacity,b=opacity,a=opacity}
  -- 与机体渲染器共用屈膝曲线和相机投影，喷流从左右脚各自的喷嘴出发。
  v=pose/31
  local fold=v*v*(3-2*v)
  for _,side in ipairs({-1,1}) do
    local a=side*f.ankle
    local b=-side*4-(12+side*6)*fold-5-5*math.sin(.13*fold)
    local z=(15+5*side)*fold+7-5*math.cos(.13*fold)
    local nozzle={x=pos.x+(f.cos*a+f.sin*b)*.75/32,
      y=pos.y+(.64*(f.sin*a-f.cos*b)-.768375*z)*.75/32}
    layer(side,"",nozzle,"smoke",true)
  end
  layer("body","",pos,"air-object")
  layer("fire","-light",pos,"light-effect")
  local light=f.layers.light
  if light and light.valid then
    light.target,light.intensity={x=x,y=y},.76-.16*h+.05*math.cos(frame*2.4)
  else
    f.layers.light=rendering.draw_light{sprite="pacific-rim-pool-light",target=f.from,
      surface=e.surface,color={r=1,g=.5,b=.16},intensity=.82,scale=.62,time_to_live=f.duration+2}
  end
end

local function clear(id,robot,f,landed)
  for _,obj in pairs(f.layers) do if obj.valid then obj.destroy() end end
  if not landed and f.wash.valid then f.wash.destroy() end
  storage.flights[id]=nil
  if robot then
    robot.flight,robot.next_visual,robot.watch=nil,0,nil
    if not landed then robot.flight_result="abort" end
  end
end

function flight.cancel(robot)
  local f=robot.flight
  if f then clear(f.id,robot,f,false) end
end

function flight.reset()
  for id,f in pairs(storage.flights or {}) do clear(id,storage.robots[id],f,false) end
  storage.flights={}
end

local function plan_taken(plan, q)
  for _, u in pairs(plan.used or {}) do
    if (q.x-u.x)^2+(q.y-u.y)^2 < 6.25 then return true end
  end
  return false
end

local function plan_valid(plan, squad, e, goal, tick)
  return plan and plan.surface == e.surface.index and plan.target == squad.target
    and tick - plan.tick <= 900
    and (plan.goal.x-goal.x)^2 + (plan.goal.y-goal.y)^2 <= .04
end

function flight.try(robot,squad,tick,goal,block)
  local e=robot.entity
  local p=e.position
  local w=robot.watch
  if not (w and w.obstructed and tick-w.obstructed>=60) or robot.flight
    or tick<(robot.jump_after or 0)
    or not safe(robot,squad,tick) then
    robot.crossing=nil
    return false
  end
  local function reserved(q)
    for _,other in pairs(storage.flights) do
      if other.surface==e.surface.index and (q.x-other.to.x)^2+(q.y-other.to.y)^2<6.25 then return true end
    end
    return false
  end
  -- 同一小队共用越障方案：首个受阻成员确定共同落点区域，其余成员分配到相邻落位。
  local plan=squad.crossing
  if not plan_valid(plan,squad,e,goal,tick) then
    plan,squad.crossing=nil,nil
  end
  local q,probe
  if plan then
    local id=e.unit_number
    q=plan.used[id]
    if not q then
      local function taken(candidate)
        return reserved(candidate) or plan_taken(plan,candidate)
      end
      q=ground.slot(e,plan.q,goal,taken)
      if not q then
        q,probe=ground.landing(e,goal,taken,robot.previous_jump,robot.crossing,block)
      end
      if q then plan.used[id]=q end
    end
  else
    q,probe=ground.landing(e,goal,reserved,robot.previous_jump,robot.crossing,block)
    if q then
      plan={surface=e.surface.index,target=squad.target,goal={x=goal.x,y=goal.y},
        q=q,from={x=p.x,y=p.y},tick=tick,used={[e.unit_number]=q}}
      squad.crossing=plan
    end
  end
  robot.crossing=probe
  if not q then
    robot.flight_result=probe and "survey" or "no-landing"
    return false
  end
  local dx,dy=q.x-p.x,q.y-p.y
  local dir=math.floor((math.atan2 or math.atan)(dx,-dy)*32/math.pi+.5)%64
  local heading=dir*math.pi/32
  local angle=(math.atan2 or math.atan)(math.sin(heading)*.64,math.cos(heading))
  mobility.stop(robot)
  lighting.clear(robot)
  damage.clear(robot)
  local f={id=e.unit_number,from=p,to=q,start=tick,surface=e.surface.index,target=squad.target,
    ankle=robot.type=="gpt" and 25 or 23,cos=math.cos(angle),sin=math.sin(angle),
    dx=dx,dy=dy,distance=math.sqrt(dx*dx+dy*dy),name=prefix..robot.type.."-"..dir,layers={}}
  f.duration=math.max(HALF*2,math.ceil(f.distance/.16))
  robot.flight,storage.flights[f.id]=f,f
  robot.jump_after,robot.flight_result=tick+120,"lift"
  f.wash=cloud(e,"wash",p,f.duration+48)
  e.surface.play_sound{path=prefix.."lift",position=p}
  return true
end

function flight.step(tick)
  for id,f in pairs(storage.flights) do
    local robot=storage.robots[id]
    local squad=robot and storage.squads[robot.squad_key]
    local e=robot and robot.entity
    local frame=tick-f.start-WINDUP
    if not (squad and squad.members[id] and e and e.valid and e.surface.index==f.surface)
      or squad.target~=f.target or (e.position.x-f.from.x)^2+(e.position.y-f.from.y)^2>.25
      or not safe(robot,squad,tick) then
      clear(id,robot,f,false)
    elseif frame>=f.duration then
      local ok=ground.recheck(e,f.to) and e.teleport(f.to,nil,false,false,defines.build_check_type.script)
      clear(id,robot,f,ok)
      if ok then
        robot.jump_after,robot.previous_jump,robot.flight_result=tick+COOLDOWN,f.from,"land"
        robot.phase,robot.last_pos,robot.bypass_until=0,nil,tick+180
        robot.stranded,robot.obstacle_at=nil,nil
        if squad.crossing and squad.crossing.used and squad.crossing.used[id] then
          squad.crossing.used[id]=nil
        end
        if squad.formation and squad.formation.guide==id then squad.formation=nil end
        squad.next_audit=0
        cloud(e,"impact",e.position,48)
        e.surface.play_sound{path=prefix.."land",position=e.position}
      end
    elseif frame>=0 then
      if f.duration>64 and f.wash.valid then
        if frame==32 then f.wash.animation_speed=0 end
        if frame==f.duration-32 then f.wash.animation_speed=1 end
      end
      draw(f,e,frame)
    end
  end
end

return flight
