-- 在临时副本的 control.lua 里运行。两支独立的 30 台混编小队跨越 71 格水面。
-- 一支正常越河，另一支遭炮击、战损、临时筑墙和配置重建。测试不直接移动任何机甲。
local trials,first={},nil
local function setup(label,combat)
  local s=game.create_surface(label)
  s.generate_with_lab_tiles=true
  for i=0,5 do s.request_to_generate_chunks({i*50,0},2) end
  s.force_generate_chunk_requests()
  local tiles={}
  for x=40,110 do
    for y=-62,62 do tiles[#tiles+1]={name="water",position={x,y}} end
  end
  s.set_tiles(tiles,true)
  local hive=assert(s.create_entity{name="biter-spawner",position={250,0},force="enemy"})
  local e=assert(s.create_entity{name="pacific-rim-frontline",position={0,0},force="player"})
  local fl={entity=e,zone=sectors.new(e,5),contact=hive,batch={}}
  for i,kind in ipairs({"gpt","claude","deepseek"}) do
    fl.batch[i]={name="pacific-rim-"..kind,quality="rare",count=i==1 and 12 or 9}
  end
  assert(deploy(fl,game.tick),"测试前线出仓失败")
  local test={label=label,units={},surface=s,fl=fl,combat=combat,peak=0,step=0,landed=0}
  for _,r in pairs(storage.robots) do
    if r.entity.surface==s then
      local ground=r.entity
      test.units[#test.units+1]={r=r,ground=ground,name=ground.name,hp=ground.health,key=r.squad_key}
    end
  end
  assert(#test.units==30)
  trials[#trials+1]=test
end

local function attack(test,t)
  local s=test.surface
  if t==817 then
    local tiles={}
    for x=73,78 do for y=10,14 do tiles[#tiles+1]={name="landfill",position={x,y}} end end
    s.set_tiles(tiles,true)
    local turret=assert(s.create_entity{name="gun-turret",position={75,12},force="enemy"})
    assert(turret.insert{name="piercing-rounds-magazine",count=2}==2)
  elseif t==915 then
    -- 空中损失不能在落地时复活，地图上的起跳点也不能遗留第二台。
    local u=test.units[2]
    local e=u.r.entity
    assert(e.type=="combat-robot" and u.r.flight)
    local layers=u.r.flight.layers
    e.die("enemy")
    u.dead=true
    assert(not e.valid and not u.r.flight and not layers.body.valid)
  elseif t==926 then
    local u=test.units[3]
    u.blocked=u.r.flight.to
    assert(s.create_entity{name="stone-wall",position=u.blocked,force="player"})
  end
end

local function measure(test,t)
  if test.combat then attack(test,t) end
  local n=0
  for _,u in ipairs(test.units) do
    if not u.dead then
      local r=u.r
      local e=r.entity
      assert(e.valid and e.quality.name=="rare" and storage.robots[e.unit_number]==r,"交接丢失机甲")
      assert(r.squad_key==u.key and storage.squads[u.key].members[e.unit_number],"成员表不一致")
      assert(storage.rotation.robots[r.slot][e.unit_number],"轮转表未更新")
      local p=e.position
      if u.p then
        local d=math.sqrt((p.x-u.p.x)^2+(p.y-u.p.y)^2)
        assert(d<=.1601,("第 %d tick 单步跳变 %.5f 格"):format(t,d))
        test.step=math.max(test.step,d)
      end
      if e.type=="combat-robot" then
        local f=r.flight
        assert(f and f.airborne and not u.ground.valid and f.layers.body.valid)
        assert(not u.air or u.air==e,"空中实体被重复替换")
        assert(f.id==e.unit_number and storage.flights[f.id]==f)
        if e.health<u.hp then
          assert(test.combat and p.x>50 and p.x<100 and r.combat_until>=game.tick,"受击位置不在航线上")
          test.hit=test.hit or p.x
          u.hp=e.health
        end
        u.air=e
        n=n+1
      elseif u.air then
        assert(not u.air.valid and e.name==u.name and e.health==u.hp and not r.flight,"触地状态不一致")
        assert(p.x>=111.5,"未到对岸或在水中着陆")
        if not u.landed then
          if u.blocked then
            assert((u.blocked.x-p.x)^2+(u.blocked.y-p.y)^2>=2.4^2,"未改降")
          end
          test.landed=test.landed+1
          u.landed=p
        end
      end
      u.p=p
    end
  end
  if n>test.peak then test.peak=n end
  if t==810 then
    assert(n==30 and test.surface.count_entities_filtered{type="unit",force="player"}==0)
    assert(test.surface.count_entities_filtered{type="combat-robot",force="player"}==30)
  end
end

local function report(test)
  local total=test.fl.report.total
  local alive=test.combat and 29 or 30
  assert(total.alive==alive and total.lost==30-alive and total.deployed==30,"战报重复计算")
  assert(test.peak==30 and test.landed==alive and (not test.combat or test.hit),"空中受击或落地未通过")
  assert(test.surface.count_entities_filtered{type="combat-robot"}==0)
  assert(test.surface.count_entities_filtered{type="unit",force="player"}==alive)
  for _,u in ipairs(test.units) do
    assert(u.dead or u.p.x-u.landed.x>5,"落地后未继续行军")
  end
  return ("%s 通过，同时在空中 %d 台，最大单步 %.5f 格，落地 %d 台，损失 %d 台%s"):format(
    test.label,test.peak,test.step,test.landed,total.lost,test.hit and ("，炮塔首次命中 x=%.2f"):format(test.hit) or "")
end

script.on_nth_tick(1,function(event)
  if not first then
    first=event.tick
    setup("常规越河",false)
    setup("受击和改降",true)
  end
  local t=event.tick-first
  for _,test in ipairs(trials) do measure(test,t) end
  if t==970 then rebuild() end
  if t==1699 then
    assert(not next(storage.flights),"降落后遗漏航段")
    helpers.write_file("result.txt",report(trials[1]).."\n"..report(trials[2]),false)
  end
end)
