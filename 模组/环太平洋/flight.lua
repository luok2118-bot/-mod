-- 只跨越真实障碍，空中时间由实际航程决定。保留原实体、受击判定和战报，直到触地复查通过才提交位置。
local ground = require("ground")
local mobility = require("mobility")
local damage = require("damage")
local lighting = require("lighting")
local flight = {}
local min,max=math.min,math.max
local WINDUP, HALF, COOLDOWN = 3,32,6
local prefix = "pacific-rim-jump-"

local threat_types={"unit","spider-unit","turret","ammo-turret","electric-turret",
  "fluid-turret","character","spider-vehicle","car"}
local function safe(robot,squad,tick,cache)
  local e = robot.entity
  local nav = robot.nav
  if not (squad and squad.zone and squad.target and squad.target.valid) or robot.engaged or squad.sleeping
    or squad.searching or squad.revision~=squad.zone.revision or robot.braced
    or (nav and nav.attack) or tick<(robot.combat_until or 0) then return false end
  -- 当前武器、受击冷却和起飞点附近的真实威胁决定禁飞。远岸守军不能封锁整片水面。
  local hostiles=cache and cache[e.force]
  if not hostiles then
    hostiles={}
    for _,force in pairs(game.forces) do
      if force~=e.force and not e.force.get_friend(force) and not e.force.get_cease_fire(force) then
        hostiles[#hostiles+1]=force
      end
    end
    if cache then cache[e.force]=hostiles end
  end
  if #hostiles==0 then return true end
  return e.surface.count_entities_filtered{position=e.position,radius=12,force=hostiles,limit=1,
    type=threat_types}==0
end

local function cloud(e,name,pos,duration)
  return rendering.draw_animation{surface=e.surface,animation=prefix..name,render_layer="smoke",
    target=pos,animation_frame=0,animation_speed=1,time_to_live=duration}
end

local function draw(f,e,frame)
  local finish=f.duration-1-frame
  local half=f.half
  local ramp=math.min(frame,finish,half-1)
  local v=ramp/(half-1)
  local h=math.min(3.6,2.1+.065*f.distance)*v*(2-v)
  -- 以实际航程重采样 32 个起降姿态。短跳缩短蹬地和收腿时间，长途保留巡航。
  local t=(frame-ramp+.5*ramp*v)/(f.duration-half)
  if finish<half-1 then t=1-.5*finish*v/(f.duration-half) end
  local pose=math.floor(31*v+.5)
  if frame>=half and finish>=half then
    local span=f.duration-2*half+1
    local cycles=math.floor(span/40+.5)
    pose=31-math.floor(1.5*(1-math.cos(2*math.pi*cycles*(frame-half+1)/span))+.5)
  end
  local x,y = f.from.x+f.dx*t, f.from.y+f.dy*t
  if f.turn then
    local a=min(1,max(0,(frame-f.turn.frame)/half))
    local w=a*a*(3-2*a)
    x,y=x+f.turn.x*w,y+f.turn.y*w
  end
  f.position={x=x,y=y}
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
  if not landed and f.wash and f.wash.valid then f.wash.destroy() end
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

-- 落点由有效航段本身持有。取消、死亡或读档重建时无须清理第二份预约表。
local function occupied(squad,id,q)
  for key in pairs(squad.members) do
    local other=storage.flights[key]
    if key~=id and other and (q.x-other.to.x)^2+(q.y-other.to.y)^2<6.25 then return true end
  end
  return false
end

-- 预约索引只活在这次小队决策中。查找候选落点只检查相邻格，不逐个遍历全队。
local function reservations(wave,squad)
  if wave.reserve then return end
  local grid={}
  local function cell(q) return math.floor(q.x/2.5),math.floor(q.y/2.5) end
  function wave.reserve(q)
    local x,y=cell(q)
    grid[y]=grid[y] or {}
    local bucket=grid[y][x] or {}
    grid[y][x]=bucket
    bucket[#bucket+1]=q
  end
  function wave.overlaps(q)
    local x,y=cell(q)
    for j=y-1,y+1 do
      local row=grid[j]
      if row then
        for i=x-1,x+1 do
          if row[i] then
            for _,p in ipairs(row[i]) do
              if (q.x-p.x)^2+(q.y-p.y)^2<6.25 then return true end
            end
          end
        end
      end
    end
    return false
  end
  for id in pairs(squad.members) do
    local f=storage.flights[id]
    if f then wave.reserve(f.to) end
  end
end

local function lift(f,e)
  f.wash=cloud(e,"wash",f.from,f.duration+48)
  e.surface.play_sound{path=prefix.."lift",position=f.from}
end

function flight.try(robot,squad,tick,goal,block,wave,slot,view)
  local e=robot.entity
  local p=e.position
  local w=robot.watch
  if not (w and w.obstructed) or robot.flight
    or tick<(robot.jump_after or 0)
    or not safe(robot,squad,tick) then
    robot.crossing=nil
    return false
  end
  local horizon=wave and wave.horizon or robot.crossing and robot.crossing.horizon or 8
  if not block or block.object and not block.object.valid then block=ground.barrier(e,goal,nil,horizon,view) end
  if not block or block.clear or block.entry>horizon then robot.crossing=nil return false end
  -- 每台机甲必须独立确认自己脚下的障碍、对岸和航程。队友只影响落脚间距。
  local q,probe=ground.landing(e,goal,function() return false end,robot.previous_jump,robot.crossing,block,view,wave)
  local function taken(point)
    if wave then return wave.overlaps(point) end
    return occupied(squad,e.unit_number,point)
  end
  if q and wave then
    reservations(wave,squad)
    q=ground.berth(e,q,goal,taken,block,wave,slot) or q
  end
  if q and taken(q) then q=ground.slot(e,q,goal,taken,block) end
  if probe then probe.horizon=horizon end
  robot.crossing=probe
  if not q then
    robot.flight_result=probe and "survey" or "no-landing"
    return false
  end
  if wave then wave.reserve(q) end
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
  f.half=min(HALF,math.max(14,math.ceil(f.distance*.45)))
  f.duration=math.max(2*f.half,math.ceil(f.distance/.16)+f.half)
  f.horizon,f.windup=horizon,WINDUP
  robot.flight,storage.flights[f.id]=f,f
  robot.jump_after,robot.flight_result=tick+15,"lift"
  lift(f,e)
  if wave then
    wave.arrivals=wave.arrivals or {}
    wave.arrivals[#wave.arrivals+1]=f
  end
  return true
end

-- 同一轮越障的近似航程同步落地，防止先落地者前行时占掉后排的落点。
-- 仅放慢较短的航段，最多相差两秒。远处的另一条河道不能拖慢近处短跳。
function flight.synchronize(wave)
  local list=wave and wave.arrivals
  if not list or #list<2 then return end
  table.sort(list,function(a,b) return a.duration>b.duration end)
  local finish=list[1].duration
  for _,f in ipairs(list) do
    if finish-f.duration>120 then finish=f.duration end
    if finish>f.duration then
      f.duration=finish
      if f.wash.valid then f.wash.time_to_live=finish+48 end
    end
  end
end

-- 同帧降落的本队成员共享岸边地形。实际占位、可放置性和起点敌情仍逐台复查。
function flight.step(tick)
  if not next(storage.flights) then return end
  local forces,banks={},{}
  local function landing(squad,e,q)
    local v=banks[squad]
    if not v or math.abs(v.x-q.x)>v.r-10 or math.abs(v.y-q.y)>v.r-10 then
      v=ground.view(e,q,19)
      banks[squad]=v
    end
    return ground.recheck(e,q,v)
  end
  for id,f in pairs(storage.flights) do
    local robot=storage.robots[id]
    local squad=robot and storage.squads[robot.squad_key]
    local e=robot and robot.entity
    local frame=tick-f.start-f.windup
    if not (squad and squad.members[id] and e and e.valid and e.surface.index==f.surface)
      or squad.target~=f.target or (e.position.x-f.from.x)^2+(e.position.y-f.from.y)^2>.25
      or not safe(robot,squad,tick,forces) then
      clear(id,robot,f,false)
    elseif frame>=f.duration then
      local ok=landing(squad,e,f.to) and e.teleport(f.to,nil,false,false,defines.build_check_type.script)
      clear(id,robot,f,ok)
      if ok then
        robot.jump_after,robot.previous_jump,robot.flight_result=tick+COOLDOWN,f.from,"land"
        robot.phase,robot.last_pos,robot.bypass_until=0,nil,nil
        robot.stranded,robot.obstacle_at=nil,nil
        if squad.formation and squad.formation.guide==id then squad.formation=nil end
        squad.next_audit=0
        cloud(e,"impact",e.position,48)
        e.surface.play_sound{path=prefix.."land",position=e.position}
      end
    elseif frame>=0 then
      -- 下降前检查一次落点，改降时平滑切换。最终触地仍需重新核验。
      if frame==f.duration-f.half-1 and not landing(squad,e,f.to) then
        local goal=squad.target.position
        local block=ground.barrier(e,goal,nil,f.horizon)
        local alt=block and ground.slot(e,f.to,goal,function(q) return occupied(squad,id,q) end,block)
        if alt then
          f.turn={frame=frame,x=alt.x-f.to.x,y=alt.y-f.to.y}
          f.to=alt
        end
      end
      if f.duration>2*f.half and f.wash.valid then
        if frame==f.half then f.wash.animation_speed=0 end
        if frame==f.duration-f.half then f.wash.animation_speed=1 end
      end
      draw(f,e,frame)
    end
  end
end

return flight
