-- 只为真实障碍起飞。引擎按速度推进 combat-robot，机身、灯、喷流和投影都跟随实体。
local airframe = require("airframe")
local ground = require("ground")
local mobility = require("mobility")
local damage = require("damage")
local lighting = require("lighting")
local balance = require("prototypes.balance")
local flight = {}
local min,max=math.min,math.max
local WINDUP, HALF, COOLDOWN = 3,32,6
local prefix = "pacific-rim-jump-"

local threat_types={"unit","spider-unit","turret","ammo-turret","electric-turret",
  "fluid-turret","character","spider-vehicle","car"}
local function enemies(e,cache)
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
  return hostiles
end

local function safe(robot,squad,tick,cache)
  local e = robot.entity
  local nav = robot.nav
  if not (squad and squad.zone and squad.target and squad.target.valid) or robot.engaged or squad.sleeping
    or squad.searching or squad.revision~=squad.zone.revision or robot.braced
    or (nav and nav.attack) or tick<(robot.combat_until or 0) then return false end
  -- 当前武器、受击冷却和起飞点附近的真实威胁决定禁飞。远岸守军不能封锁整片水面。
  local hostiles=enemies(e,cache)
  if #hostiles==0 then return true end
  return e.surface.count_entities_filtered{position=e.position,radius=12,force=hostiles,limit=1,
    type=threat_types}==0
end

local function cloud(e,name,pos,duration)
  return rendering.draw_animation{surface=e.surface,animation=prefix..name,render_layer="smoke",
    target=pos,animation_frame=0,animation_speed=1,time_to_live=duration}
end

local function facing(f,model,dir)
  local heading=dir*math.pi/32
  local angle=(math.atan2 or math.atan)(math.sin(heading)*.64,math.cos(heading))
  f.heading,f.name=dir/64,prefix..model.."-"..dir
  f.cos,f.sin=math.cos(angle),math.sin(angle)
  for _,k in ipairs({"body","shadow","fire"}) do
    local obj=f.layers[k]
    if obj and obj.valid then obj.destroy() end
  end
end

local function burst(f,e,ignition,foot)
  for _,side in ipairs(foot and {foot} or {-1,1}) do
    local a,b=side*f.ankle,-side*4-5
    local q={x=f.from.x+(f.cos*a+f.sin*b)*.75/32,
      y=f.from.y+.64*(f.sin*a-f.cos*b)*.75/32}
    local effect="ignition"
    if not ignition then
      local tile=e.surface.get_tile(q)
      if tile.prototype.fluid then effect="mist"
      elseif tile.prototype.items_to_place_this and tile.name~="landfill" then effect="paving"
      else effect="soil" end
    end
    e.surface.create_entity{name=prefix..effect,position=q,snap_to_grid=false}
  end
end

local function draw(f,e,frame)
  local finish=f.duration-1-frame
  local half=f.half
  local v=min(1,(frame+f.rise)/(half-1),max(0,finish)/(half-1))
  if f.hold then v=min(1,(f.lift or 0)+1/(half-1)) end
  local h=min(3.6,2.1+.065*f.distance)*v*(2-v)
  f.lift=v
  local pose=math.floor(31*v+.5)
  if frame>=half and finish>=half then
    local span=f.duration-2*half+1
    local cycles=math.floor(span/40+.5)
    pose=31-math.floor(1.5*(1-math.cos(2*math.pi*cycles*(frame-half+1)/span))+.5)
  end
  local x,y=e.position.x,e.position.y
  f.position={x=x,y=y}
  local pos={x=x,y=y-h}
  f.jet=((f.jet or -1)+1)%64
  local function layer(key,suffix,point,level,stream)
    local obj = f.layers[key]
    local index = stream and f.jet or pose
    if obj and obj.valid then
      obj.target, obj.animation_frame = point,index
    else
      obj=rendering.draw_animation{surface=e.surface,animation=stream and prefix.."exhaust" or f.name..suffix,target=point,
        render_layer=level,animation_frame=index,animation_speed=0,time_to_live=max(60,finish+4)}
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
    f.layers.light=rendering.draw_light{sprite="pacific-rim-pool-light",target=f.position,
      surface=e.surface,color={r=1,g=.5,b=.16},intensity=.82,scale=.62,time_to_live=max(60,finish+4)}
  end
