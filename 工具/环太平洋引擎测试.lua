-- 由同名 Python 脚本追加到临时副本的 control.lua。下面的三块场地相互隔离。
-- 直接交付已完成的批次，复用真实出仓、队位、指令、攻击、碰撞和引擎步进。
local trials, owner, samples = {}, {}, {}
local start
local function setup(label,x,y,combat)
  local s=game.create_surface(label)
  s.generate_with_lab_tiles=true
  for i=0,6 do s.request_to_generate_chunks({math.floor(x*i/6),math.floor(y*i/6)},2) end
  s.force_generate_chunk_requests()
  local hive=assert(s.create_entity{name="biter-spawner",position={x,y},force="enemy"})
  local e=assert(s.create_entity{name="pacific-rim-frontline",position={0,0},force="player"})
  local fl={entity=e,zone=sectors.new(e,5),contact=hive,batch={}}
  for i,kind in ipairs({"gpt","claude","deepseek"}) do
    fl.batch[i]={name="pacific-rim-"..kind,quality="normal",count=i==1 and 12 or 9}
  end
  assert(deploy(fl,game.tick),"测试前线出仓失败")
  local len=math.sqrt(x*x+y*y)
  local test={label=label,units={},fx=x/len,fy=y/len,depth=0,stops=0,turns=0,changes=0,slow=math.huge,
    combat=combat,hits=0,gunners=0,attack=0}
  trials[#trials+1]=test
  for id,r in pairs(storage.robots) do
    if r.entity.surface==s then
      local sample={r=r}
      test.units[#test.units+1]=sample
      samples[id],owner[id]=sample,test
    end
  end
  assert(#test.units==30)
  if combat then
    -- 固定三只巨型撕咬虫作为靶子，恢复生命以便逐台统计第一次实际伤害。
    test.targets={}
    for _,v in ipairs({-6,0,6}) do
      local bug=assert(s.create_entity{name="behemoth-biter",position={84-.4*v,33.6+v},force="enemy"})
      bug.speed=0
      bug.ai_settings.do_separation=false
      bug.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
      test.targets[bug.unit_number]=bug
    end
  end
end

local prior=script.get_event_handler(defines.events.on_entity_damaged)
script.on_event(defines.events.on_entity_damaged,function(event)
  local e=event.cause
  local id=e and e.valid and e.unit_number
  local test=owner[id]
  if test and test.combat and test.targets[event.entity.unit_number] and not samples[id].hit then
    local t=event.tick-start
    samples[id].hit=t
    test.hits=test.hits+1
    test.first=test.first or t
    test.last=t
    if samples[id].r.type~="gpt" then
      test.gunners=test.gunners+1
      test.last_gun=t
    end
  end
  if prior then prior(event) end
end)

local threshold=math.cos(math.rad(15))
local function measure(test,t)
  if test.combat then
    for _,bug in pairs(test.targets) do assert(bug.valid) bug.health=bug.max_health end
  end
  local front,rear=-math.huge,math.huge
  for _,u in ipairs(test.units) do
    local r=u.r
    local e=r.entity
    assert(e.valid and e.speed<=r.cruise+.000001,"机甲失效或超出底盘速度")
    if test.combat then
      if r.nav and r.nav.attack and not u.attack then
        u.attack=t
        test.attack=test.attack+1
        test.contact=test.contact or t
        test.last_order=t
      end
    elseif t>=300 and t<=3600 then
      -- 按每台机甲的真实朝向估算 64 方向变化，包含领队和所有后排。
      local facing=math.floor(e.orientation*64+.5)%64
      if u.facing and facing~=u.facing then test.changes=test.changes+1 end
      u.facing=facing
      if t%15==0 then
        local p=e.position
        local forward=p.x*test.fx+p.y*test.fy
        front,rear=math.max(front,forward),math.min(rear,forward)
        if u.pos then
          local dx,dy=p.x-u.pos.x,p.y-u.pos.y
          local d=math.sqrt(dx*dx+dy*dy)
          if d<.01 then test.stops=test.stops+1
          else
            if u.dx and dx*u.dx+dy*u.dy<d*threshold then test.turns=test.turns+1 end
            u.dx,u.dy=dx/d,dy/d
          end
        end
        u.pos=p
        u.origin=u.origin or forward
        if t==3600 then test.slow=math.min(test.slow,forward-u.origin) end
      end
    end
  end
  if front>=rear then test.depth=math.max(test.depth,front-rear) end
end

local function report(test)
  local ok,desc
  if test.combat then
    local gap=(test.last_gun or 3900)-(test.first or 0)
    local orders=(test.last_order or 3900)-(test.contact or 0)
    ok=test.attack==30 and orders<=15 and test.gunners==18 and test.hits==30 and gap<=360
    local elapsed=test.gunners==18 and ("%.2f 秒"):format(gap/60) or "未全部命中"
    desc=("攻击指令 %d/30，首末相隔 %d tick，实际命中 %d/30，远程命中 %d/18，首台命中至全体远程命中 %s"):format(
      test.attack,orders,test.hits,test.gunners,elapsed)
  else
    ok=test.changes<=600 and test.turns<=30 and test.stops==0 and test.slow>=100 and test.depth<22
    desc=("朝向分档变化 %d 次，轨迹转折至少 15 度 %d 次，停步 %d 次，最大纵深 %.2f 格，最慢推进 %.2f 格"):format(
      test.changes,test.turns,test.stops,test.depth,test.slow)
  end
  return test.label.." "..(ok and "通过" or "未通过").." "..desc
end

script.on_nth_tick(1,function(event)
  if not start then
    start=event.tick
    setup("正向行军",330,0)
    setup("斜向行军",330,181)
    setup("途中接敌",330,132,true)
  end
  local t=event.tick-start
  for _,test in ipairs(trials) do measure(test,t) end
  if t==3899 then
    local lines={}
    for _,test in ipairs(trials) do lines[#lines+1]=report(test) end
    helpers.write_file("result.txt",table.concat(lines,"\n"),false)
  end
end)
