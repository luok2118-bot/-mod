-- 只在脱困时短跳。保留原实体、受击判定和战报，直到触地复查通过才提交位置。
local ground = require("ground")
local mobility = require("mobility")
local damage = require("damage")
local lighting = require("lighting")
local flight = {}
local WINDUP, AIR, COOLDOWN = 12,64,1800
local prefix = "pacific-rim-jump-"

local function safe(robot,squad,tick,p,q)
  local e = robot.entity
  local nav = robot.nav
  if not (squad and squad.target and squad.target.valid) or squad.battle or squad.sleeping
    or squad.searching or squad.revision~=squad.zone.revision or robot.braced
    or (nav and nav.attack) or tick<(robot.combat_until or 0) then return false end
  -- 覆盖两端和整条飞行线，包括战区边界以外、尚未进入本队威胁表的虫群。
  local center = {x=(p.x+q.x)*.5,y=(p.y+q.y)*.5}
  local hostiles = {}
  for _,force in pairs(game.forces) do
    if force~=e.force and not e.force.get_friend(force) and not e.force.get_cease_fire(force) then
      hostiles[#hostiles+1]=force
    end
  end
  if #hostiles==0 then return true end
  return e.surface.count_entities_filtered{position=center,radius=38,force=hostiles,limit=1,
    type={"unit","spider-unit","unit-spawner","turret","ammo-turret","electric-turret",
      "fluid-turret","character","spider-vehicle","car"}}==0
end

local function cloud(e,name,pos,duration)
  return rendering.draw_animation{surface=e.surface,animation=prefix..name,render_layer="smoke",
    target=pos,animation_frame=0,animation_speed=1,time_to_live=duration}
end

local function draw(f,e,frame)
  local u = frame/(AIR-1)
  local h = (2.1+.065*f.distance)*4*u*(1-u)
  local t = u*u*(3-2*u)
  local x,y = f.from.x+f.dx*t, f.from.y+f.dy*t
  local pos = {x=x,y=y-h}
  local function layer(key,suffix,point,level,stream)
    local obj = f.layers[key]
    local index = stream and frame or math.min(frame,AIR-1-frame)
    if obj and obj.valid then
      obj.target, obj.animation_frame = point,index
    else
      obj=rendering.draw_animation{surface=e.surface,animation=stream and prefix.."exhaust" or f.name..suffix,target=point,
        render_layer=level,animation_frame=index,animation_speed=0,time_to_live=AIR+2}
      f.layers[key]=obj
    end
    return obj
  end
  local shadow = layer("shadow","-shadow",{x=x+h*.72,y=y+h*.2},"lower-object-above-shadow")
  local opacity=1-h*.17
  shadow.color={r=opacity,g=opacity,b=opacity,a=opacity}
  -- 与机体渲染器共用屈膝曲线和相机投影，喷流从左右脚各自的喷嘴出发。
  local v=math.min(frame,AIR-1-frame)/31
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
      surface=e.surface,color={r=1,g=.5,b=.16},intensity=.82,scale=.62,time_to_live=AIR+2}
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

function flight.try(robot,squad,tick,goal)
  local e=robot.entity
  local p=e.position
  local w,nav=robot.watch,robot.nav
  if not (w and w.detached and w.checked and w.rounds>=2) or robot.flight
    or tick<(robot.jump_after or 0) or (nav and (nav.request or nav.busy))
    or not safe(robot,squad,tick,p,p) then return false end
  local function reserved(q)
    for _,other in pairs(storage.flights) do
      if other.surface==e.surface.index and (q.x-other.to.x)^2+(q.y-other.to.y)^2<6.25 then return true end
    end
    return false
  end
  local q=ground.landing(e,goal,reserved,robot.previous_jump)
  if not q then robot.flight_result="no-landing" return false end
  if not safe(robot,squad,tick,p,q) then return false end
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
  robot.flight,storage.flights[f.id]=f,f
  robot.jump_after,robot.flight_result=tick+300,"lift"
  f.wash=cloud(e,"wash",p,112)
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
      or not safe(robot,squad,tick,f.from,f.to) then
      clear(id,robot,f,false)
    elseif frame>=AIR then
      local ok=ground.recheck(e,f.to) and e.teleport(f.to,nil,false,false,defines.build_check_type.script)
      clear(id,robot,f,ok)
      if ok then
        robot.jump_after,robot.previous_jump,robot.flight_result=tick+COOLDOWN,f.from,"land"
        robot.phase,robot.last_pos,robot.bypass_until=0,nil,tick+180
        if squad.formation and squad.formation.guide==id then squad.formation=nil end
        squad.next_audit=0
        cloud(e,"impact",e.position,48)
        e.surface.play_sound{path=prefix.."land",position=e.position}
      end
    elseif frame>=0 then
      draw(f,e,frame)
    end
  end
end

return flight