end

local function clear(id,robot,f,landed)
  for _,obj in pairs(f.layers) do if obj.valid then obj.destroy() end end
  if f.wash and f.wash.valid then f.wash.destroy() end
  storage.flights[id]=nil
  if robot then
    robot.flight,robot.next_visual,robot.watch=nil,0,nil
    if not landed then robot.flight_result="abort" end
  end
end

function flight.remove(robot)
  local f=robot.flight
  if f then clear(f.id,robot,f,false) end
end

-- 蹬地前可以取消。离地后先在可站立处降落，记住最新的战斗命令。
function flight.cancel(robot,order)
  local f=robot.flight
  if not f then return end
  if f.airborne then
    f.interrupted=true
    if order then f.order={target=order.target,role=order.role} end
    return true
  end
  flight.remove(robot)
end

function flight.reset()
  storage.flights=storage.flights or {}
  for id,f in pairs(storage.flights) do
    local r=storage.robots[id]
    -- 旧版飞行只有投影，原机甲仍在起点。新版配置重建保留真实航段和速度。
    if not (f.airborne and r and r.entity.valid and r.entity.type=="combat-robot") then
      clear(id,r,f,false)
    end
  end
end

-- 旧档接管时即使飞行记录已丢失，也要把孤立的空中实体引导到就近合法地面。
function flight.restore(robot,tick)
  local e=robot.entity
  local id=e.unit_number
  robot.flight=storage.flights[id]
  if robot.flight or e.type~="combat-robot" then return end
  local f={id=id,from=e.position,to=e.position,start=tick,surface=e.surface.index,
    ground=e.name:gsub("%-air$",""),airborne=true,interrupted=true,windup=0,half=HALF,
    duration=2*HALF,rise=HALF-1,distance=0,layers={},ankle=robot.type=="gpt" and 25 or 23}
  facing(f,robot.type,math.floor(e.orientation*64+.5)%64)
  robot.flight,storage.flights[id]=f,f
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

function flight.duration(distance)
  local half=min(HALF,max(14,math.ceil(distance*.45)))
  return max(2*half,math.ceil(distance/.16)+half),half
end

-- 两道障碍之间的陆地连本队一排排落脚的纵深都不够时，预检下一处岸线。
-- 每台必须在自己的前进线上确认第二道实体障碍，不跨过树石、交火区或目标。
local function next_bank(robot,base,goal,block,wave,view)
  local e=robot.entity
  if not (wave and wave.wide and e.surface.count_entities_filtered) then return end
  local depth=min(15,2.6*(wave.rows+1)+1)
  local range=balance[robot.type].range
  local foes=enemies(e,wave)
  -- 厂房、围墙与河道紧邻时，先沿同一射线验证每个窄台地。若末端没有水面，
  -- 仍在原岸落地，避免队伍跨错列门洞时有些成员跳得过远。
  for _=1,2 do
    local b=ground.barrier(e,goal,base,depth,view)
    if not b or b.clear or b.range<=range+depth then return end
    if #foes>0 and e.surface.count_entities_filtered{position=base,radius=depth+12,force=foes,
      limit=1,type=threat_types}>0 then return end
    local state={from=e.position,goal=goal,cursor=math.ceil(block.range-b.range+b.exit+1)}
    local q=ground.landing(e,goal,function() return false end,robot.previous_jump,state,block,view,wave)
    if not q or (goal.x-q.x)^2+(goal.y-q.y)^2<=range^2 then return end
    if b.kind=="tile" then return q end
    base=q
  end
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
    q=next_bank(robot,q,goal,block,wave,view) or q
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
  mobility.stop(robot)
  lighting.clear(robot)
  damage.clear(robot)
  local f={id=e.unit_number,from=p,to=q,start=tick,surface=e.surface.index,target=squad.target,
    ankle=robot.type=="gpt" and 25 or 23,ground=e.name,rise=0,
    distance=math.sqrt(dx*dx+dy*dy),layers={}}
  facing(f,robot.type,dir)
  f.duration,f.half=flight.duration(f.distance)
  if wave and wave.mixed then
    -- 两翼越过门柱时不要甩开步行的中路。只延长近距离航段，不能加速。
    local lead=(q.x-wave.origin.x)*wave.fx+(q.y-wave.origin.y)*wave.fy+slot.back
    local arrival=math.ceil((lead-7)/wave.speed)
    f.duration=max(f.duration,min(f.duration+120,arrival))
  end
  f.horizon,f.windup=horizon,WINDUP
  robot.flight,storage.flights[f.id]=f,f
  robot.jump_after,robot.flight_result=tick+15,"lift"
  burst(f,e,true)
  e.surface.play_sound{path=prefix.."lift",position=p}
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
    f.duration=finish
  end
