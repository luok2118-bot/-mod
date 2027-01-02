-- 在仓库根目录运行 lua 工具/燃料匣推进器回归测试.lua（Lua 5.4）。
-- 只模拟本模组使用的接口，不需要游戏文件。实际飞行和渲染仍需在游戏里确认。
local src = "模组/燃料匣推进器"
package.path = src .. "/?.lua;" .. package.path

function table.deepcopy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for k, v in pairs(value) do result[k] = table.deepcopy(v) end
  return result
end

function table.compare(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not table.compare(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function run(branch, fullquality, percent, duration)
  package.loaded.nct_config, package.loaded.nct_power = nil, nil
  defines = {}
  kg = 1000
  mods = {base = branch == "20" and "2.0.77" or "2.1.28"}
  mods["space-age"] = mods.base
  local original = {
    type = "thruster", name = "thruster",
    icon = "__space-age__/graphics/icons/thruster.png",
    max_performance = {fluid_usage = 2, effectivity = 0.51},
    graphics_set = {animation = {}, flame_effect = {1}, working_visualisations = {2}}
  }
  -- 这些标记用来检查原版字段是否被完整保留。
  local retained = {"tile_buildability_rules", "selection_box", "collision_box", "surface_conditions",
                    "plumes", "working_sound", "open_sound", "dying_explosion", "corpse"}
  for _, field in ipairs(retained) do original[field] = {field} end
  data = {raw = {
    quality = {normal = {level = 0}, ["quality-unknown"] = {level = 0}},
    generator = {["steam-turbine"]={}},
    thruster = {thruster = original},
    technology = {
      ["space-platform-thruster"] = {icon = "__space-age__/graphics/technology/space-platform-thruster.png"},
      ["rocket-fuel"] = {icon = "__base__/graphics/technology/rocket-fuel.png"},
      explosives = {}, ["fluid-handling"] = {}
    },
    item = {
      accumulator={},battery={},["steam-turbine"]={},["electric-engine-unit"]={},
      thruster = {type = "item", name = "thruster", icon = original.icon, order = "f", subgroup = "space"},
      ["rocket-fuel"] = {icon = "__base__/graphics/icons/rocket-fuel.png"},
      pump = {}, ["processing-unit"] = {}, explosives = {}, ["steel-plate"] = {}
    },
    tool = {}
  }}
  for _, name in ipairs({"automation", "logistic", "chemical", "space"}) do
    data.raw.tool[name .. "-science-pack"] = {}
  end
  if fullquality then
    for name, level in pairs({uncommon = 1, rare = 2, epic = 3, legendary = 5}) do
      data.raw.quality[name] = {level = level}
    end
  end
  function data:extend(entries)
    for _, entry in ipairs(entries) do
      local kind, name = entry.type, entry.name
      self.raw[kind] = self.raw[kind] or {}
      assert(not self.raw[kind][name], "重复原型 " .. name)
      self.raw[kind][name] = entry
    end
  end

  for _, name in ipairs{"nuclear-power","electric-energy-accumulators","electric-engine"} do
    data.raw.technology[name]={}
  end
  local function execute(script_file) return dofile(src.."/"..script_file..".lua") end
  local orig=table.deepcopy(data.raw)
  execute('settings')
  local cfgs=data.raw['int-setting']
  settings={startup={}}
  for k,v in pairs(cfgs) do
    assert(v.default_value>=v.minimum_value and v.default_value<=v.maximum_value)
    settings.startup[k]={value=v.default_value}
  end
  assert(settings.startup["nct-thrust-percent"].value == 75)
  settings.startup["nct-thrust-percent"].value = percent
  assert(settings.startup["nct-seconds-per-cartridge"].value == 20)
  settings.startup["nct-seconds-per-cartridge"].value = duration
  execute('data')
  local c=require('nct_config')
  assert(c.percent == percent and c.seconds == duration)
  local raw=data.raw
  local drive=raw.thruster[c.engine]
  local recipe=raw.recipe[c.cartridge]
  local engineitem=raw.item[c.engine]
  local pack=raw.item[c.cartridge]
  local tech=raw.technology[c.technology]
  local vanilla=raw.thruster.thruster
  -- 游戏加载原型时会拒绝数字类型的本地化参数，离线模拟也要检查类型。
  local function description(p, expected)
    assert(table.compare(p.localised_description, expected), p.type.."."..p.name.." 的本地化参数错误")
  end
  for _, p in ipairs{drive, engineitem, raw.recipe[c.engine]} do
    description(p, {"nct.drive-info", tostring(percent), tostring(duration)})
  end
  for _, p in ipairs{pack, recipe} do
    description(p, {"nct.pack-info", tostring(duration)})
  end
  description(tech, {"nct.research-info", tostring(percent), tostring(duration)})
  for k,entries in pairs(orig) do
    for n,p in pairs(entries) do
      assert(table.compare(raw[k][n],p),"覆盖了原版原型 "..k.."."..n)
    end
  end
  for _, field in ipairs(retained) do
    assert(table.compare(drive[field], vanilla[field]), field)
  end
  assert(table.compare(drive.graphics_set,vanilla.graphics_set))
  assert(table.compare(drive.graphics_set.flame_effect,vanilla.graphics_set.flame_effect))
  assert(table.compare(drive.graphics_set.working_visualisations,vanilla.graphics_set.working_visualisations))
  assert(drive.minable.result==c.engine and drive.placeable_by.item==c.engine and engineitem.place_result==drive.name)
  assert(#drive.fuel_fluid_box.pipe_connections==0 and #drive.oxidizer_fluid_box.pipe_connections==0)
  assert(drive.fuel_fluid_box.filter=="thruster-fuel" and drive.oxidizer_fluid_box.filter=="thruster-oxidizer")
  assert(drive.min_performance.fluid_usage==drive.max_performance.fluid_usage and drive.min_performance.effectivity==drive.max_performance.effectivity)
  local peak=vanilla.max_performance
  assert(math.abs(drive.max_performance.effectivity*drive.max_performance.fluid_usage/(peak.fluid_usage*peak.effectivity)-c.percent/100)<1e-8)
  assert(pack.weight==20000 and 1000000/pack.weight==50 and pack.stack_size==50)
  assert(engineitem.weight==200000 and engineitem.stack_size==10)
  assert(not pack.fuel_categories and not pack.fuel_category and not pack.fuel_value)
  assert(recipe.surface_conditions[1].property=="gravity" and recipe.surface_conditions[1].min==1)
  assert((branch=="20" and recipe.category=="chemistry" and not recipe.categories) or (branch=="21" and recipe.categories[1]=="chemistry" and not recipe.category))
  for _,pre in ipairs(tech.prerequisites) do assert(raw.technology[pre],pre) end
  for _,science in ipairs(tech.unit.ingredients) do assert((raw.tool or raw.item)[science[1]],science[1]) end
  for _,effect in ipairs(tech.effects) do
    local r=raw.recipe[effect.recipe]
    assert(r and r.enabled==false and r.allow_productivity==false)
    assert(r.results[1].name==r.name and raw.item[r.name])
    for _,i in ipairs(r.ingredients) do assert(raw.item[i.name],i.name) end
  end
  local generator,cell=raw["burner-generator"][c.generator],raw.item[c.cell]
  assert(generator.max_power_output=="5MW" and generator.max_health==500)
  assert(cell.weight==20000 and cell.stack_size==50 and tonumber(cell.fuel_value:match("[%d.]+"))==100)
  assert((branch=="20" and cell.fuel_category or cell.fuel_categories[1])==generator.burner.fuel_categories[1])
  assert(generator.energy_source.usage_priority=="secondary-output")
  for _,pre in ipairs(raw.technology[c.power_tech].prerequisites) do assert(raw.technology[pre],pre) end
  for _,name in ipairs{c.generator,c.cell} do
    local r=raw.recipe[name]
    assert(not r.enabled and not r.allow_productivity and r.results[1].name==name)
    for _,ingredient in ipairs(r.ingredients) do assert(raw.item[ingredient.name],ingredient.name) end
  end
  local function asset(path)
    local filename=path:gsub("^__NauvisCartridgeThruster__",src)
    local file=assert(io.open(filename,"rb"))
    assert(file:read(8)=="\137PNG\r\n\26\n",filename)
    file:close()
  end
  for _,p in ipairs{tech,engineitem,pack,drive,cell,generator,raw.technology[c.power_tech]} do
    asset(p.icon)
  end
  for _,layer in ipairs(generator.animation.layers) do asset(layer.filename) end
  for _,indicator in pairs(raw.sprite) do asset(indicator.filename) end
  -- 按原型耗量独立计算飞行时间，和模组显示的余量比较。
  local st={on_the_path=3,waiting_for_departure=4,no_schedule=5,no_path=6,waiting_at_station=7,paused=8}
  local ev={on_space_platform_built_entity=1,on_built_entity=2,on_robot_built_entity=3,script_raised_built=4,script_raised_revive=5,on_entity_cloned=6,on_space_platform_changed_state=7}
  defines.space_platform_state=st
  defines.entity_status_diode={green=1,yellow=2,red=3}
  defines.inventory={hub_main=47}
  defines.events=ev
  game={surfaces={{index=1,valid=true}}}
  prototypes={quality=raw.quality}
  storage={}
  local callbacks={}
  local init,config,step
  local time=0
  local function update(duration)
    for _=1,(duration or 30) do
      time=time+1
      step{tick=time}
    end
  end
  rendering={draw_sprite=function(options)
    local lamp={sprite=options.sprite,valid=true}
    lamp.destroy=function() lamp.valid=false end
    return lamp
  end}
  script={
    active_mods={base=mods.base},
    on_init=function(f) init=f end,
    on_configuration_changed=function(f) config=f end,
    on_event=function(id,f,filters)
      assert(id and not callbacks[id])
      if filters then assert(filters[1].filter=="name" and filters[1].name==c.engine) end
      callbacks[id]=f
    end,
    on_nth_tick=function(n,f) assert(n==1) step=f end
  }
  execute("control")
  local function platform(id,stock)
    local surface={index=id,valid=true,entities={},scans=0}
    local inv={valid=true,stock=stock,removed=0}
    local platform={surface=surface,index=id,state=st.waiting_at_station,valid=true,paused=false,inv=inv,flow=0}
    surface.platform=platform
    local hub={surface=surface,valid=true}
    hub.get_inventory=function(k) assert(k==47) return inv end
    platform.hub=hub
    inv.get_item_count=function(item)
      assert(item.name==c.cartridge and raw.quality[item.quality])
      return inv.stock[item.quality] or 0
    end
    inv.remove=function(item)
      if inv.deny then return 0 end
      assert(item.name==c.cartridge and item.count==1 and inv.stock[item.quality] > 0)
      inv.stock[item.quality]=inv.stock[item.quality]-1
      inv.removed=inv.removed+1
      return 1
    end
    surface.find_entities_filtered=function(filter)
      surface.scans=surface.scans+1
      assert(filter.name[1]==c.engine and filter.name[2]==c.generator)
      local list={}
      for _,ent in ipairs(surface.entities) do
        if ent.name==c.engine and ent.valid then list[#list+1]=ent end
      end
      return list
    end
    platform.force={get_item_production_statistics=function(s)
      assert(s==surface)
      return {on_flow=function(item,count)
        if branch=="20" then assert(item==c.cartridge) else assert(item.name==c.cartridge and raw.quality[item.quality]) end
        assert(count==-1)
        platform.flow=platform.flow+count
      end}
    end}
    game.surfaces[id]=surface
    return platform
  end
  local serial=0
  local function add(p,q,name)
    serial=serial+1
    local e={name=name or c.engine,valid=true,unit_number=serial,quality=assert(raw.quality[q or "normal"]),surface=p.surface,fluids={},force=p.force}
    e.to_be_deconstructed=function() return e.marked==true end
    e.get_fluid_contents=function() return table.deepcopy(e.fluids) end
    e.insert_fluid=function(f)
      assert(e.valid and e.name==c.engine)
      local box=(f.name==c.fuel and drive.fuel_fluid_box or drive.oxidizer_fluid_box)
      assert(f.amount>=0 and f.name==box.filter)
      local got=math.min(f.amount,box.volume-(e.fluids[f.name] or 0))
      if e.fail and f.name==c.oxidizer then got=got/2 end
      e.fluids[f.name]=(e.fluids[f.name] or 0)+got
      return got
    end
    e.clear_fluid_inside=function() e.fluids={} end
    p.surface.entities[#p.surface.entities+1]=e
    return e
  end
  local function left(e)
    return math.min(e.fluids[c.fuel] or 0,e.fluids[c.oxidizer] or 0)
  end
  local function change(p,new)
    local old=p.state
    p.state=new
    callbacks[ev.on_space_platform_changed_state]{platform=p,old_state=old,tick=time}
  end
  local function tick(p,n)
    for _=1,n do
      if p.state==st.on_the_path and not p.paused then
        for _,e in ipairs(p.surface.entities) do
          if e.valid and e.name==c.engine then
            local burn=(1+0.3*e.quality.level)*drive.max_performance.fluid_usage
            local used=math.min(burn,left(e))
            for _,key in ipairs{c.fuel,c.oxidizer} do
              e.fluids[key]=math.max(0,(e.fluids[key] or 0)-used)
            end
            e.burned=(e.burned or 0)+used
            if e.fluids[c.fuel]==0 then e.fluids[c.fuel]=nil end
            if e.fluids[c.oxidizer]==0 then e.fluids[c.oxidizer]=nil end
          end
        end
      end
      update(1)
    end
  end
  local function label(e,key)
    assert(e.custom_status,"未刷新 "..key)
    assert(e.custom_status.label[1]=='nct.'..key, e.custom_status.label[1]..' != '..key)
    return table.unpack(e.custom_status.label,2)
  end
  local a=platform(2,{normal=50,["rocket-fuel"]=120})
  local b=platform(3,{normal=5})
  local a1,a2,a0=add(a),add(a),add(a,'normal','thruster')
  local b1=add(b)
  init()
  tick(a,60)
  local count,eta=label(a1,'idle')
  assert(count==50 and eta==25*duration)
  assert(a.inv.removed==0 and not a0.custom_status)
  for _,s in ipairs{st.paused,st.no_schedule,st.waiting_at_station,st.no_path} do
    change(a,s)
    tick(a,30)
    assert(a.inv.removed==0)
  end
  a.paused=true
  change(a,st.on_the_path)
  tick(a,60)
  assert(a.inv.removed==0)
  a.paused=false
  change(a,st.waiting_for_departure)
  assert(a.inv.removed==2 and a.inv.stock.normal==48)
  change(a,st.on_the_path)
  assert(a.inv.removed==2)
  local spare,secs=label(a1,'flying')
  assert(spare==48 and secs==25*duration)
  tick(a,300)
  assert(left(a1)==duration*60-300 and left(a1)==left(a2))
  local saved=left(a2)
  change(a,st.paused)
  tick(a,600)
  assert(left(a2)==saved and a.inv.removed==2)
  change(a,st.waiting_at_station)
  config()
  update()
  assert(left(a1)==saved and a.inv.removed==2)
  change(a,st.on_the_path)
  local scans=a.surface.scans
  tick(a,25*duration*60-300-60)
  assert(a.inv.removed==50 and left(a1)==60 and left(a2)==60)
  assert(label(a1,'last')==1)
  tick(a,60)
  assert(left(a1)==0 and left(a2)==0)
  assert(a1.burned==duration*60*25 and a2.burned==a1.burned)
  assert(a.inv.stock['rocket-fuel']==120 and a.flow==-50 and a.surface.scans==scans)
  assert(not a0.custom_status and not next(a0.fluids))
  assert(b.inv.removed==0 and left(b1)==0)
  label(a2,'empty')
  a.inv.stock.normal=1
  tick(a,30)
  assert(left(a1)>0 and left(a2)==0 and a.inv.removed==51)
  a.inv.stock.normal=2
  tick(a,30)
  assert(left(a2)>0 and a.inv.stock.normal==1)
  change(a,st.waiting_at_station)
  -- 分别模拟液槽写入失败和库存扣减失败，检查两种情况都能回滚。
  b1.fail=true
  change(b,st.on_the_path)
  label(b1,'blocked')
  assert(b.inv.removed==0 and not next(b1.fluids))
  b1.fail=false
  b.inv.deny=true
  update()
  assert(b.inv.removed==0 and not next(b1.fluids))
  b.inv.deny=false
  update()
  assert(b.inv.removed==1 and left(b1)==duration*60)
  b1.valid=false
  update(150)
  assert(not storage.ships[3])
  local b2=add(b)
  callbacks[ev.on_space_platform_built_entity]{entity=b2}
  b2.marked=true
  update()
  assert(not b2.custom_status and b.inv.removed==1 and storage.ships[3] and left(b2)==0)
  b2.marked=false
  update()
  assert(left(b2)==duration*60 and b.inv.removed==2)
  callbacks[ev.on_entity_cloned]{destination=b2}
  update()
  assert(b.inv.removed==2)
  b.surface.valid=false
  update(150)
  assert(not storage.ships[3])
  -- 若脚本放置推进器时未触发建造事件，应在启航时重新发现。
  local d=platform(4,{normal=1})
  local d1=add(d)
  change(d,st.on_the_path)
  assert(d.inv.removed==1 and left(d1)>0)
  d.hub.valid=false
  update(150)
  assert(not storage.ships[4])
  if fullquality then
    local p=platform(5,{normal=1,uncommon=1,legendary=1})
    local e=add(p,'legendary')
    change(p,st.on_the_path)
    assert(left(e)==duration*60 and p.inv.stock.normal==0 and p.inv.stock.legendary==1)
    local n,t=label(e,"flying")
    assert(n==2 and t==math.floor(duration*4.8/2.5+0.0001))
    tick(p,math.ceil(duration*60/2.5/30)*30)
    assert(p.inv.stock.uncommon==0 and p.inv.stock.legendary==1)
    tick(p,math.ceil(duration*60*1.3/2.5/30)*30)
    assert(p.inv.stock.legendary==0 and left(e)>0)
    tick(p,duration*60)
    assert(math.abs(e.burned-duration*60*4.8)<0.005 and p.inv.removed==3)
    assert(left(e)<0.001)
    tick(p,30)  -- 各船的供料灯在各自的半秒时段内刷新
    label(e,'empty')
    local f=platform(6,{legendary=2})
    local fe=add(f,'legendary')
    change(f,st.on_the_path)
    assert(left(fe)==duration*60*2.5)
    tick(f,duration*120)
    assert(left(fe)==0 and fe.burned==duration*300 and f.flow==-2)
    for index,grade in ipairs({'normal','uncommon','rare','epic','legendary'}) do
      local k=platform(6+index,{[grade]=3})
      local ke=add(k,grade)
      change(k,st.on_the_path)
      tick(k,duration*60*3)
      assert(math.abs(ke.burned-3*duration*60*(1+0.3*ke.quality.level))<0.1)
      assert(k.inv.removed==3)
    end
  end
  print(("%s，%s，推力 %d%%，每匣 %d 秒，测试通过"):format(
    mods.base, fullquality and "全部品质" or "仅普通品质", percent, duration))
end

for _, pair in ipairs({{75, 20}, {50, 10}, {100, 60}, {83, 27}}) do
  run("20", true, pair[1], pair[2])
  run("21", true, pair[1], pair[2])
  run("21", false, pair[1], pair[2])
end
