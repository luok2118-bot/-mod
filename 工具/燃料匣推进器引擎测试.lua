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
local function run(t)
  if t == 1 then
    local f = game.forces.player
    assert(not f.recipes[pack].enabled and not f.recipes[drive].enabled, "研究前已解锁配方")
    f.research_all_technologies()
    assert(f.technologies[tech].researched and f.recipes[pack].enabled and f.recipes[drive].enabled)
    storage.chem = plant(8, "chemical-plant", pack, {["rocket-fuel"]=1, explosives=2, ["steel-plate"]=1})
    storage.asm = plant(16, "assembling-machine-3", drive, {thruster=1, pump=2, ["processing-unit"]=5})
    storage.a, storage.b = ship("往返"), ship("耗尽")
    report("科技与配方解锁")
  end
  local a, b = storage.a, storage.b
  if not a then return end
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
        report("到达火神星，余匣 "..count(a))
      elseif t > a.at.tick + 2 then
        assert(count(a)==a.at.stock and left(a.engines[1])==a.at.left, "停站耗料")
      end
    elseif a.p.space_location.name=="nauvis" and a.at then
      assert(count(a)<a.at.stock and count(a)>0)
      assert(a.inv.get_item_count("rocket-fuel")==7 and count(b)==0)
      a.done=true
      a.p.paused=true
      report("往返通过，返回母星时剩余 "..count(a).." 匣")
    end
  end
  if t==14990 then assert(a.done, "未完成往返") end
end
script.on_event(defines.events.on_tick, function(ev) run(ev.tick) end)