end

-- 对加速、巡航和制动三段积分。每 tick 用实体到落点的真实余量修正
-- 引擎的亚格取整误差。即使临时改降也不补跳最后一段距离。
local function progress(f,t)
  local span=f.duration-f.half
  local left=f.duration-1-t
  local ramp=f.half-1
  if t<ramp then return .5*t*t/ramp/span end
  if left<ramp then return 1-.5*left*left/ramp/span end
  return (t-.5*ramp)/span
end

local function steer(f,e,frame)
  local p=e.position
  local dx,dy=f.to.x-p.x,f.to.y-p.y
  local d=math.sqrt(dx*dx+dy*dy)
  if d<.006 or f.hold or frame>=f.duration-1 then
    e.set_movement({1,0},0)
    return
  end
  local now=progress(f,frame)
  local speed=d*(progress(f,frame+1)-now)/(1-now)
  e.set_movement({dx,dy},min(.16,speed))
end

-- 若落点在飞行中被建造占用，先在原岸附近搜索。整圈无解才逐圈外扩。
-- 检查已生成地块，保留本队间距，每次只查一圈，重新开放的原落点优先。
local function alternative(squad,f,unit)
  local base=f.to
  local radius=f.radius or 1
  local function test(dx,dy)
    local q={x=base.x+dx*2.5,y=base.y+dy*2.5}
    if squad and occupied(squad,f.id,q) then return end
    local s=unit.surface
    if s.is_chunk_generated and not s.is_chunk_generated({math.floor(q.x/32),math.floor(q.y/32)}) then return end
    if ground.recheck(unit,q) then return q end
  end
  local best,cost
  local function consider(x,y)
    local penalty=x*x+y*y
    if x*(base.x-f.from.x)+y*(base.y-f.from.y)<-.01 then penalty=penalty+radius^2*3 end
    if cost and penalty>=cost then return end
    local q=test(x,y)
    if q then best,cost=q,penalty end
  end
  for n=-radius,radius-1 do
    consider(n,-radius)
    consider(radius,n)
    consider(-n,radius)
    consider(-radius,-n)
  end
  f.radius=radius+1
  return best
end

local function divert(f,e,q,tick)
  local p=e.position
  local dx,dy=q.x-p.x,q.y-p.y
  local d=math.sqrt(dx*dx+dy*dy)
  f.rise=(f.lift or 1)*(f.half-1)
  f.to,f.start,f.windup,f.exit=q,tick,0,nil
  f.duration=max(2*f.half,math.ceil(d/.16)+f.half)
  f.hold,f.radius,f.turn=nil,nil,true
  if d>.01 then f.bearing=math.floor((math.atan2 or math.atan)(dx,-dy)*32/math.pi+.5)%64 end
  for _,obj in pairs(f.layers) do if obj.valid then obj.time_to_live=f.duration+4 end end
