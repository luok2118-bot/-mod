-- 仅供隔离的测试模组加载，直接验证安装包。
local drive, pack = "nct-cartridge-thruster", "nct-propellant-cartridge"
local tech = "nct-cartridge-propulsion"
local state = defines.space_platform_state
local function report(msg)
  log("NCT: " .. game.tick .. " " .. msg)
end
local function left(engine)
  local f = engine.get_fluid_contents()
  local a, b = f["thruster-fuel"] or 0, f["thruster-oxidizer"] or 0
  assert(math.abs(a - b) < 0.001, "两组分余量不一致")
  return math.min(a, b)
end
local function add(inv, name, n, quality)
  assert(inv.insert{name=name, count=n, quality=quality or "normal"} == n, name)
end
local function plant(x, machine, product, items)
  local s = game.surfaces.nauvis
  local a = assert(s.create_entity{name=machine, position={x,0}, force="player"})
  a.set_recipe(product)
  assert(a.get_recipe().name == product, product)
  -- 2.1 将组装机的输入栏改名为 crafter_input。
  local inv = a.get_inventory(defines.inventory.assembling_machine_input or defines.inventory.crafter_input)
  for item, n in pairs(items) do add(inv, item, n) end
  return a
end
local function ship(name)
  local p = assert(game.forces.player.create_space_platform{
    name=name, planet="nauvis", starter_pack="space-platform-starter-pack"
  })
  assert(p.apply_starter_pack())
  local tiles = {}
  for x=-10,9 do for y=-10,13 do
    tiles[#tiles+1] = {position={x,y}, name="space-platform-foundation"}
  end end
  p.surface.set_tiles(tiles)
  local hub = p.hub.get_inventory(defines.inventory.hub_main)
  assert(p.surface.get_property("gravity") < 1)
  add(hub, "rocket-fuel", 7)
  return {p=p, inv=hub}
end
local function start(z)
  z.p.schedule = {current=1, records={
    {station="nauvis", wait_conditions={{type="time", ticks=120}}},
    {station="vulcanus", wait_conditions={{type="time", ticks=360}}}
  }}
  z.p.paused = false
end
local function place(z, x, name, ghost)
  local s, pos = z.p.surface, {x,11.5}
  assert(s.can_place_entity{name=name,position=pos,force="player"}, "船尾无法放置实体")
  if ghost then
    return assert(s.create_entity{name="entity-ghost",inner_name=name,position=pos,force="player"})
  end
  return assert(s.create_entity{name=name,position=pos,force="player",raise_built=true})
end
local function count(z)
  local n = z.inv.get_item_count{name=pack, quality="normal"}
  if prototypes.quality.legendary then
    n = n + z.inv.get_item_count{name=pack, quality="legendary"}
  end
  return n
end
local cell, gen = "nct-power-cartridge", "nct-cartridge-generator"
local function install(z, item, x, y, quality)
  local args = {name=item, position={x,y}, force="player", quality=quality or "normal", raise_built=true}
  assert(z.p.surface.can_place_entity(args), item)
  return assert(z.p.surface.create_entity(args), item)
end
local function supply(z, n, load, panels, quality)
  z.g = install(z,gen,6.5,1.5,quality)
  z.load = install(z,"nct-test-load-"..load,-6,1)
  z.initial = n
  if n>0 then add(z.inv,cell,n) end
  for j=1,panels do install(z,"solar-panel",-8.5+3*(j-1),-8.5) end
  assert(not z.g.burner.inventory.can_insert{name=pack,count=1})
  assert(not z.g.burner.inventory.can_insert{name="rocket-fuel",count=1})
  return z
end
local function energy(z)
  return (z.initial-z.inv.get_item_count(cell)-z.g.burner.inventory.get_item_count(cell))*100
    - z.g.burner.remaining_burning_fuel/1000000
end
local function mode(z)
  return assert(z.g.custom_status).label[1]
end
local function near(x,y)
  assert(math.abs(x-y)<0.02,tostring(x).." ≠ "..tostring(y))
end
local function power_test(t,a,b)
  if t == 1 then
    assert(not game.surfaces.nauvis.can_place_entity{name=gen,force="player",position={0,0}})
    storage.cell = plant(24,"chemical-plant",cell,{["rocket-fuel"]=1,battery=1,["steel-plate"]=1})
    storage.machine = plant(32,"assembling-machine-3",gen,{
      ["steam-turbine"]=1,accumulator=5,["electric-engine-unit"]=10,["processing-unit"]=5,["steel-plate"]=10})
    supply(a,20,2,6)
    supply(b,0,5,0)
    storage.solar = supply(ship("日照"),5,1,6)
    storage.multi = supply(ship("并联"),40,7,0)
    storage.other = install(storage.multi,gen,-6.5,-4.5)
    storage.quality = supply(ship("传说"),40,7,0,"legendary")
  end
  local solar,multi,quality=storage.solar,storage.multi,storage.quality
  if t <= 900 then
    storage.cell.energy=1000000
    storage.machine.energy=1000000
  end
  if t==180 then
    assert(b.load.energy==0 and mode(b)=="nct.power-empty")
    assert(mode(solar)=="nct.power-idle")
    assert(quality.g.prototype.get_max_energy_production("legendary")*60 > 12499999)
    assert(multi.g.burner.remaining_burning_fuel>0 and storage.other.burner.remaining_burning_fuel>0)
    assert(multi.load.energy>110000 and quality.load.energy>110000)
    a.sample,solar.sample=energy(a),energy(solar)
    add(b.inv,cell,1)
  elseif t==420 then
    near(energy(a)-a.sample,0.92*4)
    near(energy(solar)-solar.sample,0)
    assert(mode(a)=="nct.power-online" and mode(b)=="nct.power-low")
    assert(b.load.energy>80000 and b.inv.get_item_count(cell)==0)
    report("太阳能优先、按需输出、双机并联、传说功率和冷启动通过")
  elseif t==900 then
    assert(storage.cell.get_output_inventory().remove{name=cell,count=1}==1)
    assert(storage.machine.get_output_inventory().remove{name=gen,count=1}==1)
    report("地面制造电源匣和匣式发电机通过")
  elseif t==1580 then
    assert(mode(b)=="nct.power-empty" and b.load.energy==0)
    assert(b.inv.get_item_count("rocket-fuel")==7)
    add(b.inv,cell,15,"legendary")
  elseif t==1920 then
    assert(b.load.energy>80000 and mode(b)=="nct.power-full",mode(b))
    assert(b.g.burner.remaining_burning_fuel>0 and b.inv.get_item_count{name=cell,quality="legendary"}==14)
    assert(solar.inv.get_item_count(cell)==4 and mode(solar)=="nct.power-idle")
    report("供电通过，停靠发电、耗尽复电、满载告警及分匣供料正常")
  end
  if t%10==0 then
    for _,z in ipairs{solar,multi,quality} do
      for _,rock in pairs(z.p.surface.find_entities_filtered{type="asteroid"}) do rock.destroy() end
    end
  end
end
local function run(t)
  if t == 1 then
    local f = game.forces.player
    assert(not f.recipes[pack].enabled and not f.recipes[drive].enabled, "研究前已解锁配方")
    assert(not f.recipes[cell].enabled and not f.recipes[gen].enabled)
    f.research_all_technologies()
    assert(f.technologies["nct-ship-electricity"].researched and f.recipes[gen].enabled and f.recipes[cell].enabled)
    assert(f.technologies[tech].researched and f.recipes[pack].enabled and f.recipes[drive].enabled)
    storage.chem = plant(8, "chemical-plant", pack, {["rocket-fuel"]=1, explosives=2, ["steel-plate"]=1})
    storage.asm = plant(16, "assembling-machine-3", drive, {thruster=1, pump=2, ["processing-unit"]=5})
    storage.a, storage.b = ship("往返"), ship("耗尽")
    report("科技与配方解锁")
  end
  local a, b = storage.a, storage.b
  if not a then return end
  power_test(t,a,b)
  if t <= 500 then
    storage.chem.energy = 1000000
    storage.asm.energy = 1000000
  end
  if t == 500 then
    assert(storage.chem.get_output_inventory().remove{name=pack,count=1} == 1, "化工厂未产出燃料匣")
    assert(storage.asm.get_output_inventory().remove{name=drive,count=1} == 1, "组装机未产出推进器")
    report("地面制造成功")
    add(a.inv, pack, 50)
    add(a.inv, drive, 2)
    place(a,-3,drive,true)
    place(a,3,drive,true)
    b.e, b.v = place(b,-3,drive), place(b,3,"thruster")
    add(b.inv,pack,1)
    start(b)
  end
  if t == 790 then
    a.engines = a.p.surface.find_entities_filtered{name=drive}
    assert(#a.engines == 2 and a.inv.get_item_count(drive) == 0, "平台未建好两台推进器")
    for _, e in pairs(a.engines) do
      assert(left(e) == 0 and e.custom_status and e.custom_status.label[1] == "nct.idle")
    end
    assert(count(a) == 50 and count(b) == 0)
    assert(left(b.e) > 0 and left(b.v) == 0 and not b.v.custom_status)
    report("平台自动建造、原版混装与独立库存通过")
    start(a)
  end
  if t == 880 then assert(count(a)==50, "停靠时误扣") end
  if t == 1050 then
    assert(count(a)==48 and a.p.speed>0 and a.p.state==state.on_the_path)
    a.p.paused = true
  end
  if t == 1060 then a.saved = left(a.engines[1]) end
  if t == 1250 then
    assert(left(a.engines[1])==a.saved and count(a)==48, "暂停时耗料")
    a.p.paused=false
    report("成功离站，暂停期间未耗料")
  end
  if t == 1330 then
    assert(left(a.engines[1]) < a.saved and count(a)==48, "恢复时重复扣料")
  end
  if t == 1950 then
    assert(left(b.e)<0.001 and b.e.custom_status.label[1]=="nct.empty" and count(b)==0)
    assert(b.inv.get_item_count("rocket-fuel")==7 and left(b.v)==0)
    add(b.inv,pack,1,prototypes.quality.legendary and "legendary" or "normal")
    assert(count(b) == 1)
  end
  if t == 2020 then
    assert(count(b)==0 and left(b.e) > (prototypes.quality.legendary and 2900 or 1100), "补料后未成功重启")
    b.p.paused=true
    report("耗尽、重新装填与品质容量通过")
  end
  if t % 10 == 0 then
    -- 单独检查推进系统，排除小行星碰撞的干扰。
    for _, z in ipairs{a,b} do
      for _, rock in pairs(z.p.surface.find_entities_filtered{type="asteroid"}) do rock.destroy() end
    end
  end
  if t>1400 and not a.done and a.p.state==state.waiting_at_station and a.p.space_location then
    if a.p.space_location.name=="vulcanus" then
      if not a.at then
        a.at = {stock=count(a), left=left(a.engines[1]), tick=t}
        report("到达祝融星，余匣 "..count(a))
      elseif t > a.at.tick + 2 then
        assert(count(a)==a.at.stock and left(a.engines[1])==a.at.left, "停站耗料")
      end
    elseif a.p.space_location.name=="nauvis" and a.at then
      assert(count(a)<a.at.stock and count(a)>0)
      assert(a.inv.get_item_count("rocket-fuel")==7 and count(b)==0)
      assert(a.load.energy>30000 and a.inv.get_item_count(cell)<a.initial and a.inv.get_item_count(cell)>0)
      a.done=true
      a.p.paused=true
      report("往返通过，返回母星时剩余 "..count(a).." 匣")
    end
  end
  if t==14990 then assert(a.done, "未完成往返") end
end
script.on_event(defines.events.on_tick, function(ev) run(ev.tick) end)
