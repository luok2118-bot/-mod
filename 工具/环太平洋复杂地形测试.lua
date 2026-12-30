-- 仅由环太平洋引擎测试.py 注入测试副本。每个场景独立建图，跟踪同一台机甲跨越起降换号。
local units,owner,targets,allies,trees={},{},{},{},{}
local start,s,hive,frontline
local active=scene=="厂区实战"
local dead=0
local contact=({["近墙"]=75,["远墙"]=95,["错墙"]=110})[scene]
local hits,guns,jumps,peak,crossed,depth,width,lag=0,0,0,0,0,0,0,0
local first,last,last_gun,last_cross,fallen
local function spawn(name,x,y,force)
  return assert(s.create_entity{name=name,position={x,y},force=force},name)
end

local function wall(x,lo,hi)
  for y=lo,hi do allies[#allies+1]=spawn("stone-wall",x+.5,y+.5,"player") end
end

local function setup()
  s=game.create_surface(scene)
  s.generate_with_lab_tiles=true
  for i=0,6 do s.request_to_generate_chunks({i*48,0},2) end
  s.force_generate_chunk_requests()
  if active then
    for y=-12,12,3 do trees[#trees+1]=spawn("tree-01",26,y,"neutral") end
    for _,y in ipairs({-6,1,7}) do allies[#allies+1]=spawn("assembling-machine-2",44,y,"player") end
    local lake={}
    for x=72,88 do
      for y=-48,48 do lake[#lake+1]={name="water",position={x,y}} end
    end
    s.set_tiles(lake,true)
  elseif scene=="短墙" then wall(55,-2,1)
  elseif scene=="宽门" or scene=="改门" then wall(55,-42,-6) wall(55,5,41)
  elseif scene=="错墙" then wall(55,-42,2) wall(67,-3,41)
  else wall(55,-52,51) end
  hive=spawn("biter-spawner",active and 149 or 280,0,"enemy")
  frontline=spawn("pacific-rim-frontline",0,0,"player")
  local fl={entity=frontline,zone=sectors.new(frontline,5),contact=hive,batch={}}
  for i,kind in ipairs({"gpt","claude","deepseek"}) do
    fl.batch[i]={name="pacific-rim-"..kind,quality="normal",count=i==1 and 12 or 9}
  end
  assert(deploy(fl,game.tick),"测试前线出仓失败")
  for id,r in pairs(storage.robots) do
    if r.entity.surface==s then
      local u={r=r}
      units[#units+1],owner[id]=u,u
    end
  end
  assert(#units==30)
  if active then
    for i=0,23 do
      local bug=spawn(i%4==0 and "medium-spitter" or "medium-biter",112+i%4*2,math.floor(i/4)*2-6,"enemy")
      bug.commandable.set_command{type=defines.command.attack,target=frontline,distraction=defines.distraction.by_enemy}
      targets[bug.unit_number]=bug
    end
  elseif contact then
    -- 固定靶只用于测量每台机甲打出第一击的时间。
    for _,y in ipairs({-6,0,6}) do
      local bug=spawn("behemoth-biter",contact,y,"enemy")
      bug.speed=0
      bug.ai_settings.do_separation=false
      bug.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
      targets[bug.unit_number]=bug
    end
  end
end

local death=script.get_event_handler(defines.events.on_entity_died)
script.on_event(defines.events.on_entity_died,function(event)
  if active and event.force==game.forces.player then
    if targets[event.entity.unit_number] then dead=dead+1 end
    if event.entity==hive then fallen=event.tick-start end
  end
  if death then death(event) end
end)

local prior=script.get_event_handler(defines.events.on_entity_damaged)
script.on_event(defines.events.on_entity_damaged,function(event)
  local e=event.cause
  local u=e and e.valid and owner[e.unit_number]
  if contact and u and not u.hit and targets[event.entity.unit_number] and event.final_damage_amount>0 then
    local t=event.tick-start
    u.hit=t
    hits,first,last=hits+1,first or t,t
    if u.r.type~="gpt" then guns,last_gun=guns+1,t end
  end
  if prior then prior(event) end
end)

local function measure(t)
  if contact then
    for _,bug in pairs(targets) do assert(bug.valid) bug.health=bug.max_health end
  end
  if active and t==860 then wall(60,-18,18) end
  if scene=="改门" and t==860 then
    -- 队伍已经选好入口时把门向侧面平移十格。主动拆下的墙不计入友方伤害。
    for i=#allies,1,-1 do
      local a=allies[i]
      if a.position.y>=-15 and a.position.y< -5 then
        assert(a.health==a.max_health and a.destroy())
        table.remove(allies,i)
      end
    end
    wall(55,-5,4)
  end
  local front,rear,air=-math.huge,math.huge,0
  for _,u in ipairs(units) do
    local r=u.r
    local e=r.entity
    assert(e.valid,"机甲丢失或阵亡")
    owner[e.unit_number]=u
    local p=e.position
    if e.type=="combat-robot" then
      air=air+1
      if not u.air then jumps=jumps+1 end
      u.air=true
    else
      assert(e.speed<=r.cruise+.000001,"超出底盘速度")
      if u.air then u.air,u.land=nil,t end
      if u.land then
        lag=math.max(lag,t-u.land)
        if r.nav then u.land=nil end
      end
    end
    if t>=450 and t<2750 then
      front,rear=math.max(front,p.x),math.min(rear,p.x)
      width=math.max(width,math.abs(p.y))
    end
    if not u.cross and p.x>=92 then
      u.cross,crossed,last_cross=true,crossed+1,t
    end
  end
  depth,peak=math.max(depth,front-rear),math.max(peak,air)
end

local function seconds(t)
  return t and ("%.2f"):format(t/60) or "无"
end

local function report()
  local ok,desc
  local damage,cleared=0,0
  for _,a in ipairs(allies) do if not a.valid or a.health<a.max_health then damage=damage+1 end end
  if active then
    for _,a in ipairs(trees) do if not a.valid then cleared=cleared+1 end end
    ok=dead==24 and cleared>0 and fallen and fallen<3600 and crossed==30 and frontline.valid and depth<36 and jumps<=45 and lag==0
    desc=("清树 %d，消灭来袭虫 %d/24，摧毁虫巢 %s 秒，通过 %d/30"):format(cleared,dead,seconds(fallen),crossed)
  elseif contact then
    ok=hits==30 and guns==18 and last<=(scene=="近墙" and 1800 or 2580) and width<26 and lag==0
    desc=("实际命中 %d/30，远程 %d/18，首台、全部远程、全员命中 %s / %s / %s 秒"):format(
      hits,guns,seconds(first),seconds(last_gun),seconds(last))
  else
    ok=crossed==30 and last_cross<=2700 and depth<26 and lag==0
    if scene=="整墙" then ok=ok and jumps==30 and peak==30
    elseif scene=="短墙" then ok=ok and jumps<=2
    elseif scene=="宽门" then ok=ok and jumps<=12
    else ok=ok and jumps<=30 end
    desc=("越线 %d/30，末台通过 %s 秒"):format(crossed,seconds(last_cross))
  end
  local result=ok and damage==0 and "通过" or "未通过"
  return ("%s %s %s，起飞 %d，空中峰值 %d，纵深 %.2f，最大横偏 %.2f，触地等指令 %d tick，友方受损 %d"):format(
    scene,result,desc,jumps,peak,depth,width,lag,damage)
end

script.on_nth_tick(1,function(event)
  if not start then start=event.tick setup() end
  local t=event.tick-start
  measure(t)
  if t==end_tick then helpers.write_file("result.txt",report(),false) end
end)