end

-- 隔墙看见敌人时，已经在空中的成员先飞越这道墙，避免掉回原地绕远路。
-- 受击、目标改变或脚下与敌人之间已经畅通时仍尽快着陆。
local function far_side(f,robot,squad,unit,p,tick)
  local enemy=f.order and f.order.target
  if not (squad and squad.target==f.target and f.target and f.target.valid
    and squad.zone.revision==squad.revision and enemy and enemy.valid and enemy.surface==unit.surface)
    or tick<(robot.combat_until or 0) then return false end
  local ahead=ground.barrier(unit,f.to,p,48)
  if not ahead or ahead.clear then return false end
  local wall=ground.barrier(unit,enemy.position,p,ahead.entry+6)
  return wall and ahead.dx*wall.dx+ahead.dy*wall.dy>.55 and ground.connected(unit,ahead,wall)
end

local function approach(unit,p,target,range)
  local q=target.position
  local dx,dy=q.x-p.x,q.y-p.y
  local d=math.sqrt(dx*dx+dy*dy)
  local n=min(24,d-max(4,range-1))
  if n<1.25 then return end
  local b=ground.barrier(unit,q,p,n)
  if b then n=b.entry-.35 end
  if n>=.75 then return {x=p.x+dx*n/d,y=p.y+dy*n/d} end
end

local function resume(robot,squad,f,tick)
  local target=f.target
  local e=robot.entity
  if not (squad and squad.target==target and target and target.valid and target.surface==e.surface)
    or squad.searching or squad.sleeping or squad.revision~=squad.zone.revision or robot.engaged then return end
  local range=balance[robot.type].range
  if mobility.range_distance(e.position,target)<=range then mobility.pursue(robot,target,tick) return end
  local point=f.exit
  if not point or ground.barrier(e,point,nil,math.huge) then point=approach(e,e.position,target,range) end
  if point then mobility.follow(robot,target,point,tick,1) end
end

local function touchdown(robot,squad,f,tick)
  local e=airframe.swap(robot,squad,f,false)
  if not e then return false end
  clear(f.id,robot,f,true)
  robot.jump_after,robot.previous_jump,robot.flight_result=tick+COOLDOWN,f.from,"land"
  robot.phase,robot.last_pos,robot.bypass_until=0,nil,nil
  robot.stranded,robot.obstacle_at=nil,nil
  if squad then
    if squad.formation and squad.formation.guide==f.id then squad.formation=nil end
    squad.next_audit=0
  end
  cloud(e,"impact",e.position,48)
  e.surface.play_sound{path=prefix.."land",position=e.position}
  local order=f.order
  if order and robot.engaged and order.target.valid and order.target.surface==e.surface
    and order.target.force~=e.force and not e.force.get_friend(order.target.force)
    and not e.force.get_cease_fire(order.target.force) then
    mobility.engage(robot,order.target,tick,order.role)
  else
    resume(robot,squad,f,tick)
  end
  return true
end

