-- 在独立存档内创建同规格船队。只在采样窗口外的四个检查点读取实体。
local pack, cell = "nct-propellant-cartridge", "nct-power-cartridge"
local function spawn(i)
  local p = assert(game.forces.player.create_space_platform{
    name="运输船-"..i, planet="nauvis", starter_pack="space-platform-starter-pack"
  })
  assert(p.apply_starter_pack())
  local tiles = {}
  for x=-13,12 do for y=-10,13 do
    tiles[#tiles+1] = {position={x,y}, name="space-platform-foundation"}
  end end
  p.surface.set_tiles(tiles)
  local function place(name,x,y)
    return assert(p.surface.create_entity{name=name,position={x,y},force="player",raise_built=true})
  end
  local s = {p=p, engines={}, inv=p.hub.get_inventory(defines.inventory.hub_main)}
  for _,x in ipairs{-9,-3,3,9} do
    s.engines[#s.engines+1] = place("nct-cartridge-thruster",x,11.5)
  end
  assert(s.inv.insert{name=pack,count=100}==100)
  if with_power then
    s.generator = place("nct-cartridge-generator",6.5,1.5)
    s.load = place("nct-test-load-2",-6,1)
    assert(s.inv.insert{name=cell,count=50}==50)
  end
  p.schedule = {current=1,records={
    {station="nauvis",wait_conditions={{type="time",ticks=1667}}},
    {station="vulcanus",wait_conditions={{type="time",ticks=2700}}}
  }}
  p.paused=false
  return s
end
script.on_event(defines.events.on_tick,function(ev)
  local t=ev.tick
  if t==1 then
    game.forces.player.research_all_technologies()
    storage.ships={}
    for i=1,ship_count do storage.ships[i]=spawn(i) end
  elseif t==147 or t==1602 or t==1711 or t==4262 then
    local flying=t>1667
    for _,s in ipairs(storage.ships) do
      if with_power then assert(s.load.energy>32000 and s.generator.burner.remaining_burning_fuel>0) end
      if flying then
        assert(s.p.state==defines.space_platform_state.on_the_path and s.p.speed>0)
        for _,e in ipairs(s.engines) do
          local fluids=e.get_fluid_contents()
          assert((fluids["thruster-fuel"] or 0)>0 and (fluids["thruster-oxidizer"] or 0)>0)
        end
      end
      local used=t==4262 and 12 or flying and 4 or 0
      assert(s.inv.get_item_count(pack)==100-used)
    end
    if t==4262 then log("NCT: 船队通过 "..ship_count.." 艘") end
  end
end)