local function advance(f,tick,forces,banks)
  local id=f.id
  local robot=storage.robots[id]
  local squad=robot and storage.squads[robot.squad_key]
  local e=robot and robot.entity
  local frame=tick-f.start-f.windup
  if not (e and e.valid) then clear(id,robot,f,false) return end
  if not f.airborne then
    if not (squad and squad.members[id] and squad.target==f.target and e.surface.index==f.surface)
      or (e.position.x-f.from.x)^2+(e.position.y-f.from.y)^2>.25 or not safe(robot,squad,tick,forces) then
      clear(id,robot,f,false)
      return
    end
    if frame<0 then return end
    f.from=e.position
    e=airframe.swap(robot,squad,f,true)
    if not e then clear(id,robot,f,false) return end
    -- 两脚先后蹬地。稍微错开同批机甲的喷流，相同地表也不会整排同时冒烟。
    f.second_foot=id%2==0 and 1 or -1
    f.puff_at=tick+2+id%3
    burst(f,e,false,-f.second_foot)
  end
  if f.puff_at and tick>=f.puff_at then
    burst(f,e,false,f.second_foot)
    f.puff_at=nil
  end
  -- 原生战斗机器人的寿命仅用于清理失管实体，正常飞行无时间上限。
  if e.time_to_live<1800 then e.time_to_live=3600 end
  local p=e.position
  local unit=airframe.footprint(f,e)
  local function landing(q)
    local key=squad or f
    local v=banks[key]
    if not v or math.abs(v.x-q.x)>v.r-10 or math.abs(v.y-q.y)>v.r-10 then
      v=ground.view(unit,q,19)
      banks[key]=v
    end
    return ground.recheck(unit,q,v)
  end
  if not squad or squad.target~=f.target or not f.target or not f.target.valid
    or robot.engaged or squad.zone.revision~=squad.revision then f.interrupted=true end
  -- 受击时脚下能站稳就立即减速下降。在水面或厂房上空则先越过障碍。
  if f.interrupted and not f.braking and frame<f.duration-f.half and tick>=(f.probe or 0) then
    f.probe=tick+6
    if (not squad or not occupied(squad,f.id,p)) and landing(p) and not far_side(f,robot,squad,unit,p,tick) then
      f.braking=true
      f.to,f.exit=p,nil
      f.duration=frame+1+math.ceil((f.lift or 1)*(f.half-1))
      f.hold=nil
    end
  end
  local finish=f.duration-1-frame
  if not f.hold and finish==f.half then
    -- 引擎按 1/256 格量化位移。超长航线可能累计短差，留足制动距离再下降。
    local d=math.sqrt((p.x-f.to.x)^2+(p.y-f.to.y)^2)
    local extra=d-.08*(f.half+1)
    if extra>.08 then
      local more=math.ceil(extra/.155)
      f.duration,finish=f.duration+more,finish+more
    end
  end
  if f.hold and tick>=f.hold or not f.hold and (finish==f.half or finish<0) then
    local here=finish<0
    if not landing(here and p or f.to) then
      local alt=alternative(squad,f,unit)
      if alt then
        divert(f,e,alt,tick)
        frame=0
      else
        f.hold=tick+10
      end
    elseif f.hold then
      divert(f,e,f.to,tick)
      frame=0
    elseif here then
      -- 只在当前实体脚下触地，绝不把未飞完的距离补到预约点。
      if not touchdown(robot,squad,f,tick) then
        f.hold=tick+10
      else return end
    end
  end
  -- 制动前预检出路，触地时只复核最后一段。改降时丢弃旧出口。
  if not f.hold and frame==f.duration-1-f.half and f.target and f.target.valid and f.target.type=="unit-spawner" then
    f.exit=approach(unit,f.to,f.target,balance[robot.type].range)
  end
  if f.hold then
    frame=f.duration-f.half-1
    f.start=tick-frame-f.windup
  end
  if f.bearing then
    local dir=f.heading*64
    local change=(f.bearing-dir+32)%64-32
    if change==0 then f.bearing=nil else facing(f,robot.type,(dir+(change>0 and 1 or -1))%64) end
  end
  draw(f,e,frame)
  steer(f,e,frame)
end

function flight.step(tick)
  if not next(storage.flights) then return end
  -- 起降会更换实体编号，先固定本 tick 的航段，防止漏更新或重复步进。
  local list,forces,banks={},{},{}
  for _,f in pairs(storage.flights) do list[#list+1]=f end
  for _,f in ipairs(list) do advance(f,tick,forces,banks) end
end

return flight
