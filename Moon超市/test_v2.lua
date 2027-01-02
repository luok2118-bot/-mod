-- Offline tests. Do not paste into Moon.
local master_source=assert(io.open('master.lua')):read('*a')
local group_source=assert(io.open('group.lua')):read('*a')
local n=0
local function check(c,m) assert(c,m);n=n+1 end
local function signals(t)
    return setmetatable(t or {},{
        __index=function(self,k) return rawget(self,'normal/'..k) or 0 end,
        __pairs=function(self)
            for k,_ in next,self do if k:find('~',1,true) then error('Moon recipe-input iteration bug') end end
            return next,self,nil
        end})
end
local function material(name,amount,kind) return {name=name,amount=amount,type=kind or 'item'} end
local function recipe(name,ingredients,products,categories,energy)
    return {name=name,enabled=true,hidden=false,energy=energy or .5,ingredients=ingredients,
        products=products,categories=categories or {'crafting'},prototype={surface_conditions={}}}
end
local function fixture(source)
    local recipes={
        ['copper-cable']=recipe('copper-cable',{material('copper-plate',1)},{material('copper-cable',2)}),
        ['iron-stick']=recipe('iron-stick',{material('iron-plate',1)},{material('iron-stick',2)}),
        ['rail']=recipe('rail',{material('iron-stick',1),material('steel-plate',1),material('stone',1)},{material('rail',2)}),
        ['inserter']=recipe('inserter',{material('electronic-circuit',1),material('iron-gear-wheel',1),material('iron-plate',1)},
            {material('inserter',1)}),
        ['express-transport-belt']=recipe('express-transport-belt',
            {material('iron-gear-wheel',10),material('fast-transport-belt',1),material('lubricant',20,'fluid')},
            {material('express-transport-belt',1)},{'crafting-with-fluid'}),
        ['alias-recipe']=recipe('alias-recipe',{material('iron-plate',2)},{material('alias-item',1)}),
        ['slow-item']=recipe('slow-item',{material('iron-plate',1)},{material('slow-item',1)},nil,120),
        ['locked-item']=recipe('locked-item',{material('iron-plate',1)},{material('locked-item',1)}),
        ['alien-item']=recipe('alien-item',{material('iron-plate',1)},{material('alien-item',1)},{'alien-category'}),
        ['multi-item']=recipe('multi-item',{material('iron-plate',1)},{material('multi-item',1),material('stone',1)}),
    }
    recipes['locked-item'].enabled=false
    local items={}
    for _,r in pairs(recipes)do
        for _,list in ipairs({r.ingredients,r.products})do
            for _,v in ipairs(list)do if v.type=='item'then items[v.name]={} end end
        end
    end
    local counts={recipe_scans=0}
    setmetatable(recipes,{__pairs=function(t)counts.recipe_scans=counts.recipe_scans+1;return next,t,nil end})
    local machine={crafting_categories={crafting=true,['crafting-with-fluid']=true},ingredient_count=255,
        get_crafting_speed=function()return 1.25 end}
    local env=setmetatable({var={},out={},game={tick=0},red=signals(),green=signals(),
        counts=counts,_api={game={forces={player={recipes=recipes}},surfaces={nauvis={get_property=function()return 1000 end}}},
        prototypes={item=items,fluid={lubricant={}},entity={['assembling-machine-3']=machine}}}}, {__index=_G})
    local fn=assert(load(source,'moon-v3','t',env))
    local function run(tick,red,green)
        env.game.tick=tick
        if red then env.red=signals(red)end
        if green then env.green=signals(green)end
        fn();return env.out
    end
    return env,run
end
local function bus(targets,tick)
    local b={['@signal-E']=1,['@signal-V']=3,['@signal-T']=tick+1,['@signal-N']=0}
    for _,name in ipairs({'iron-plate','copper-plate','iron-stick','stone','steel-plate',
                           'electronic-circuit','iron-gear-wheel','fast-transport-belt'}) do
        b['#'..name]=-10000
    end
    for k,v in pairs(targets) do
        b[k]=v
        if v>0 then b['@signal-N']=b['@signal-N']+1 end
    end
    return b
end
local function to_wire(output,color)
    local r={}
    local prefix=color..'/'
    for k,v in pairs(output)do if k:sub(1,#prefix)==prefix then r[k:sub(#prefix+1)]=v end end
    return r
end

do
    local e,run=fixture(master_source)
    local o=run(0,{}, {['@signal-E']=1,['#rail']=100})
    check(o['red/@signal-E']==0,'H missing stops master')
    o=run(60,{['@signal-H']=1}, {['#rail']=100})
    check(o['red/@signal-E']==0,'E missing stops master')
    o=run(120,{['@signal-H']=1,['#rail']=50},{['@signal-E']=1,['#rail']=100})
    check(not o['red/#rail'],'exact 50% boundary does not start')
    o=run(180,{['@signal-H']=1,['#rail']=49})
    check(o['red/#rail']==51,'below threshold activates deficit')
    o=run(240,{['@signal-H']=1,['#rail']=80})
    check(o['red/#rail']==20,'active target continues above threshold')
    o=run(300,{['@signal-H']=1,['#rail']=100})
    check(not o['red/#rail'],'target reached removes demand')
    o=run(360,{['@signal-H']=1,['#rail']=80})
    check(not o['red/#rail'],'hysteresis prevents immediate restart')
    o=run(420,{['@signal-H']=1,['#rail']=0},{['@signal-E']=1,['@signal-R']=1,['#rail']=100})
    check(o['red/@signal-R']==1 and next(e.var.active)==nil,'R clears active state and broadcasts reset')
    o=run(480,{['@signal-H']=1},{['@signal-E']=1,['normal/#rail']=100})
    check(o['red/#rail']==100 and o['red/@signal-V']==3,'normal-quality typed signal and V3 header')
    check(o['red/@signal-T']~=0,'master heartbeat is nonzero')
    o=run(540,{['@signal-H']=1},{['@signal-E']=1})
    check(not o['red/#rail'] and next(e.var.active)==nil,'removed targets clear old outputs and state')
    check(e.counts.recipe_scans==0,'master never scans recipes')
end
do
    local e,run=fixture(group_source)
    local o=run(0,{}, {})
    check(o['green/@signal-A']==0,'no broadcast is idle')
    local d={['#inserter']=100}
    o=run(60,bus(d,60))
    check(e.var.current and e.var.current.data.name=='inserter','directly selects final inserter')
    check(o['green/@signal-A']==0,'new recipe drains before feed')
    o=run(180,bus(d,180))
    check(o['green/~inserter']==1 and o['green/@signal-A']==1,'starts final recipe without prerequisite crafting')
    check(o['red/#electronic-circuit']==25 and o['red/#iron-gear-wheel']==25,'requests external intermediates for 10sec buffer')
    check(not o['green/~copper-cable'],'does not recurse to copper cable')
    check(e.counts.recipe_scans==0,'same-name recipe avoids global recipe scan')
    check(not e.var.issues['#inserter'],'valid recipe has no false issue')
    o=run(240,bus(d,240),{['#inserter']=1})
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'live positive blacklist stops and clears requests')
    o=run(300,bus(d,300),{['#inserter']=-1})
    check(o['green/@signal-A']==0,'negative blacklist also blocks by default')
    o=run(360,bus(d,360),{})
    check(o['green/@signal-A']==1,'removing blacklist resumes same recipe without drain')
    o=run(420,bus({},420))
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'target completion stops feed immediately')
end
do
    local e,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=100}
    run(0,bus(d,0));run(120,bus(d,120))
    local o=run(3660,bus(d,3660))
    check(e.var.current.key=='#inserter','startup+stall window not yet expired')
    o=run(3720,bus(d,3720))
    check(e.var.current.key=='#inserter' and not next(e.var.cooldowns),'no timeout-based cooldown before first craft')
    o=run(36000,bus(d,36000))
    check(o['green/~inserter']==1 and o['green/@signal-A']==1,'no blind rotation after ten minutes')
    run(36060,bus({['#rail']=100},36060))
    check(e.var.current.key=='#rail','fulfilled order releases the first craft lock')
    o=run(36180,bus({['#rail']=100},36180))
    check(o['green/~rail']==1 and not o['green/~inserter'],'replacement actually starts after demand removal')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#rail']=100},0));run(120,bus({['#rail']=100},120))
    run(1900,bus({['#rail']=90},1900))
    run(1920,bus({['#rail']=90},1920))
    check(e.var.current and not e.var.cooldowns['#rail'],'stock progress resets stall timer')
    for t=1980,6000,60 do run(t,bus({['#rail']=90-(t-1920)/60*.1},t))end
    check(e.var.current and e.var.current.key=='#rail','continuous progress holds recipe beyond old V1 lease')
    local old=e.red
    run(6661,old)
    check(e.var.current==nil and e.out['green/@signal-A']==0,'frozen master heartbeat stops group')
end
do
    -- 外部消耗造成的公共缺口抖动不得冒充本组完工。
    local e,run=fixture(group_source)
    run(0,bus({['#rail']=100},0));run(120,bus({['#rail']=100},120))
    local i=0
    for t=180,3780,60 do
        i=i+1
        local d=(i%2==1) and 99 or 100
        run(t,bus({['#rail']=d,['#slow-item']=10},t))
    end
    check(e.var.current.key=='#rail' and not e.var.current.produced and not next(e.var.cooldowns),
        'consumption oscillation cannot unlock an unobserved first craft')
    run(7380,bus({['#rail']=100},7380))
    check(e.var.current and e.var.current.key=='#rail','consumption does not create a cooldown')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#express-transport-belt']=20,['#rail']=20},0))
    check(e.var.current and e.var.current.key=='#rail','unplumbed blue-belt task skipped for compatible rail')
    check(e.var.issues['#express-transport-belt']~=nil,'incompatible fluid recipe reported')
    local source=group_source:gsub('FLUID_INPUTS = %{%}', 'FLUID_INPUTS = {["lubricant"]=true}',1)
    local e2,r2=fixture(source)
    r2(0,bus({['#express-transport-belt']=20},0));local o=r2(120,bus({['#express-transport-belt']=20},120))
    check(o['green/~express-transport-belt']==1,'registered lubricant group accepts blue belt')
    check(o['red/#fast-transport-belt']~=nil and not o['red/=lubricant'],'request solids only; fluid uses pipes')
end
do
    local alternate_source=group_source:gsub('ALLOW_ALTERNATE_SEARCH = false','ALLOW_ALTERNATE_SEARCH = true',1)
    local e,run=fixture(alternate_source)
    run(0,bus({['#alias-item']=10},0))
    check(e.var.current and e.var.current.data.name=='alias-recipe','different recipe name found by cached alternate lookup')
    check(e.counts.recipe_scans==1,'alternate name index built once')
    run(120,bus({['#alias-item']=10},120));run(180,bus({['#alias-item']=9},180))
    check(e.counts.recipe_scans==1,'active production never rescans recipe catalogue')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#locked-item']=10,['#alien-item']=10,['#multi-item']=10},0))
    check(not e.var.current,'locked, wrong-machine, and multi-product tasks skipped')
    check(e.var.issues['#locked-item'] and e.var.issues['#alien-item'],'unavailable recipes recorded')
    e._api.game.forces.player.recipes['locked-item'].enabled=true
    run(60,bus({['#locked-item']=10},60),{['@signal-R']=1})
    check(next(e.var.cache)==nil,'local reset clears negative recipe cache')
    run(120,bus({['#locked-item']=10},120),{})
    check(e.var.current and e.var.current.key=='#locked-item','research change recognized after reset')
    run(180,bus({['#locked-item']=10},180),{['@signal-S']=1})
    check(not e.var.current and e.out['green/@signal-A']==0,'local S pauses')
end
do
    local e,run=fixture(group_source)
    run(0,bus({['#slow-item']=10},0));run(120,bus({['#slow-item']=10},120))
    run(3000,bus({['#slow-item']=10},3000))
    check(e.var.current and not e.var.cooldowns['#slow-item'],'slow recipe receives extended stall allowance')
    local source=group_source:gsub('REQUEST_MODE = "seconds"','REQUEST_MODE = "crafts"',1)
        :gsub('FIXED_CRAFTS = 20','FIXED_CRAFTS = 100',1)
    local e2,r2=fixture(source)
    r2(0,bus({['#rail']=200},0));local o=r2(120,bus({['#rail']=200},120))
    check(o['red/#iron-stick']==100,'fixed buffer can exceed old limit20')
    check(e2.var.current.key=='#rail','request buffer is not a production task quota')
end
do
    local em,rm=fixture(master_source)
    local eg,rg=fixture(group_source)
    local stock={['@signal-H']=1,['#rail']=0,['#steel-plate']=4,['#iron-stick']=4,['#stone']=4}
    local targets={['@signal-E']=1,['#rail']=10}
    local o=rm(0,stock,targets);rg(0,to_wire(o,'red'),{})
    o=rm(120,stock,targets);rg(120,to_wire(o,'red'),{})
    check(eg.out['green/~rail']==1 and eg.out['red/#iron-stick'],'master-to-group real protocol integration')
    stock['#rail']=10
    o=rm(180,stock,targets);rg(180,to_wire(o,'red'),{})
    check(eg.out['green/@signal-A']==0,'master completion propagates stop to group')
end
-- 只读设备替身。连线经过中继和环路，模拟 Moon 的隐藏核心、多个请求箱和机器。
-- 脚本只允许索取已有的两个输出点，不能创建接口、接线、设置配方或直接改物品。
local function attach(group,boxes,machines)
    local rig={reads=0,connections=0,units={},boxes={},net={valid=true,all_logistic_robots=64,available_logistic_robots=20}}
    local force,surface={},{}
    local function entity(id,kind,name)
        return {valid=true,unit_number=id,type=kind,name=name,force=force,surface=surface}
    end
    local function port(owner,id)
        return {valid=true,owner=owner,wire_connector_id=id,real_connections={}}
    end
    local function link(a,b)
        table.insert(a.real_connections,{target=b})
        table.insert(b.real_connections,{target=a})
    end
    local root=entity(group.uid or 60,'arithmetic-combinator','mlc')
    group.uid=root.unit_number
    rig.root=root
    rig.net.network_id=42
    rig.net.get_supply_counts=function(item)
        assert(item.quality=='normal')
        return {storage=1000000,buffer=0}
    end
    rig.red=port(root,3)
    rig.green=port(root,4)
    root.get_wire_connector=function(id,create)
        rig.connections=rig.connections+1
        if create~=false or (id~=3 and id~=4) then rig.wrong=true;error('wrong port') end
        if id==3 then return rig.red else return rig.green end
    end
    group._api.global={combinators={[group.uid]={e=root,vars={}}}}
    group._api.defines={wire_connector_id={combinator_output_red=3,combinator_output_green=4},
        inventory={chest=1},logistic_member_index={logistic_container=5},
        entity_status={working=1,item_ingredient_shortage=2,fluid_ingredient_shortage=3,
            no_power=4,full_output=5,disabled_by_control_behavior=6}}
    link(rig.red,port(entity(101,'constant-combinator','mlc-core'),1))
    link(rig.green,port(entity(102,'constant-combinator','mlc-core'),2))
    rig.relay=port(entity(103,'electric-pole','small-electric-pole'),1)
    link(rig.red,rig.relay)
    local last=rig.relay
    for i=1,boxes do
        local box=entity(200+i,'logistic-container','requester-chest')
        box.prototype={logistic_mode='requester'}
        box.stock={}
        box.point={valid=true,logistic_network=rig.net,targeted_items_deliver={}}
        box.get_inventory=function(index)
            assert(index==1)
            return {valid=true,get_item_count=function(item)
                assert(item.quality=='normal')
                rig.reads=rig.reads+1
                return box.stock[item.name] or 0
            end}
        end
        box.get_logistic_point=function(index)
            assert(index==5)
            return box.point
        end
        box.pin=port(box,1)
        link(last,box.pin)
        last=box.pin
        rig.boxes[i]=box
    end
    if boxes>0 then link(last,rig.red) end
    last=rig.green
    for i=1,machines do
        local unit=entity(400+i,'assembling-machine','assembling-machine-3')
        unit.products_finished=0
        unit.crafting_progress=0
        unit.status=2
        unit.get_recipe=function()
            local name=unit.override or group.var.output_recipe
            return group._api.game.forces.player.recipes[name],{name='normal'}
        end
        unit.pin=port(unit,2)
        link(last,unit.pin)
        last=unit.pin
        rig.units[i]=unit
    end
    if machines>1 then link(last,rig.green) end
    rig.stock_kit=function(index)
        local job=assert(group.var.current)
        for key,n in pairs(job.data.solids) do rig.boxes[index or 1].stock[key:sub(2)]=n end
    end
    rig.link=link
    return rig
end

-- V3 集成：用主控实际输出驱动组，缺料时禁止发出任何半套请求。
local function system(source)
    local master,broadcast=fixture(master_source)
    local group,consume=fixture(source or group_source)
    local function step(second,stock,targets,flags)
        local frame=broadcast(second*60,stock,targets)
        return consume(second*60,to_wire(frame,'red'),flags or {}),frame
    end
    return group,step,master
end

do
    local group,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=900,['#iron-gear-wheel']=9,
        ['rare/#electronic-circuit']=999,['#electronic-circuit']=-4}
    local targets={['@signal-E']=1,['#inserter']=100}
    local o,frame=step(0,stock,targets)
    check(not group.var.current and not o['red/#iron-plate'],'no partial order when missing circuits')
    check(group.var.issues['#inserter']=='缺料 #electronic-circuit','diagnostic identifies bottleneck')
    check(frame['red/#iron-plate']==-900 and not frame['red/#electronic-circuit'],
        'negative stock and other qualities excluded')
    stock['#electronic-circuit']=nil
    stock['normal/#electronic-circuit']=2
    step(1,stock,targets)
    o=step(3,stock,targets)
    check(o['red/#iron-plate']==2 and o['red/#iron-gear-wheel']==2 and o['red/#electronic-circuit']==2,
        'two complete sets cap every ingredient')
    stock['normal/#electronic-circuit']=nil
    for second=4,62 do
        o=step(second,stock,targets)
        assert(o['red/#electronic-circuit']==2 and o['green/@signal-A']==1,'protect in-flight material')
    end
    o=step(63,stock,targets)
    check(o['red/#iron-plate']==1 and not group.var.last_switch,'a long blind stall keeps one kit rather than rotating')
    o=step(123,stock,targets)
    check(o['red/#iron-plate']==1 and group.var.current.key=='#inserter' and not group.var.cooldowns['#inserter'],
        'material loss holds the only order without cooldown')
    o=step(300,stock,targets)
    check(o['red/#electronic-circuit']==1 and o['green/@signal-A']==1 and group.var.request_crafts==1,
        'persistent shortage keeps one request without restarting')
    stock['#inserter']=1
    stock['#electronic-circuit']=90
    o=step(301,stock,targets)
    check(o['red/#iron-plate']==9,'recovery follows new limiting ingredient')
    stock['#inserter']=99
    o=step(302,stock,targets)
    check(o['red/#iron-plate']==1,'tail below minimum buffer')
    stock['@signal-H']=nil
    o=step(303,stock,targets)
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'] and group.var.request_crafts==0,
        'stock disconnect clears requests and diagnostics')
end

do
    local g,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=1,['#iron-gear-wheel']=1,
        ['#iron-stick']=40,['#steel-plate']=40,['#stone']=40}
    local goals={['@signal-E']=1,['#inserter']=200,['#rail']=5}
    step(0,stock,goals)
    local o=step(2,stock,goals)
    check(o['green/~rail']==1 and o['red/#stone']==3,'skip unavailable job and round multi-yield up')
    stock['#electronic-circuit']=1
    stock['#rail']=5
    o=step(3,stock,goals)
    check(o['green/@signal-A']==0 and not o['red/#stone'],'drain clears old order')
    o=step(5,stock,goals)
    check(o['green/~inserter']==1 and not o['green/~rail'] and o['green/@signal-A']==1,
        'never output two recipe signals during switch')
    goals['#inserter']=nil
    o=step(6,stock,goals)
    check(not g.var.current and not o['red/#iron-plate'],'live cancellation cleans up')
end

do
    -- 铁棒既是目标又是铁路的原料，补满后同一信号由正变负。
    local g,step=system()
    local stock={['@signal-H']=1,['#iron-plate']=10,['#iron-stick']=2,['#stone']=5,['#steel-plate']=5}
    local goals={['@signal-E']=1,['#iron-stick']=10,['#rail']=10}
    local o,frame=step(0,stock,goals,{['#iron-stick']=1})
    check(frame['red/#iron-stick']==8 and not g.var.current,'active target protected from downstream')
    stock['#iron-stick']=10
    o,frame=step(1,stock,goals)
    check(frame['red/#iron-stick']==-10 and g.var.current.key=='#rail','stock released at completion')
    stock['#stone']=0
    o=step(3,stock,goals)
    check(not g.var.current and not o['red/#steel-plate'],'recheck inputs before first request')
    stock['#stone']=4
    step(4,stock,goals)
    o=step(6,stock,goals)
    check(o['red/#stone']==4,'stock restoration invalidates no recipe cache')
    goals['@signal-R']=1
    o=step(7,stock,goals)
    check(not g.var.current and not next(g.var.cache) and not o['red/#stone'],'reset during production')
end

do
    local g,run=fixture(group_source)
    local d={['#inserter']=200,['#rail']=50}
    local rig=attach(g,1,1)
    run(0,bus(d,0))
    rig.stock_kit()
    run(120,bus(d,120))
    d['#inserter']=199
    run(42*60,bus(d,42*60))
    run(81*60,bus(d,81*60))
    check(g.var.current.key=='#inserter','40 second delivery cadence protected after progress')
    for second=82,182 do
        if (second-2)%40==0 then d['#inserter']=d['#inserter']-1 end
        if second==182 then rig.units[1].products_finished=1 end
        run(second*60,bus(d,second*60))
    end
    check(g.var.current.key=='#rail' and not g.var.cooldowns['#inserter'],'productive jobs yield fairly')
    local old=bus(d,200)
    old['@signal-V']=2
    check(run(183*60,old)['green/@signal-A']==0 and not g.var.current,'old protocol refused')
    old['@signal-V']=3
    old['@signal-N']=1
    run(184*60,old)
    check(not g.var.current,'incomplete frame rejected')
    old['@signal-T']=0
    old['@signal-N']=2
    run(185*60,old)
    check(not g.var.current,'absent heartbeat refused')
end

do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=10,['#stone']=0}
    run(0,bus(d,0))
    run(120,bus(d,120))
    local o=run(62*60,bus(d,62*60))
    check(o['red/#iron-plate']==1 and o['green/@signal-A']==1 and not g.var.cooldowns['#inserter'],
        'incomplete alternative does not release job or trigger cooldown')
    d['#stone']=-1
    run(63*60,bus(d,63*60))
    check(not g.var.last_switch and g.var.current.key=='#inserter','a late alternative cannot bypass first craft lock')
    run(65*60,bus(d,65*60))
    run(125*60,bus(d,125*60))
    run(127*60,bus(d,127*60))
    run(188*60,bus(d,188*60))
    check(g.var.current.key=='#inserter','no speculative second attempt')
    d['#inserter']=99
    run(200*60,bus(d,200*60))
    check(not g.var.current.produced and not g.var.last_switch,'a public deficit drop is not completion')
end

do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local g,run=fixture(source)
    local d={['#rail']=17}
    run(0,bus(d,0))
    check(run(120,bus(d,120))['red/#stone']==3,'nine crafts shared across four identical boxes')
    source=group_source:gsub('FLUID_INPUTS = %{%}', 'FLUID_INPUTS = {["lubricant"]=true}',1)
        :gsub('MAX_REQUEST_PER_ITEM = 2000','MAX_REQUEST_PER_ITEM = 24',1)
    g,run=fixture(source)
    d={['#express-transport-belt']=100,['#iron-gear-wheel']=-9}
    run(0,bus(d,0))
    check(not g.var.current,'nine gears cannot fund a ten gear recipe')
    d['#iron-gear-wheel']=-1000
    run(60,bus(d,60))
    local o=run(180,bus(d,180))
    check(o['red/#iron-gear-wheel']==20 and o['red/#fast-transport-belt']==2,
        'per-item cap scales all ingredients in whole sets')
end

do
    local source=group_source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1)
    local g,run=fixture(source)
    run(0,bus({['#inserter']=80,['#rail']=700,['#slow-item']=1000,['#iron-plate']=0},0))
    check(g.var.current.key=='#rail','largest deficit only among feasible recipes')
    local slow,advance=fixture(group_source)
    advance(0,bus({['#slow-item']=1},0))
    advance(120,bus({['#slow-item']=1},120))
    local d={['#slow-item']=1,['#rail']=1}
    advance(200*60,bus(d,200*60))
    check(slow.var.current.key=='#slow-item','slow production protected from time slice')
    advance(320*60,bus(d,320*60))
    check(slow.var.current.key=='#slow-item','long stall does not break first craft lock')
end

-- 200 个目标中仅最后一个可做，每轮只查四个，短缓存配置也必须能查到末项。
do
    local source=group_source:gsub('CACHE_SECONDS = 60','CACHE_SECONDS = 1',1)
    local g,run=fixture(source)
    local d={['#rail']=12}
    for i=1,199 do
        local name=string.format('blocked-%03d',i)
        d['#'..name]=1
        g._api.prototypes.item[name]={}
    end
    for second=0,49 do
        run(second*60,bus(d,second*60))
        local count=0
        for _ in pairs(g.var.cache) do count=count+1 end
        assert(count<=(second+1)*4,'lookup budget exceeded')
    end
    check(g.var.current and g.var.current.key=='#rail','bounded lookup reaches last target')
    local m,master=fixture(master_source)
    m._api.prototypes.item=g._api.prototypes.item
    d['@signal-E']=1
    d['#inserter']=1
    check(master(0,{['@signal-H']=1},d)['red/@signal-E']==0,'201 targets stop master')
end

-- 在途取货导致库存归零可以等待；原料变成需要补库的成品时，保留在途首件，出货后让给上游。
do
    local g,step=system()
    local rig=attach(g,1,1)
    local goals={['@signal-E']=1,['#rail']=50,['#iron-stick']=10}
    local stock={['@signal-H']=1,['#iron-stick']=10,['#iron-plate']=30,['#stone']=30,['#steel-plate']=30}
    step(0,stock,goals)
    rig.stock_kit()
    check(step(2,stock,goals)['red/#iron-stick']==10,'inactive target available to downstream')
    stock['#iron-stick']=2
    local o=step(3,stock,goals)
    check(g.var.current.key=='#rail' and o['red/#iron-stick']==1,'keep one kit for the already issued order')
    stock['#rail']=2
    rig.units[1].products_finished=1
    o=step(4,stock,goals)
    check(g.var.current.key=='#iron-stick' and not o['red/#iron-stick'],'replenishment preempts downstream after delivery')
    rig.stock_kit()
    o=step(6,stock,goals)
    check(o['red/#iron-plate']==4 and not o['green/~rail'],'upstream ingredient is explicitly targeted')
    g._api.prototypes.entity['assembling-machine-3'].get_crafting_speed=function() error('bad quality') end
    o=step(7,stock,goals)
    check(o['green/@signal-A']==0 and not o['red/#iron-plate'],'bad speed lookup releases outputs')
end

-- 模拟读档重建普通表。每个字段必须能单独保存，不能引用游戏对象、函数或代理表。
local function copy_saved(value)
    if type(value)~='table' then
        assert(type(value)=='number' or type(value)=='string' or type(value)=='boolean')
        return value
    end
    assert(not getmetatable(value),'persistent proxy table')
    local copy={}
    for key,field in pairs(value) do copy[key]=copy_saved(field) end
    return copy
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    local saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    check(run(60,bus(d,60))['green/@signal-A']==0,'reload preserves drain')
    run(120,bus(d,120))
    saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    d['#iron-plate']=0
    check(run(180,bus(d,180))['red/#iron-plate']==25,'reload preserves outstanding requests')
    g.var.schema=201
    check(run(240,bus(d,240))['green/@signal-A']==0,'old state cannot bypass new stock checks')
end

do
    local g,run=fixture(group_source)
    local ingredients=g._api.game.forces.player.recipes.inserter.ingredients
    ingredients[#ingredients+1]=material('iron-plate',2)
    local d={['#inserter']=50,['#iron-plate']=-2}
    run(0,bus(d,0))
    check(not g.var.current,'duplicate ingredient quantities are summed')
    d['#iron-plate']=-8
    run(60,bus(d,60))
    local o=run(180,bus(d,180))
    check(o['red/#iron-plate']==6 and o['red/#iron-gear-wheel']==2,'merged materials cap complete sets')
end

-- 润滑油组独立交付，同一段调度代码的专用配置，按实际交付文件运行。
do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local marker='-- ==================== 以下为程序'
    check(oil:sub(assert(oil:find(marker,1,true)))==group_source:sub(assert(group_source:find(marker,1,true))),
        'oil preset scheduler stays in sync')
    local g,step=system(oil)
    local goals={['@signal-E']=1,['#express-transport-belt']=100}
    local stock={['@signal-H']=1,['#fast-transport-belt']=15,['#iron-gear-wheel']=9}
    local o=step(0,stock,goals)
    check(not g.var.current and not o['red/#fast-transport-belt'],'blue belt missing gears')
    stock['#iron-gear-wheel']=27
    stock['#fast-transport-belt']=0
    step(1,stock,goals)
    check(not g.var.current,'blue belt missing red belts')
    stock['#fast-transport-belt']=12
    step(2,stock,goals)
    o=step(4,stock,goals)
    check(o['green/~express-transport-belt']==1 and o['red/#iron-gear-wheel']==20
        and o['red/#fast-transport-belt']==2,'oil preset sizes whole blue belt kits')
    check(not o['red/=lubricant'] and not o['red/#lubricant'],'no fluid shipment')
    local plain,plain_step=system()
    plain_step(0,stock,goals)
    check(not plain.var.current,'ordinary group skips blue belts')
    goals['#rail']=10
    stock['#iron-stick']=20
    stock['#steel-plate']=20
    stock['#stone']=20
    step(64,stock,goals)
    o=step(66,stock,goals)
    check(not o['green/~rail'] and o['green/~express-transport-belt']==1
        and o['red/#iron-gear-wheel']==10,'blind oil recipe cannot turn a timeout into a handoff')
    local other,other_step=system(oil)
    other._api.game.forces.player.recipes['express-transport-belt'].ingredients[3].name='water'
    goals['#rail']=nil
    other_step(0,stock,goals)
    check(not other.var.current,'unconnected fluid refused by oil preset')
end

-- Moon 0.1.12 的输入迭代先缩写整张表。模拟英雄炮塔只有同名配方登记的存档。
do
    local hero='hero-turret-1-for-gun-turret'
    local registry={['~'..hero]=true,['#inserter']=true,['#iron-plate']=true,
        ['#iron-gear-wheel']=true,['#electronic-circuit']=true,['#rail']=true,
        ['#stone']=true,['#steel-plate']=true,['#iron-stick']=true}
    local function install(env)
        env._api.global={signals=registry}
        env._api.prototypes.item[hero]={hidden=true}
        env.pairs=function(t)
            if rawget(t,'_cache') then
                error('MOD BUG - signal string/abbrev mismatch: #'..hero..' != ~'..hero)
            end
            return pairs(t)
        end
    end
    local function wire(env,values)
        return setmetatable({_cache_tick=-1,_cache={}},{
            __index=function(t,key)
                if key:sub(1,1)=='#' and not registry[key] then error('Unknown signal: '..key) end
                t._cache_tick=env.game.tick
                t._cache=values
                return values[key] or 0
            end})
    end
    local m,send=fixture(master_source)
    install(m)
    local stock={['@signal-H']=1,['#'..hero]=3,['#iron-plate']=2,
        ['#iron-gear-wheel']=8,['#electronic-circuit']=6,['~inserter']=99}
    m.red=wire(m,stock)
    m.green=wire(m,{['@signal-E']=1,['#'..hero]=10,['#inserter']=5,['~inserter']=40})
    local ok,err=pcall(m.pairs,m.red)
    check(not ok and err:find('#'..hero..' != ~'..hero,1,true),'reproduce signal abbreviation mismatch')
    local output=send(0)
    check(output['red/#inserter']==5 and output['red/@signal-N']==1,'valid target survives collision')
    check(m.var.skipped_targets['#'..hero] and not output['red/#'..hero]
        and not output['red/~'..hero],'hidden item is diagnosed and never broadcast')
    check(output['red/#iron-plate']==-2 and not output['red/~inserter'],'keep typed stock, skip recipe')
    for _,source in ipairs({group_source,assert(io.open('group_lubricant.lua')):read('*a')}) do
        local g,run=fixture(source)
        install(g)
        local frame=to_wire(output,'red')
        frame['~inserter']=9
        frame['#'..hero]=-2
        g.red=wire(g,frame)
        run(0)
        local o=run(120)
        check(o['green/~inserter']==1 and o['red/#iron-plate']==2,'typed demand and stock survive collision')
        g.red=signals({['@signal-V']=3,['@signal-E']=1,['@signal-T']=5,['@signal-N']=1,
            ['#rail']=1,['~rail']=1})
        o=run(180)
        check(o['green/@signal-A']==0 and not o['red/#iron-plate'] and not g.var.current,
            'failed enumeration clears previous order')
    end
    -- 存档中的订单仍指向已隐藏原料时，也不能先索引失效的 # 键。
    do
        local live,step=fixture(group_source)
        install(live)
        local frame=to_wire(output,'red')
        live.red=wire(live,frame)
        step(0);step(120)
        registry['#electronic-circuit']=nil
        frame['#rail']=20
        frame['@signal-N']=2
        frame['#stone']=-20
        frame['#iron-stick']=-20
        frame['#steel-plate']=-20
        local frame2=step(180)
        check(live.var.current.key=='#rail' and not frame2['red/#electronic-circuit'],'removed signal during active order')
        registry['#electronic-circuit']=true
    end
    -- 原料本身缺登记时，跳过这一配方，后面的齐料目标仍能被选择。
    local g,run=fixture(group_source)
    install(g)
    g._api.game.forces.player.recipes.inserter.ingredients[1].name=hero
    g.red=wire(g,bus({['#inserter']=10,['#rail']=10},0))
    run(0)
    check(g.var.current.key=='#rail' and g.var.issues['#inserter'],'unregistered ingredient skipped')
    m.red=signals({['@signal-H']=1,['~inserter']=10})
    output=send(60)
    check(output['red/@signal-E']==0 and not output['red/#inserter'],'unreadable inventory stops master')
    m.red=wire(m,stock)
    output=send(120)
    check(output['red/@signal-E']==1 and output['red/#inserter']==5,'recover after wire repair')
end

-- 开工后断料与开工前缺料不同。前者可能只是机器人刚取货，暂时保留请求。
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    check(g.var.current.short_since==180 and g.var.current.missing=='#electronic-circuit',
        'record exact missing ingredient and start tick')
    -- 另一组出货、短缺品种变化和重新读档，都不应重置持续缺料时间。
    local saved=copy_saved(g.var)
    g,run=fixture(group_source)
    g.var=saved
    d['#electronic-circuit']=-50
    d['#iron-plate']=0
    d['#inserter']=75
    local o=run(17*60,bus(d,17*60))
    check(o['green/~inserter']==1 and o['green/@signal-A']==1 and g.var.current.short_since==180,
        'honor grace and persist shortage across reload and changed bottleneck')
    d['#inserter']=60
    o=run(18*60,bus(d,18*60))
    check(g.var.current.key=='#inserter' and o['green/@signal-A']==1 and o['red/#iron-plate'],
        'unverified public deliveries cannot bypass first dispatch grace')
    o=run(62*60,bus(d,62*60))
    check(g.var.current.key=='#inserter' and o['green/@signal-A']==1 and o['red/#iron-plate'],
        'no blind preemption without a first craft')
    d['#inserter']=0
    run(63*60,bus(d,63*60))
    o=run(65*60,bus(d,65*60))
    check(o['green/~rail']==1 and not o['green/~inserter'] and o['red/#stone']>0,
        'replacement starts with clean outputs')
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100,['#rail']=50}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    d['#electronic-circuit']=-8
    local o=run(17*60,bus(d,17*60))
    check(o['red/#electronic-circuit']==8 and not g.var.current.short_since and not g.var.issues['#inserter'],
        'partial restock reduces request and clears shortage')
    d['#electronic-circuit']=0
    o=run(18*60,bus(d,18*60))
    check(g.var.current.short_since==18*60 and o['green/~inserter']==1,'new outage gets a fresh grace period')
    d['#rail']=nil
    for t=19,78 do
        d['#inserter']=100-(t-18)
        o=run(t*60,bus(d,t*60))
        if t<78 then assert(o['green/@signal-A']==1,'solo in-flight protection ended early') end
    end
    check(g.var.current.short_since==18*60 and o['red/#iron-plate']>=1 and o['green/@signal-A']==1,
        'external deliveries do not reset shortage or cancel the sole job')
    d['#electronic-circuit']=-3
    o=run(79*60,bus(d,79*60))
    check(o['red/#iron-plate']==3 and o['green/@signal-A']==1,'resupply restores the running job immediately')
end
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local g,run=fixture(source)
    local d={['#inserter']=40,['#electronic-circuit']=-3}
    run(0,bus(d,0))
    check(not g.var.current and g.var.issues['#inserter'],'four boxes cannot start on three kits')
    d['#electronic-circuit']=-4
    run(60,bus(d,60))
    d['#electronic-circuit']=-3
    local o=run(180,bus(d,180))
    check(not g.var.current and not o['red/#iron-plate'],'drain rechecks all four boxes')
    d['#electronic-circuit']=-11
    run(240,bus(d,240))
    o=run(360,bus(d,360))
    check(o['green/@signal-A']==0 and o['red/#electronic-circuit']==1 and o['red/#iron-plate']==1,
        'low stock starts with a single kit while feed arms are stopped')
    o=run(660,bus(d,660))
    check(o['green/@signal-A']==1 and o['red/#electronic-circuit']==2 and o['red/#iron-plate']==2,
        'eleven kits yield only two full rounds per box')
    d['#electronic-circuit']=-3
    d['#rail']=100
    run(720,bus(d,720))
    run(27*60,bus(d,27*60))
    check(g.var.current.key=='#inserter','partial stock cannot bypass first delivery protection')
    run(71*60,bus(d,71*60))
    check(g.var.current.key=='#inserter' and not g.var.last_switch,
        'protect delivery without device reads')
    run(131*60,bus(d,131*60))
    check(g.var.current.key=='#inserter' and not next(g.var.cooldowns),'first shortage cannot cause blind rotation')
end
do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local g,run=fixture(oil)
    local rig=attach(g,1,1)
    local d={['#express-transport-belt']=100}
    run(0,bus(d,0))
    rig.stock_kit()
    run(120,bus(d,120))
    local o=run(62*60,bus(d,62*60))
    check(g.var.current and o['red/#fast-transport-belt']==1 and o['green/@signal-A']==1,
        'single oil job stays enabled after stall')
    o=run(121*60,bus(d,121*60))
    check(not next(g.var.cooldowns) and o['red/#iron-gear-wheel']==10,'oil group keeps one whole kit')
    d['#express-transport-belt']=99
    rig.units[1].products_finished=1
    o=run(122*60,bus(d,122*60))
    check(o['green/@signal-A']==1 and o['red/#fast-transport-belt']>1,'oil progress restores normal buffer')
    d['#iron-gear-wheel']=-9
    d['#rail']=100
    run(123*60,bus(d,123*60))
    run(138*60,bus(d,138*60))
    check(g.var.current.key=='#rail','oil group yields on a subsequent gear shortage')
end
do
    local g,run=fixture(group_source)
    local d={['#slow-item']=20}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#rail']=10
    d['#iron-plate']=0
    run(180,bus(d,180))
    local o=run(98*60,bus(d,98*60))
    check(o['green/@signal-A']==1 and g.var.current.key=='#slow-item','allow a full 96 second slow cycle')
    run(99*60,bus(d,99*60))
    check(g.var.current.key=='#slow-item','first delivery also protects slow observation window')
    run(320*60,bus(d,320*60))
    check(g.var.current.key=='#slow-item','slow first craft has no timer-based release')
end

-- 已有真实产出后长期断料，可以由后来出现的齐料订单接替。
do
    local g,run=fixture(group_source)
    local rig=attach(g,1,1)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    rig.stock_kit()
    run(120,bus(d,120))
    rig.units[1].products_finished=1
    run(150,bus(d,150))
    rig.boxes[1].stock={}
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    local o=run(3600*60,bus(d,3600*60))
    check(g.var.current.started==120 and o['red/#electronic-circuit']==1 and o['green/@signal-A']==1,
        'one hour wait retains the existing order')
    d['#rail']=40
    d['#locked-item']=5
    o=run(3601*60,bus(d,3601*60),{['#rail']=1})
    check(g.var.current.key=='#inserter' and not next(g.var.cooldowns),'blacklisted and locked items cannot displace waiter')
    d['#stone']=0
    run(3602*60,bus(d,3602*60),{})
    check(g.var.current.key=='#inserter','alternative must be stocked')
    d['#stone']=-50
    o=run(3603*60,bus(d,3603*60))
    check(g.var.current.key=='#rail' and not o['red/#iron-plate'] and o['green/@signal-A']==0,
        'newly feasible order wins immediately')
    rig.stock_kit()
    o=run(3605*60,bus(d,3605*60))
    check(o['green/~rail']==1 and o['red/#stone']==20,'replacement starts after drain with own buffer')
end
do
    local g,run=fixture(group_source)
    local d={['#inserter']=100}
    run(0,bus(d,0))
    run(120,bus(d,120))
    d['#electronic-circuit']=0
    run(180,bus(d,180))
    run(300*60,bus(d,300*60))
    local o=run(301*60,bus({},301*60))
    check(not g.var.current and not o['red/#electronic-circuit'] and o['green/@signal-A']==0,
        'waiting ends immediately when demand is removed')
end

-- 每个箱子的原料轮数决定优先级，缺口和实际请求量独立计算。
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 10',1)
    local d={['#inserter']=1000,['#rail']=1,['#electronic-circuit']=-29,['#stone']=-30}
    local g,run=fixture(source)
    run(0,bus(d,0))
    check(g.var.current.key=='#rail','three rounds outrank two even for a small remaining order')
    local o=run(120,bus(d,120))
    check(o['red/#stone']==1 and o['green/@signal-A']==1,'abundant tail does not trigger low-stock priming')
    d['#electronic-circuit']=-99
    d['#stone']=-100
    g,run=fixture(source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1))
    run(0,bus(d,0))
    check(g.var.current.key=='#rail','ten rounds outrank nine in largest deficit mode')
    d['#electronic-circuit']=-100
    g,run=fixture(source:gsub('SELECTION_MODE = "round_robin"','SELECTION_MODE = "largest_deficit"',1))
    run(0,bus(d,0))
    check(g.var.current.key=='#inserter','same supply tier respects largest deficit')
    d['#electronic-circuit']=-10
    g,run=fixture(source:gsub('MAX_NEW_LOOKUPS_PER_POLL = 4','MAX_NEW_LOOKUPS_PER_POLL = 1',1))
    o=run(0,bus(d,0))
    check(not g.var.current and not o['red/#iron-plate'],'defer thin stock until next lookup')
    run(60,bus(d,60))
    check(g.var.current.key=='#rail','later abundant target discovered under lookup budget')
    g,run=fixture(source)
    for i=1,3 do
        local t=i*6000
        run(t,bus(d,t),{})
        check(g.var.current.key=='#rail','abundant task wins before skip limit')
        run(t+120,bus(d,t+120))
        run(t+180,bus(d,t+180),{['@signal-S']=1})
    end
    run(24000,bus(d,24000),{})
    check(g.var.current.key=='#inserter','three real bypasses raise priority across cache refreshes')
end

-- 模拟分散配送。三种料分别优先送到不同箱，每秒每种送一件。
-- 进料臂开启时立即取走，关闭时该箱保留货物，后续配送会找其他空箱。
local function split_delivery(prime_seconds)
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
        :gsub('PRIME_SECONDS = 5','PRIME_SECONDS = '..prime_seconds,1)
    local g,run=fixture(source)
    local stock={['#iron-plate']=4,['#electronic-circuit']=4,['#iron-gear-wheel']=4}
    local boxes,machines={},{}
    for i=1,4 do boxes[i]={};machines[i]={} end
    for second=0,7 do
        local d={['#inserter']=40}
        for k,v in pairs(stock) do d[k]=-v end
        local o=run(second*60,bus(d,second*60))
        for start,key in ipairs({'#iron-plate','#electronic-circuit','#iron-gear-wheel'}) do
            for offset=0,3 do
                local box=boxes[1+(start-1+offset)%4]
                if stock[key]>0 and (box[key] or 0)<(o['red/'..key] or 0) then
                    box[key]=(box[key] or 0)+1
                    stock[key]=stock[key]-1
                    break
                end
            end
        end
        if o['green/@signal-A']==1 then
            for i,box in ipairs(boxes) do
                for key,count in pairs(box) do
                    machines[i][key]=(machines[i][key] or 0)+count
                    box[key]=0
                end
            end
        end
    end
    local complete=0
    for _,m in ipairs(machines) do
        if m['#iron-plate'] and m['#electronic-circuit'] and m['#iron-gear-wheel'] then
            complete=complete+1
        end
    end
    return complete
end
check(split_delivery(0)==0,'adversarial delivery fragments the four kits without priming')
check(split_delivery(5)==4,'staged requests keep four complete kits in this delivery model')

do
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    local source=oil:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 10',1)
    local g,run=fixture(source)
    local d={['#express-transport-belt']=80,['#iron-gear-wheel']=-100,['#fast-transport-belt']=-10}
    run(0,bus(d,0))
    local o=run(120,bus(d,120))
    check(o['red/#iron-gear-wheel']==10 and o['red/#fast-transport-belt']==1 and
        not o['red/=lubricant'] and o['green/@signal-A']==0,'oil group primes one correctly scaled kit')
    d['#iron-gear-wheel']=0
    d['#fast-transport-belt']=0
    local saved=copy_saved(g.var)
    g,run=fixture(source)
    g.var=saved
    o=run(360,bus(d,360))
    check(o['red/#iron-gear-wheel']==10 and o['green/@signal-A']==0,'reload retains priming when bots collect stock')
    o=run(420,bus(d,420))
    check(o['green/@signal-A']==1 and g.var.current.started==420 and o['red/#iron-gear-wheel']==10,
        'start after staging with in-flight material')
    o=run(60000,bus(d,60000))
    check(o['green/@signal-A']==1 and o['red/#iron-gear-wheel']==10,'no alternative keeps waiting')
    d['#rail']=40
    run(60060,bus(d,60060))
    check(g.var.current.key=='#express-transport-belt','waiting oil group keeps first craft without proof of output')
end
do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1)
    local d={['#rail']=20,['#steel-plate']=-5}
    for _,flag in ipairs({'@signal-S','@signal-R','#rail'}) do
        local g,run=fixture(source)
        run(0,bus(d,0))
        run(120,bus(d,120))
        local o=run(180,bus(d,180),{[flag]=1})
        check(not g.var.current and not o['red/#stone'] and o['green/@signal-A']==0,
            'interrupt priming with '..flag)
    end
end

-- 送货闭环：取货后可用量归零。红线请求过早撤销时模拟回收原料，再次下单重新计时。
-- 每种配方独占一项短缺原料。只有保持请求直至送达、配方匹配且 A=1 才计为产出。
local function delivery_case(source,product,ingredient,travel,dual)
    local group,step=system(source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 4',1))
    local goals={['@signal-E']=1,['#rail']=20,[product]=20}
    local rig
    if dual then goals['#iron-stick']=4;rig=attach(group,4,4) end
    local stock={['@signal-H']=1,['#iron-stick']=4,['#iron-plate']=100,['#stone']=10,
        ['#steel-plate']=10,['#iron-gear-wheel']=40,['#fast-transport-belt']=4,['#electronic-circuit']=4}
    local flight,arrival
    local returns=0
    for sec=0,360 do
        if rig and flight then
            if sec>=arrival then
                rig.stock_kit()
                rig.boxes[1].point.targeted_items_deliver={}
            else
                rig.boxes[1].point.targeted_items_deliver={{name=flight:sub(2),quality='normal',count=1}}
            end
        end
        local o=step(sec,stock,goals)
        if flight and not o['red/'..flight] then
            stock[flight]=stock[flight]+4
            flight=nil
            returns=returns+1
        end
        if not flight then
            for _,key in ipairs({'#iron-stick',ingredient}) do
                if o['red/'..key] and stock[key]>=4 then
                    stock[key]=stock[key]-4
                    flight=key
                    arrival=sec+travel
                    break
                end
            end
        end
        if flight and sec>=arrival and o['green/@signal-A']==1 then
            local item=flight=='#iron-stick' and '#rail' or product
            assert(o['green/~'..item:sub(2)]==1,'delivery to wrong recipe')
            local previous=group.var.last_switch
            stock[item]=1
            if rig then rig.units[1].products_finished=1 end
            step(sec+1,stock,goals)
            return sec,returns,group.var,previous
        end
    end
    error('no completed delivery within 360 seconds')
end

do
    local second,returns,state,previous=delivery_case(group_source,'#inserter','#electronic-circuit',35)
    check(second==37 and returns==0 and not previous,'35 s delivery survives initial shortage')
    local oil=assert(io.open('group_lubricant.lua')):read('*a')
    second,returns,state,previous=delivery_case(oil,'#express-transport-belt','#fast-transport-belt',35)
    check(second==37 and returns==0 and not previous,'oil group waits for first red belts')
    second,returns,state,previous=delivery_case(group_source,'#rail','#iron-stick',35,true)
    check(second==37 and returns==0 and state.current.key=='#iron-stick',
        'dual target can finish the first delivery before upstream takes priority')
    second,returns,state,previous=delivery_case(group_source,'#inserter','#electronic-circuit',85)
    check(second==87 and returns==0 and not previous,'85 second delivery protected even in signals-only mode')
    check(not state.last_switch and not state.current.produced,'public deficit cannot confirm own delivery')
    local g,run=fixture(group_source)
    local orders={['#inserter']=20,['#rail']=20}
    for _,s in ipairs({0,2,62}) do run(s*60,bus(orders,s*60)) end
    previous=g.var.last_switch
    check(not previous and g.var.current.key=='#inserter','timeout is not a reason for rotating')
end
do
    -- 验证保护窗口不能压过用户指令、主控联锁或任务撤销。
    local d={['#inserter']=100}
    for _,flag in ipairs({'@signal-S','@signal-R','#inserter','lost','cancel'}) do
        local g,run=fixture(group_source)
        run(0,bus(d,0))
        run(120,bus(d,120))
        local waiting=bus(d,180)
        waiting['#electronic-circuit']=0
        run(180,waiting)
        local frame=bus(d,1200)
        frame['#electronic-circuit']=0
        if flag=='lost' then frame=waiting end
        if flag=='cancel' then frame=bus({},1200) end
        local o=run(1200,frame,{[flag]=1})
        check(not g.var.current and not o['red/#iron-plate'] and o['green/@signal-A']==0,
            'first delivery interrupted by '..flag)
    end
end

-- 只有该箱对应的普通品质原料计入在途。按秒注入延迟接单、配送、最后落箱、开工和完工。
-- 中途换配方会让机器人退料并从零排队，因此这个模型可以直接检验“来不及送”的反馈循环。
local oil_source=assert(io.open('group_lubricant.lua')):read('*a')
local function delayed_model(source,key,raw,wait,travel)
    local g,run=fixture(source)
    local rig=attach(g,4,4)
    local target='#'..key
    local started,sent,landed,done,returns=nil,nil,nil,0,0
    local previous,changes
    changes=0
    local orders={['#rail']=1000,[target]=1000}
    for t=0,wait+travel+90 do
        rig.net.available_logistic_robots=t<wait+2 and 0 or 8
        local box=rig.boxes[1]
        if started then
            if not sent and t>=started+wait+1 then
                sent=t
                orders['#'..raw]=0
                box.point.targeted_items_deliver={{name=raw,quality='normal',count=1}}
            end
            if sent and t>=sent+travel and not landed then
                landed=t
                box.point.targeted_items_deliver={}
                for name,amount in pairs(g.var.current.data.solids) do box.stock[name:sub(2)]=amount end
            elseif landed and t==landed+1 then
                box.stock={}
                rig.units[1].crafting_progress=.4
            elseif landed and t==landed+2 then
                rig.units[1].crafting_progress=0
                rig.units[1].products_finished=1
                done=1
            end
        end
        -- 别组持续出货，公共缺口每秒都变小。本组进度只能由自己的设备证明。
        orders[target]=1000-t
        local o=run(t*60,bus(orders,t*60))
        if t==20 then g.var=copy_saved(g.var) end
        if o['green/@signal-A']==1 then
            if previous and g.var.output_recipe~=previous then changes=changes+1 end
            previous=g.var.output_recipe
        end
        if started and done==0 and not o['red/#'..raw] then
            returns=returns+1
            started,sent,landed=nil,nil,nil
            orders['#'..raw]=-10000
            box.point.targeted_items_deliver={}
        end
        if not started and o['red/#'..raw] then started=t end
        if done==1 then
            return returns,changes,t,g.var.feedback.finished,rig
        end
    end
    return returns,changes,-1,false,rig
end
do
    for _,v in ipairs({{group_source,'inserter','electronic-circuit',0,85},
                        {group_source,'inserter','electronic-circuit',245,210},
                        {oil_source,'express-transport-belt','fast-transport-belt',0,215}}) do
        local returns,changes,second,local_done,rig=delayed_model(table.unpack(v))
        check(returns==0 and changes==0 and second==v[4]+v[5]+5 and local_done,
            'uninterrupted '..v[2]..' delivery, wait='..v[4]..', travel='..v[5])
        check(not rig.wrong and rig.reads>0,'output-only queries without creation')
        print('Delivery model: '..v[2]..' queue '..v[4]..'s, flight '..v[5]..'s, finished '..second..
            's, '..returns..' returns, '..changes..' recipe changes')
    end
end

local function wired(source,n,d,empty)
    local g,run=fixture(source or group_source)
    local rig=attach(g,n,n)
    local demand=d or {['#inserter']=5000,['#rail']=5000}
    local function step(t,flags)
        return run(t*60,bus(demand,t*60),flags or {})
    end
    step(0)
    if not empty then rig.stock_kit() end
    return g,rig,step,demand,run
end
do
    -- 设备充足时首单、持续生产和收尾都按实际产能给量，不能一律限制为一套。
    local g,rig,step,d=wired(group_source,10)
    local o=step(2)
    check(g.var.feedback.boxes==10 and g.var.feedback.machines==10 and o['red/#iron-plate']==25,
        'automatic box count through relays and cycles keeps full 10 second buffer')
    step(3)
    local reads=rig.connections
    for t=4,181 do
        rig.units[1].products_finished=t-3
        local frame=step(t)
        assert(frame['red/#iron-plate']==25 and frame['green/@signal-A']==1 and frame['green/~inserter']==1,
            'healthy production interrupted at '..t)
    end
    check(rig.connections-reads<=88 and g.var.current.produced,'sample every five seconds on healthy runs')
    print('Healthy model: 10 machines, 178 productive polls, '..(rig.connections-reads)/2 ..
        ' device samples, all requests at 25 crafts per box')
    rig.units[1].products_finished=180
    o=step(182)
    check(o['green/@signal-A']==0 and g.var.current.key=='#rail' and g.var.last_switch.reason=='时间片',
        'healthy 180 second time slice hands off at completed cycle')
    local h,r,t,dem=wired(group_source,4)
    t(2);t(3);r.units[1].products_finished=1;t(4)
    dem['#inserter']=5
    check(t(5)['red/#iron-plate']==2,'sample skipping still enforces the remaining demand per box')
    dem['#inserter']=0
    check(t(6)['green/@signal-A']==0 and h.var.current.key=='#rail','completion checked even between samples')
end

do
    -- 运力从零恢复。正常下单后才出现繁忙时也不能撤掉已发的请求。
    local g,r,step,d=wired(group_source,2,nil,true)
    r.net.available_logistic_robots=0
    check(step(2)['red/#iron-plate']==1,'busy dispatch starts small')
    r.net.all_logistic_robots=0
    step(3000)
    check(g.var.current.key=='#inserter' and g.var.feedback.offline==2,'no robots cannot cause endless switching')
    r.net.all_logistic_robots=3;r.net.available_logistic_robots=1
    check(step(3001)['red/#iron-plate']==1 and g.var.current.key=='#inserter','recovery preserves the verified first request')
    r.stock_kit()
    check(step(3002)['red/#iron-plate']==25,'first complete kit restores the normal buffer')
    r.net.available_logistic_robots=0
    check(step(3003)['red/#iron-plate']==25,'last free robot now busy cannot shrink a dispatched order')
end

do
    -- 部分原料送错箱时不能跨箱拼套。无关货物、错误品质都不能帮助续期。
    local g,r,step,d=wired(group_source,2,nil,true)
    step(2)
    d['#electronic-circuit']=0
    r.boxes[1].stock={['iron-gear-wheel']=1,['iron-plate']=1}
    r.boxes[2].stock={['electronic-circuit']=1}
    r.boxes[1].point.targeted_items_deliver={{name='electronic-circuit',quality='rare',count=1},
        {name='stone',quality='normal',count=5}}
    step(3)
    local f=g.var.feedback
    check(f.inbound==0 and f.covered==0 and f.ready==0 and f.fill==3,'split and non-normal deliveries rejected')
    step(62)
    check(g.var.current.phase=='stage' and g.var.output_recipe=='','partial kits wait without outputting a recipe')
    d['#iron-plate']=0
    step(63);step(79)
    check(g.var.current.key=='#rail' and g.var.output_recipe=='','two unavailable parts split across boxes never form one kit')
end
do
    local g,r,step,d=wired(group_source,1,nil,true)
    step(2)
    d['#electronic-circuit']=0
    r.boxes[1].stock={['iron-gear-wheel']=1,['iron-plate']=1}
    local point=r.boxes[1].point
    local pending={{name='electronic-circuit',quality='normal',count=42}}
    point.targeted_items_deliver=pending
    step(3)
    check(g.var.feedback.covered==1 and g.var.feedback.inbound==1 and g.var.feedback.ready==0,'inbound capped to one useful kit')
    point.targeted_items_deliver={}
    step(60)
    point.targeted_items_deliver=pending
    step(61)
    point.targeted_items_deliver={}
    step(62)
    check(g.var.current.key=='#inserter','one missed dispatch sample does not cause a return')
    point.targeted_items_deliver=pending
    for t=63,302 do
        if t%2==0 then point.targeted_items_deliver={} else point.targeted_items_deliver=pending end
        step(t)
        assert(g.var.current.key=='#inserter')
    end
    point.targeted_items_deliver=pending
    step(303)
    check(g.var.current.key=='#inserter' and not g.var.last_switch and g.var.output_recipe=='',
        'dispatch still pending after 300 seconds never forces a recipe switch')
end
do
    local g,r,step,d=wired(group_source,1,nil,true)
    step(2)
    d['#electronic-circuit']=0
    r.boxes[1].point.targeted_items_deliver={{name='electronic-circuit',quality='normal',count=1}}
    step(3)
    step(302)
    r.boxes[1].point.targeted_items_deliver={}
    r.boxes[1].stock={['iron-gear-wheel']=1,['iron-plate']=1,['electronic-circuit']=1}
    step(303)
    check(g.var.feedback.ready==1 and g.var.current.key=='#inserter','arrival at deadline receives handover time')
    r.boxes[1].stock={}
    step(304)
    r.boxes[1].stock={['iron-gear-wheel']=1,['iron-plate']=1,['electronic-circuit']=1}
    step(318)
    check(g.var.current.key=='#inserter' and not g.var.current.produced,'movement in a box cannot confirm production')
end

-- 断电/出料堵塞与缺流体分开处理。全组堵死换配方无益，单机停机不能拖累其他机器。
do
    for _,status in ipairs({4,5,6}) do
        local g,r,step,d=wired(group_source,2)
        step(2)
        for _,unit in ipairs(r.units) do unit.status=status end
        step(3)
        local o=step(600)
        check(g.var.feedback.blocked==2 and o['red/#iron-plate']==1 and o['green/~inserter']==1,
            'blocked machines keep one kit and avoid rotations '..status)
        r.units[2].status=1
        o=step(601)
        check(g.var.feedback.blocked==1 and o['red/#iron-plate']==25 and o['green/~inserter']==1,
            'one machine recovers with fresh dispatch grace '..status)
        r.units[2].crafting_progress=.3
        step(632)
        check(g.var.current.key=='#inserter','motion on a single machine holds recipe')
    end
    local g,r,step,d=wired(oil_source,2,{['#express-transport-belt']=500,['#rail']=500})
    step(2)
    r.units[1].products_finished=1
    for _,unit in ipairs(r.units) do unit.status=3 end
    local recipes=g._api.game.forces.player.recipes
    recipes['oil-part']=recipe('oil-part',recipes['express-transport-belt'].ingredients,{material('oil-part',1)},
        {'crafting-with-fluid'})
    g._api.prototypes.item['oil-part']={}
    d['#oil-part']=10
    d['#rail']=nil
    step(3)
    local o=step(62)
    check(g.var.feedback.dry==2 and g.var.current.key=='#express-transport-belt' and
        o['red/#iron-gear-wheel']==10 and not o['red/=lubricant'] and g.var.issues['#oil-part']=='缺料 =lubricant',
        'no switch from one starved oil recipe to another')
    d['#rail']=300
    step(63)
    check(g.var.current.key=='#rail' and g.var.last_switch.reason=='机器缺流体','dry machines take a solid alternative')
end
do
    -- 机器缓慢爬升超过时间片，期间原料被其他组抢走。避免半途撤掉正在做的配方。
    local g,r,step,d=wired(group_source,3)
    step(2)
    step(3)
    d['#iron-plate']=0
    for t=4,430 do
        r.units[3].crafting_progress=(t-3)/430
        r.units[2].override='rail'
        r.units[2].products_finished=t
        local o=step(t)
        assert(o['green/~inserter']==1 and o['green/@signal-A']==1 and not g.var.current.produced)
    end
    check(g.var.feedback.moving and not g.var.feedback.finished,'wrong recipe counters do not prove output')
    r.units[3].products_finished=1
    r.units[3].crafting_progress=0
    step(431)
    check(g.var.current.key=='#rail' and g.var.last_switch.seconds==429,'productive handoff after first actual completion')
end
do
    -- 有真实首件后恢复短断料计时，另一组的出货也不能推迟交接。
    local g,r,step,d=wired(group_source,2)
    step(2);step(3)
    r.units[1].products_finished=90
    step(4)
    d['#iron-plate']=0
    step(5)
    d['#inserter']=300
    r.units[1].products_finished=0
    r.units[2].unit_number=991
    r.units[2].products_finished=100
    step(19)
    check(not g.var.feedback.finished and g.var.current.key=='#inserter','new machines and rolled counters start a fresh baseline')
    step(20)
    check(g.var.current.key=='#rail' and g.var.last_switch.reason=='生产中缺料','real production followed by 15 s shortage')
end
do
    -- 即使超过旧的时间上限，也必须等同箱齐套才真正切配方。
    for _,arrive in ipairs({true,false}) do
        local g,r,step,d=wired(group_source,4,{['#inserter']=80,['#electronic-circuit']=-4},true)
        step(2)
        d['#electronic-circuit']=0
        r.boxes[1].point.targeted_items_deliver={{name='electronic-circuit',quality='normal',count=1}}
        local o=step(7)
        check(o['green/@signal-A']==0 and o['red/#iron-plate']==1,'extend priming only while delivery exists')
        if arrive then
            r.boxes[1].point.targeted_items_deliver={}
            r.boxes[1].stock={['iron-gear-wheel']=1,['iron-plate']=1,['electronic-circuit']=1}
            o=step(8)
        else o=step(3700) end
        if arrive then
            check(o['green/@signal-A']==1 and g.var.current.phase=='run','release on complete kit')
        else
            check(o['green/@signal-A']==0 and not o['green/~inserter'] and g.var.current.phase=='stage',
                'time alone never substitutes for physical delivery')
        end
    end
end

do
    -- 没有机器反馈时，不用不同品种的订单反复试探物流。
    local g,run=fixture(group_source)
    local d={['#copper-cable']=20,['#inserter']=10,['#rail']=50}
    for _,sec in ipairs({0,2,62,64,124,126,306,425}) do run(sec*60,bus(d,sec*60)) end
    check(g.var.current.key=='#copper-cable' and not g.var.last_switch and g.var.current.started==2*60,
        'no empty starts across multiple products')
    run(426*60,bus(d,426*60))
    check(g.var.current.key=='#copper-cable','a timer cannot provide evidence of production')
end
do
    -- 排空期间新单消失，不能让旧单带着冷却空等。读档后同样只恢复合法订单。
    for _,mode in ipairs({'cancel','blacklist','stock','lock','both'}) do
        local g,run=fixture(group_source)
        local d={['#inserter']=500,['#rail']=500}
        local rig=attach(g,1,1)
        run(0,bus(d,0))
        rig.stock_kit()
        run(2*60,bus(d,2*60))
        rig.units[1].products_finished=1
        run(182*60,bus(d,182*60))
        check(g.var.current.key=='#rail' and g.var.current.resume.key=='#inserter','drain keeps a single rollback candidate')
        g.var=copy_saved(g.var)
        d['#electronic-circuit']=0
        local flags={}
        if mode=='cancel' then d['#rail']=nil
        elseif mode=='blacklist' then flags['#rail']=1
        elseif mode=='stock' then d['#stone']=0
        elseif mode=='lock' then g._api.game.forces.player.recipes.rail.enabled=false
        else flags['#rail']=1;flags['#inserter']=1 end
        local o=run(183*60,bus(d,183*60),flags)
        if mode=='both' then
            check(not g.var.current and o['green/@signal-A']==0 and not o['red/#iron-plate'],'never restore forbidden order')
        else
            check(g.var.current.key=='#inserter' and not g.var.cooldowns['#inserter'] and not g.var.current.resume
               and o['green/@signal-A']==1 and o['red/#iron-plate'] and not o['red/#stone'],'rollback '..mode)
        end
    end
end

do
    -- 可选只读接口不可用、某条线跨组或规模异常，不能读一半箱数就照此发单。
    for _,fault in ipairs({'throw','foreign','other-moon','limit','invalid','inventory','point','recipe'}) do
        local src=fault=='limit' and group_source:gsub('WIRE_LIMIT = 128','WIRE_LIMIT = 3',1) or group_source
        local g,run=fixture(src:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = 3',1))
        local r=attach(g,2,2)
        if fault=='throw' then r.root.get_wire_connector=function()error('API')end
        elseif fault=='foreign' then r.boxes[2].force={}
        elseif fault=='other-moon' then g._api.global.combinators[r.boxes[2].unit_number]={e=r.boxes[2]}
        elseif fault=='invalid' then r.boxes[2].pin.valid=false
        elseif fault=='inventory' then r.boxes[1].get_inventory=function()error('inventory')end
        elseif fault=='point' then r.boxes[1].get_logistic_point=function()error('point')end
        elseif fault=='recipe' then r.units[2].get_recipe=function()error('recipe')end end
        local d={['#inserter']=30}
        run(0,bus(d,0))
        local o=run(120,bus(d,120))
        local fallback=fault~='inventory' and fault~='point' and fault~='recipe'
        check(o['red/#iron-plate']==(fallback and 10 or 15) and not r.wrong,'safe local read fallback '..fault)
        check(type(copy_saved(g.var))=='table','persist only simple values '..fault)
    end
end

do
    -- 当请求已经分派时依然要优先停机，低频采样也不能遮住控制信号。
    for _,reason in ipairs({'pause','reset','off','master-reset','blacklist','frozen','version','cancel','recipe'}) do
        local g,r,step,d,run=wired(group_source,1,{['#inserter']=50})
        step(2)
        r.boxes[1].point.targeted_items_deliver={{name='iron-plate',quality='normal',count=1}}
        step(3)
        local flags={}
        local frame=bus(d,1200)
        if reason=='pause' then flags['@signal-S']=1
        elseif reason=='reset' then flags['@signal-R']=1
        elseif reason=='off' then frame['@signal-E']=0
        elseif reason=='master-reset' then frame['@signal-R']=1
        elseif reason=='blacklist' then flags['#inserter']=-1
        elseif reason=='frozen' then frame=bus(d,180)
        elseif reason=='version' then frame['@signal-V']=2
        elseif reason=='cancel' then frame=bus({},1200)
        else g._api.game.forces.player.recipes.inserter.enabled=false end
        local o=run(1200,frame,flags)
        check(not g.var.current and o['green/@signal-A']==0 and not o['red/#iron-plate'],'override delivery hold '..reason)
    end
end

do
    local g,r,step,d=wired(group_source,2,nil,true)
    step(2)
    d['#electronic-circuit']=0
    r.boxes[1].point.targeted_items_deliver={{name='iron-plate',quality='normal',count=3}}
    step(3)
    check(g.var.feedback.inbound==1 and not g.var.feedback.useful,'surplus iron does not solve a missing circuit')
    step(62)
    check(g.var.current.key=='#rail','stale non-bottleneck dispatch cannot hold a blocked order')
end

do
    local g,r,step,d=wired(group_source,1)
    step(2)
    d['#electronic-circuit']=0
    for t=3,62 do
        r.units[1].crafting_progress=t%2==1 and .25 or 0
        step(t)
    end
    check(g.var.current.key=='#inserter' and not g.var.current.produced,'progress oscillation cannot unlock a first craft')
end

do
    local g,r,step,d=wired(group_source,1)
    step(2);step(3)
    r.units[1].crafting_progress=.65
    step(181)
    local o=step(182)
    check(o['green/@signal-A']==1 and o['green/~inserter']==1,'single motion gap at time slice does not abort production')
    r.units[1].products_finished=1
    r.units[1].crafting_progress=0
    step(185)
    check(g.var.current.key=='#rail','motion grace ends at confirmed completion')
end

-- V3.3 物流调度边界。只在真的落箱和真的完工时允许推进状态。
do
    for _,source in ipairs({group_source,oil_source}) do
        local g,r,step,d=wired(source,4,nil,true)
        r.net.available_logistic_robots=0
        for sec=2,1201 do
            if sec==602 then g.var=copy_saved(g.var) end
            d['#inserter']=5000-sec
            local o=step(sec)
            assert(o['green/@signal-A']==0 and not o['green/~inserter'] and not o['green/~rail'])
            assert(o['red/#iron-plate']==1 and o['red/#electronic-circuit']==1 and not g.var.last_switch)
        end
        check(g.var.current.phase=='stage' and not g.var.current.produced,'20 minutes of robot starvation do not start a recipe')
        r.net.available_logistic_robots=5
        r.boxes[1].stock={['iron-plate']=1}
        r.boxes[2].stock={['electronic-circuit']=1}
        r.boxes[3].stock={['iron-gear-wheel']=1}
        local o=step(1202)
        check(g.var.feedback.ready==0 and not o['green/~inserter'],'split deliveries not pooled across four chests')
        r.boxes[1].point.targeted_items_deliver={{name='electronic-circuit',quality='normal',count=1},
            {name='iron-gear-wheel',quality='normal',count=1}}
        d['#electronic-circuit']=0
        for _,sec in ipairs({1203,1504,3100}) do
            o=step(sec)
            assert(not o['green/~inserter'] and o['red/#iron-plate'] and g.var.feedback.covered==1)
        end
        r.boxes[1].point.targeted_items_deliver={}
        r.stock_kit()
        o=step(3101)
        check(o['green/~inserter']==1 and o['green/@signal-A']==1 and g.var.current.started==3101*60,
            'first craft timer starts at physical delivery')
        r.boxes[1].stock={}
        d['#inserter']=12
        o=step(7201)
        check(o['green/~inserter']==1 and not g.var.current.produced and not g.var.last_switch,
            'no timer release even one hour after enabling')
        r.net.available_logistic_robots=0
        r.units[1].products_finished=1
        o=step(7202)
        check(g.var.current.produced and o['green/~inserter']==1,'even completed jobs wait while fleet is busy')
        r.net.available_logistic_robots=4
        d['#electronic-circuit']=-10000
        r.units[1].products_finished=2
        step(7203)
        check(g.var.current.key=='#rail' and g.var.current.phase=='drain','free capacity plus true output permits handoff')
        o=step(7205)
        check(g.var.current.phase=='stage' and o['green/~inserter']==1 and not o['green/~rail']
            and o['green/@signal-A']==0 and o['red/#stone'],'old recipe held until replacement kit is real')
        r.stock_kit(3)
        o=step(7206)
        check(o['green/~rail']==1 and o['green/@signal-A']==1 and not o['green/~inserter'],'third chest alone can release a staged recipe')
    end
end
do
    -- 主广播仍有一万件时，候选和首次下单仍必须分别检查本网络的可取量。
    local g,run=fixture(group_source)
    local r=attach(g,4,4)
    local free=3
    r.net.get_supply_counts=function(item)
        assert(item.quality=='normal')
        if item.name=='electronic-circuit' then return {storage=free,buffer=100} end
        return {storage=1000}
    end
    local d={['#inserter']=500}
    local function poll(t) return run(t*60,bus(d,t*60)) end
    local o=poll(0)
    check(not g.var.current and not o['red/#iron-plate'],'only three accessible kits for four requesters')
    free=4;poll(1);free=3
    o=poll(3)
    check(not g.var.current and not o['red/#iron-plate'] and not o['green/~inserter'],'supply lost in drain blocks first order')
    for _,box in ipairs(r.boxes) do box.request_from_buffers=true end
    poll(4);o=poll(6)
    check(o['red/#electronic-circuit']==25 and not o['green/~inserter'],'authorized buffers count to actual requester settings')
    free=0
    d['#inserter']=0;poll(7)
    d['#inserter']=500
    r.boxes[1].request_from_buffers=false
    o=poll(8)
    check(not g.var.current and not o['red/#iron-plate'],'one restricted chest cannot borrow from buffers')
    d['#rail']=80
    poll(9);o=poll(11)
    check(g.var.current.key=='#rail' and o['red/#stone'] and not o['red/#iron-plate'],'live shortage skips directly to feasible demand')
end
do
    -- 分开的两个网络分别核算。一个网络物资再多也不能代付另一个网络的最后一套。
    local g,run=fixture(group_source)
    local r=attach(g,4,4)
    local scarce=1
    local network={network_id=43,valid=true,all_logistic_robots=10,available_logistic_robots=8,
        get_supply_counts=function(item) return {['passive-provider']=scarce} end}
    r.boxes[1].point.logistic_network=network
    r.boxes[2].point.logistic_network=network
    local d={['#inserter']=80}
    run(0,bus(d,0))
    check(not g.var.current,'short subgroup blocks whole initial order')
    scarce=6
    run(60,bus(d,60))
    local o=run(180,bus(d,180))
    check(o['red/#iron-plate']==3 and g.var.current.phase=='stage','local supply limits each box uniformly')
    o=run(240,bus(d,240))
    check(o['red/#iron-plate']==3,'stale abundant broadcast cannot enlarge a verified batch')
end
do
    -- 多个 Moon 看到同一份信号，先执行的只给自己的 var 留记号。后执行的检查同网与过期。
    for _,reverse in ipairs({false,true}) do
        local envs,runs,rigs,nodes={},{},{},{}
        for i=1,3 do
            local g,run=fixture(group_source)
            g.uid=1000+i
            local r=attach(g,2,2)
            r.net.network_id=i==3 and 55 or 42
            r.net.get_supply_counts=function(item)
                return {storage=item.name=='electronic-circuit' and 2 or 100}
            end
            nodes[g.uid]=g._api.global.combinators[g.uid]
            g._api.global.combinators=nodes
            envs[i],runs[i],rigs[i]=g,run,r
        end
        local function poll(i,t,flags)
            local o=runs[i](t*60,bus({['#inserter']=100},t*60),flags or {})
            nodes[envs[i].uid].vars.var=envs[i].var
            return o
        end
        for i=1,3 do poll(i,0) end
        local a,b=reverse and 2 or 1,reverse and 1 or 2
        local x,y,z=poll(a,2),poll(b,2),poll(3,2)
        check(x['red/#electronic-circuit']==1 and not y['red/#electronic-circuit'] and not y['red/#iron-plate'],
            'exact stock issued once in either execution order')
        check(z['red/#electronic-circuit']==1,'other logistic network remains independent')
        check(copy_saved(envs[a].var).moon_supply_v33.nets[42]['#electronic-circuit']==2,
            'ordinary saved numbers for outstanding claims')
        poll(a,3);poll(b,3)
        check(not envs[b].var.current,'waiting orders renew unassigned stock claims')
        if reverse then
            poll(a,4,{['@signal-S']=1})
            poll(b,4)
            check(not envs[a].var.moon_supply_v33 and envs[b].var.current,'stopped peer frees its claim')
        else
            poll(b,6)
            check(envs[b].var.current~=nil,'lost peer cannot reserve material forever')
        end
    end
end
do
    local g,r,step,d=wired(group_source,4,nil,true)
    step(2)
    r.boxes[1].stock={['electronic-circuit']=1}
    r.boxes[2].point.targeted_items_deliver={{name='electronic-circuit',quality='normal',count=1}}
    step(3)
    check(g.var.moon_supply_v33.nets[42]['#electronic-circuit']==98,'assigned and delivered stock excluded from claims')
    d['#inserter']=0
    local o=step(4)
    check(not g.var.moon_supply_v33 and not o['red/#iron-plate'] and not o['green/~inserter'],
        'cancelled preparation drops requests and never changes the machine recipe')
end

do
    -- 旧配方仍暴露润滑油入口时，可以在下第一笔固体请求之前发现断油。
    local g,run=fixture(oil_source)
    local r=attach(g,2,2)
    local amount=19
    for i,unit in ipairs(r.units) do
        unit.override='express-transport-belt'
        unit.get_fluid_count=function(name)
            assert(name=='lubricant')
            return i==1 and amount or 1
        end
    end
    local d={['#express-transport-belt']=100}
    local function poll(t) return run(t*60,bus(d,t*60)) end
    local o=poll(0)
    check(not g.var.current and not o['red/#fast-transport-belt'],'known oil shortage blocks initial request')
    amount=20;poll(1);amount=0
    o=poll(3)
    check(not g.var.current and not o['red/#iron-gear-wheel'],'oil loss during drain caught before issuing request')
    amount=20;poll(4);o=poll(6)
    check(o['red/#fast-transport-belt'] and not o['green/~express-transport-belt'],'enough oil and no solids yet means preparation')
    r.stock_kit();amount=0;o=poll(7)
    check(not o['green/~express-transport-belt'] and o['green/@signal-A']==0,'loss of readable oil while staging prevents empty start')
    amount=20;o=poll(8)
    check(o['green/~express-transport-belt']==1 and o['green/@signal-A']==1,'oil restoration and delivered kit enable the machine')
end
do
    -- 备料被抢空，广播仍报充足。运力忙先保留，恢复后持续无料才换备料单。
    local g,r,step,d=wired(group_source,4,nil,true)
    step(2)
    r.net.get_supply_counts=function(item)
        return {storage=item.name=='electronic-circuit' and 0 or 1000}
    end
    r.net.available_logistic_robots=0
    step(3)
    local o=step(1003)
    check(o['red/#iron-plate'] and g.var.current.phase=='stage' and not g.var.last_switch,'busy fleet holds even when stock falls')
    r.net.available_logistic_robots=1
    step(1004)
    g.var=copy_saved(g.var)
    o=step(1018)
    check(o['red/#iron-plate'] and not o['green/~inserter'],'confirmed shortage grace survives reload')
    o=step(1019)
    check(g.var.current.key=='#rail' and not o['red/#iron-plate'] and not o['green/~inserter']
        and not o['green/~rail'],'release only the unavailable preparation without sending a recipe')
    step(1021)
    r.stock_kit()
    o=step(1022)
    check(o['green/~rail']==1 and o['green/@signal-A']==1,'first output recipe is the alternative that actually has its kit')
end
do
    local g,r,step,d=wired(group_source,4,nil,true)
    step(2)
    d['#electronic-circuit']=-1
    step(3)
    local o=step(500)
    check(g.var.current.phase=='stage' and o['red/#iron-plate'] and not g.var.last_switch,
        'already dispatched order needs one finishable kit, not four more full rounds in the public stock')
    r.stock_kit()
    o=step(501)
    check(o['green/~inserter']==1 and o['green/@signal-A']==1,'last kit succeeds without full public replenish')
end
do
    -- 备料态同样尊重所有外部命令。请求不可因为首件锁而超出目标寿命。
    for _,why in ipairs({'pause','reset','blacklist','off','cancel','locked'}) do
        local g,r,step,d,run=wired(group_source,1,{['#inserter']=100},true)
        step(2)
        r.net.available_logistic_robots=0
        local frame=bus(d,180)
        local flags={}
        if why=='pause' then flags['@signal-S']=1
        elseif why=='reset' then flags['@signal-R']=1
        elseif why=='blacklist' then flags['#inserter']=1
        elseif why=='off' then frame['@signal-E']=0
        elseif why=='cancel' then frame=bus({},180)
        else g._api.game.forces.player.recipes.inserter.enabled=false end
        local o=run(180,frame,flags)
        check(not g.var.current and not g.var.moon_supply_v33 and o['green/@signal-A']==0 and not o['red/#iron-plate'],
            'cancel uncommitted preparation on '..why)
    end
end

do
    local g,r,step=wired(group_source,2,nil,true)
    step(2)
    r.stock_kit(1)
    r.boxes[1].point.targeted_items_pickup={{name='iron-plate',quality='normal',count=1}}
    local o=step(3)
    check(o['green/@signal-A']==0 and not o['green/~inserter'],'scheduled outgoing items cannot complete the first kit')
    r.boxes[1].point.targeted_items_pickup={{name='iron-plate',quality='rare',count=1}}
    o=step(4)
    check(o['green/@signal-A']==1 and o['green/~inserter']==1,'different quality pickup does not block a normal kit')
end

-- V3.4：按已有输入红线识别同一套超市。物流网络可相同，主广播不同则分工隔离。
do
    local foundry=assert(io.open('group_foundry.lua')):read('*a')
    local em=assert(io.open('group_electromagnetic.lua')):read('*a')
    local marker='-- ==================== 以下为程序'
    for _,src in ipairs({foundry,em}) do
        check(src:sub(assert(src:find(marker,1,true)))==group_source:sub(assert(group_source:find(marker,1,true))),
            'all specialty presets use the same scheduler')
        check(src:find('FLUID_INPUTS = {}',1,true) and src:find('FLUID_OUTPUTS = {}',1,true),
            'no pipe assumed on the new machines')
    end
    local belt,fast,blue='#transport-belt','#fast-transport-belt','#express-transport-belt'
    local iron,gear='#iron-plate','#iron-gear-wheel'
    local function add(nodes,id,src,bus_id,boxes,machines)
        local e,run=fixture(src)
        e.uid=id
        local r=attach(e,boxes or 2,machines or 2)
        local name=src:match('MACHINE_NAME = "([^"]+)"')
        local recipes=e._api.game.forces.player.recipes
        local p=e._api.prototypes
        p.entity.foundry={crafting_categories={metallurgy=true},ingredient_count=255,get_crafting_speed=function()return 4 end}
        p.entity['electromagnetic-plant']={crafting_categories={electromagnetics=true},ingredient_count=255,
            get_crafting_speed=function()return 2 end}
        for _,unit in ipairs(r.units) do unit.name=name end
        local function make(item,materials,categories)
            p.item[item]={}
            recipes[item]=recipe(item,materials,{material(item,item=='transport-belt' and 2 or 1)},categories)
        end
        make('transport-belt',{material('iron-plate',1),material('iron-gear-wheel',1)},{'crafting','metallurgy'})
        make('fast-transport-belt',{material('iron-gear-wheel',5),material('transport-belt',1)},{'crafting','metallurgy'})
        make('electronic-circuit',{material('iron-plate',1),material('copper-cable',3)},{'crafting','electromagnetics'})
        make('molten-only',{material('molten-iron',10,'fluid')},{'metallurgy'})
        make('pipe-output',{material('iron-plate',1)},{'metallurgy'})
        recipes['pipe-output'].products[2]=material('water',1,'fluid')
        table.insert(recipes['express-transport-belt'].categories,'metallurgy')
        table.insert(recipes['copper-cable'].categories,'electromagnetics')
        e._api.defines.wire_connector_id.combinator_input_red=1
        r.circuit={valid=true,network_id=bus_id or 55}
        r.root.get_circuit_network=function(pin)
            if pin~=1 then error('only the existing red input is a valid market') end
            return r.circuit
        end
        nodes[id]=e._api.global.combinators[id]
        e._api.global.combinators=nodes
        local function poll(sec,targets,flags)
            local o=run(sec*60,bus(targets,sec*60),flags or {})
            nodes[id].vars.var=e.var
            return o
        end
        return e,r,poll,recipes
    end
    -- 冷启动、不同执行顺序、两组使用相同原料、低级组旧配方与新目标同名。
    for _,high_first in ipairs({false,true}) do
        local nodes,d={}, {[belt]=900}
        local a,ar,low=add(nodes,1001,group_source)
        local f,fr,high=add(nodes,1002,foundry)
        low(0,{})
        a.var.output_recipe='transport-belt'
        ar.boxes[1].stock={['iron-plate']=1,['iron-gear-wheel']=1}
        fr.net.available_logistic_robots=0
        local wrong=0
        for sec=1,1200 do
            if high_first then high(sec,d) end
            local o=low(sec,d)
            if not high_first then high(sec,d) end
            if o['green/@signal-A']~=0 or o['red/#iron-plate'] or o['red/#iron-gear-wheel'] then wrong=wrong+1 end
        end
        check(wrong==0 and not a.var.current and a.var.delegated[belt]=='foundry','no lower job during 1200s of robot starvation')
        check(f.var.current.phase=='stage' and f.var.request_crafts==1 and f.var.output_recipe=='',
            'busy robots leave the foundry waiting for one physical kit')
        check(copy_saved(f.var).moon_routes_v34.routes[belt]=='transport-belt' and not fr.wrong and not ar.wrong,
            'save-safe offer on an existing circuit')
        fr.boxes[1].stock['iron-plate']=1
        fr.boxes[2].stock['iron-gear-wheel']=1
        check(high(1201,d)['green/@signal-A']==0,'two partial belt kits do not start the foundry')
        fr.stock_kit()
        local o=high(1202,d)
        check(o['green/@signal-A']==1 and o['green/~transport-belt']==1,'a whole local kit starts the foundry')
        fr.net.available_logistic_robots=20
        fr.units[1].products_finished=1
        high(1203,d)
        d['#copper-cable']=100
        d['#rail']=100
        low(1204,d)
        high(1204,d)
        low(1205,d)
        check(a.var.current and a.var.current.key~=belt and f.var.current.key==belt,
            'ordinary group handles a different product during foundry work')
        check(f.var.moon_routes_v34.routes['#rail']==false and f.counts.recipe_scans==0,
            'active foundry advertises exclusions without scanning all recipes')
    end
    do
        local nodes,d={}, {[belt]=100,[blue]=150,['#molten-only']=100,['#pipe-output']=100}
        local f,fr,high=add(nodes,1010,foundry)
        local a,ar,oil=add(nodes,1011,oil_source)
        local b,br,low=add(nodes,1012,group_source)
        for sec=0,3 do high(sec,d) oil(sec,d) low(sec,d) end
        local routes=f.var.moon_routes_v34.routes
        check(routes[belt] and routes[blue]==false and routes['#molten-only']==false and routes['#pipe-output']==false,
            'dry foundry never reserves input or output fluid routes')
        check(f.var.current.key==belt and a.var.current.key==blue and not b.var.current,'oil assembler retains express belts')
        ar.stock_kit()
        local o=oil(4,d)
        check(o['green/~express-transport-belt']==1 and o['red/#fast-transport-belt'] and not o['red/=lubricant'],
            'oil group uses its usual dry material requests')
    end
    do
        local nodes,d={}, {[belt]=100,['#electronic-circuit']=100,['#copper-cable']=-1000,['#rail']=100}
        local f,fr,high=add(nodes,1015,foundry)
        local e,er,plant=add(nodes,1016,em)
        local a,ar,low=add(nodes,1017,group_source)
        for sec=0,2 do high(sec,d) plant(sec,d) low(sec,d) end
        check(f.var.current.key==belt and e.var.current.key=='#electronic-circuit' and a.var.current.key=='#rail',
            'foundry and electromagnetic plant outrank an assembler independently')
        check(a.var.priority==0 and f.var.priority==100 and e.var.priority==100,'explicit priorities')
        local _,_,other=add(nodes,1018,foundry)
        other(3,d)
        check(nodes[1018].vars.var.current.key==belt,'same-tier foundries may work together')
    end
    do
        local nodes,d={}, {[belt]=500,[iron]=-1}
        local f,fr,high=add(nodes,1101,foundry)
        local a,ar,low=add(nodes,1102,group_source,55,1,1)
        for sec=0,6 do high(sec,d) low(sec,d) end
        check(not f.var.current and not a.var.current and a.var.delegated[belt]=='foundry',
            'not enough for two foundry chests does not authorize a one-box assembler')
        d[iron]=-2
        high(7,d)
        fr.net.get_supply_counts=function(item)return {storage=item.name=='iron-plate' and 1 or 1000} end
        local o=high(9,d)
        check(not o['red/#iron-gear-wheel'] and not f.var.current,'last-minute shortage cancels foundry dispatch')
        fr.net.get_supply_counts=function()return {storage=1000} end
        high(10,d)
        o=high(12,d)
        check(o['red/#iron-gear-wheel']==1 and o['red/#iron-plate']==1,'returning supply starts one full kit per box')
    end
    for _,reason in ipairs({'paused','reset','blacklist','other-bus','removed','expired','wrong-machine',
        'no-machine','no-chest','disabled','conditions','blocked-recipe','no-circuit','other-surface','other-force'}) do
        local nodes,d={}, {[belt]=100}
        local src=reason=='blocked-recipe' and foundry:gsub('RECIPE_BLOCKLIST = {}','RECIPE_BLOCKLIST = {["transport-belt"]=true}') or foundry
        local f,fr,high,recipes=add(nodes,1201,src,reason=='other-bus' and 56 or 55,reason=='no-chest' and 0 or 2,
            reason=='no-machine' and 0 or 2)
        local a,ar,low=add(nodes,1202,group_source)
        if reason=='wrong-machine' then for _,u in ipairs(fr.units) do u.name='assembling-machine-3' end end
        if reason=='disabled' then recipes['transport-belt'].enabled=false end
        if reason=='conditions' then f._api.prototypes.entity.foundry.surface_conditions={{property='pressure',min=4000}} end
        if reason=='no-circuit' then fr.circuit.valid=false end
        high(0,d)
        if reason=='paused' then high(1,d,{['@signal-S']=1})
        elseif reason=='reset' then high(1,d,{['@signal-R']=1})
        elseif reason=='blacklist' then high(1,d,{[belt]=-1})
        elseif reason=='removed' then fr.root.valid=false
        elseif reason=='other-surface' then f.var.moon_routes_v34.surface='vulcanus'
        elseif reason=='other-force' then f.var.moon_routes_v34.force='other'
        end
        local sec=reason=='expired' and 4 or 1
        low(sec,d)
        check(a.var.current and a.var.current.key==belt,'assembler fallback for '..reason)
    end
    -- 新接入时分别处于排空、备料和未出首件。已经投产的订单必须保留到本地完工。
    for _,phase in ipairs({'drain','stage','run'}) do
        local nodes,d={}, {[belt]=500}
        local a,ar,low=add(nodes,1301,group_source)
        low(0,d)
        if phase~='drain' then low(2,d) end
        if phase=='run' then ar.stock_kit() low(3,d) end
        check(a.var.current.phase==phase,'test begins at '..phase)
        local f,fr,high=add(nodes,1302,foundry)
        high(4,d)
        local o=low(4,d)
        if phase=='run' then
            check(o['green/@signal-A']==1 and o['green/~transport-belt']==1 and not a.var.current.produced,
                'foundry does not interrupt the first local craft')
            d[belt]=100
            for s=5,201 do high(s,d) low(s,d) end
            check(a.var.current and a.var.current.phase=='run' and not a.var.last_handoff,'other output and timeout cannot force a handoff')
            ar.units[1].products_finished=1
            high(202,d)
            o=low(202,d)
            check(a.var.last_handoff and a.var.last_handoff.machine=='foundry','first actual completion hands off')
        end
        check(not a.var.current and not o['red/#iron-plate'] and o['green/@signal-A']==0,'lower stops at a safe boundary '..phase)
    end
    -- 超过单轮 4 项的核验预算，低级组只等待尚未验证的品种。高级组忙时也必须看新目标。
    do
        local nodes,d={}, {[belt]=300}
        local f,fr,high,fh=add(nodes,1401,foundry)
        local a,ar,low,al=add(nodes,1402,group_source)
        high(0,d) high(2,d) fr.stock_kit() high(3,d)
        for i=1,23 do
            local name=string.format('belt-%02d',i)
            for _,g in ipairs({a,f}) do
                g._api.prototypes.item[name]={}
                g._api.game.forces.player.recipes[name]=recipe(name,{material('iron-plate',1)},
                    {material(name,1)},{'crafting','metallurgy'})
            end
            d['#'..name]=300
        end
        local wrong=0
        for sec=4,80 do
            local o=low(sec,d)
            if a.var.current or o['red/#iron-plate'] then wrong=wrong+1 end
            high(sec,d)
        end
        check(wrong==0 and not a.var.routing_pending and f.var.current.key==belt,
            'bounded cold lookups and cache refresh do not leak jobs to lower tiers')
        local total=0
        for k,v in pairs(f.var.moon_routes_v34.routes) do if v then total=total+1 end end
        check(total==24,'all 24 shared products remain reserved while the foundry is busy')
        d['#belt-01']=nil
        d['#rail']=100
        high(81,d)
        low(81,d)
        check(a.var.current and a.var.current.key=='#rail' and f.var.moon_routes_v34.routes['#belt-01']==nil,
            'same size target replacement is detected immediately')
    end
    -- 已有物流请求尚未启用机器。高级组暂时查不到该目标时，保留请求，不能抢先开机。
    do
        local nodes,d={}, {[belt]=400}
        local a,ar,low=add(nodes,1501,group_source)
        low(0,d)
        low(2,d)
        ar.stock_kit()
        local f,fr,high=add(nodes,1502,(foundry:gsub('MAX_NEW_LOOKUPS_PER_POLL = 4','MAX_NEW_LOOKUPS_PER_POLL = 1')))
        d['#copper-cable']=100
        high(3,d)
        local o=low(3,d)
        check(f.var.moon_routes_v34.routes[belt]==nil and o['red/#iron-plate'] and o['green/@signal-A']==0,
            'pending ownership holds an already ordered physical kit')
        high(4,d)
        o=low(4,d)
        check(a.var.delegated[belt]=='foundry' and not o['red/#iron-plate'] and o['green/@signal-A']==0,
            'pending handoff resolved without a new recipe')
    end
    do
        local nodes,d={}, {[belt]=300}
        local a,ar,low=add(nodes,1520,group_source)
        local f,fr,high,fh=add(nodes,1521,foundry)
        fh['transport-belt'].enabled=false
        high(0,d)
        low(0,d)
        fh['transport-belt'].enabled=true
        high(1,d)
        low(1,d)
        check(f.var.moon_routes_v34.routes[belt] and not a.var.current,
            'newly unlocked route takes priority before negative cache expiry')
        high(2,d,{[belt]=1})
        low(2,d)
        check(a.var.current and not f.var.current,'blacklist releases a shared item')
        high(3,d)
        low(3,d)
        check(not a.var.current and f.var.current,'removing blacklist restores priority in drain')
        high(4,{})
        low(4,{})
        check(not f.var.moon_routes_v34 and not f.var.market_keys and not a.var.current,'zero demand clears routing records')
    end
    -- 物流数量核算有上限，但不能因此忽略同网其他高级机器组。
    do
        local nodes,d={}, {[belt]=200}
        for id=1,155 do nodes[id+10000]={vars={var={}}} end
        local f,fr,high=add(nodes,1601,foundry)
        local a,ar,low=add(nodes,1602,group_source)
        high(0,d)
        low(0,d)
        check(a.var.feedback.peer_limit and a.var.delegated[belt]=='foundry' and not a.var.current,
            'material accounting cap does not truncate machine routing')
        fr.circuit.valid=false
        high(1,d)
        low(1,d)
        check(not f.var.moon_routes_v34 and a.var.current,'lost market circuit revokes the offer')
    end
    -- 物品和配方内部名不同、多个高级等级同时在线。低级组必须按成品让位。
    do
        local nodes,d={}, {[belt]=100}
        local src=foundry:gsub('RECIPE_OVERRIDES = {}','RECIPE_OVERRIDES = {["transport-belt"]="belt-alt"}')
            :gsub('%["foundry"%]=100','["foundry"]=150')
        local h,hr,top,recipes=add(nodes,1651,src)
        recipes['belt-alt']=recipe('belt-alt',{material('iron-plate',2)},{material('transport-belt',2)},{'metallurgy'})
        local f,fr,mid=add(nodes,1652,foundry)
        local a,ar,low=add(nodes,1653,group_source)
        top(0,d) mid(0,d) low(0,d)
        check(h.var.current.data.name=='belt-alt' and h.var.priority==150 and not f.var.current and not a.var.current,
            'overrides and different priority levels still resolve by product')
        top(1,d,{['@signal-S']=1}) mid(1,d) low(1,d)
        check(f.var.current and not a.var.current,'stopping top tier leaves the next compatible tier')
    end
    -- 纯固体白名单不写死为几个物品。按各自类别验证六种通用物流件和模组工艺。
    do
        local nodes,d={}, {[belt]=100,[fast]=100}
        local f,fr,high,fh=add(nodes,1701,foundry)
        local a,ar,low,al=add(nodes,1702,group_source)
        for _,name in ipairs({'underground-belt','fast-underground-belt','splitter','fast-splitter','modded-belt'}) do
            for _,e in ipairs({f,a}) do
                e._api.prototypes.item[name]={}
                e._api.game.forces.player.recipes[name]=recipe(name,{material('iron-plate',2)},
                    {material(name,1)},{'crafting','metallurgy'})
            end
            d['#'..name]=50
        end
        for s=0,4 do high(s,d) low(s,d) end
        local delegated=0
        for k in pairs(d) do if a.var.delegated[k]=='foundry' then delegated=delegated+1 end end
        check(delegated==7 and not a.var.current,'all six dry belt items plus an extra compatible mod product')
        check(f.var.issues[fast] and f.var.current.key~=fast,'red belts wait for the outstanding yellow belts')
        local saved=copy_saved(f.var)
        f.var=saved
        high(5,d)
        low(5,d)
        check(not a.var.current and f.var.moon_routes_v34.routes[fast]=='fast-transport-belt','save/reload keeps routing')
    end
    -- 有真实出货时仍要刷新归属，但复用已核实的目标和低频设备快照。
    do
        local nodes,d={}, {[belt]=50000}
        local f,fr,high=add(nodes,1801,foundry,55,10,10)
        local a,ar,low=add(nodes,1802,group_source)
        fr.boxes[1].stock={['iron-plate']=100,['iron-gear-wheel']=100}
        local count,wrong=0,0
        for s=0,179 do
            for _,m in ipairs(fr.units) do if s>2 then m.products_finished=m.products_finished+1 end end
            local o=high(s,d)
            if o['green/@signal-A']==1 then count=count+1 end
            local other=low(s,d)
            if other['red/#iron-gear-wheel'] or a.var.current or o['green/@signal-A']==1 and o['red/#iron-plate']~=80 then
                wrong=wrong+1
            end
        end
        check(count==178 and wrong==0 and fr.connections/2<=44,
            '10 foundries keep their production buffer and fast path, no ownership gaps')
        print(string.format('Foundry model: 10 machines, %d enabled polls, %d device samples, 0 assembler orders',count,fr.connections/2))
    end
    print('Priority model: two cold-start orders x 1200s without free robots, 0 assembler dispatches for reserved belts')
end

-- 多组连线与设备异常交错，库存、配送、断电、流体、停机、配方状态和读档各用不同周期。
-- 这里只验证允许的输出、有限快照与恢复；注入的设备值不代表真实游戏吞吐量。
do
    local polls,running,stopped,finishes=0,0,0,0
    for i=1,12 do
        local g,run=fixture(i%2==0 and oil_source or group_source)
        g.uid=60+i
        local rig=attach(g,10,10)
        for second=0,1199 do
            local t=second+i*31
            local d={['#inserter']=500-(t%107),['#rail']=t%177<145 and 500 or 0,
                     ['#express-transport-belt']=300,['#slow-item']=20,
                     ['#iron-plate']=t%79<14 and 0 or -800,['#stone']=t%61<18 and -9 or -500,
                     ['#fast-transport-belt']=t%101<28 and 0 or -300}
            local frame=bus(d,t*60)
            if t%281==0 then frame['@signal-E']=0 end
            local flags={['@signal-S']=t%173==0 and 1 or 0,['#inserter']=t%137<9 and -1 or 0}
            rig.net.available_logistic_robots=t%113<23 and 0 or 15
            local active=g.var.current
            for j=1,10 do
                local u,b=rig.units[j],rig.boxes[j]
                u.status=t%197<12 and 4 or (t%53<10 and 5 or 2)
                if active and active.data.name=='express-transport-belt' and t%211<80 then u.status=3 end
                if active and active.phase=='run' and u.status==2 and t%277<130 and (t+j)%7==0 then
                    u.products_finished=u.products_finished+1
                end
                b.stock={['iron-plate']=(t+j)%2,['iron-gear-wheel']=(t+j)%8}
                b.point.targeted_items_deliver=(t+j)%3==0 and
                    {{name='electronic-circuit',quality='normal',count=1}} or {}
            end
            if active and active.phase=='stage' and t%5==0 and rig.net.available_logistic_robots>0 then
                rig.stock_kit()
            end
            if t%67==0 then g.var=copy_saved(g.var) end
            local o=run(t*60,frame,flags)
            polls=polls+1
            local job=g.var.current
            local recipes=0
            if frame['@signal-E']==0 or flags['@signal-S']==1 then
                assert(not job and o['green/@signal-A']==0)
                stopped=stopped+1
            end
            for k,v in pairs(o) do
                if k:sub(1,7)=='green/~' then recipes=recipes+1 end
                if k:sub(1,4)=='red/' then
                    assert(job and (job.phase=='run' or job.phase=='prime' or job.phase=='stage') and k:sub(5,5)=='#')
                    assert(v==job.data.solids[k:sub(5)]*job.requested and v>0 and v%1==0)
                    assert(job.requested<=math.ceil(frame[job.key]/job.data.yield/10))
                end
            end
            assert(recipes<=1 and not rig.wrong)
            if o['green/@signal-A']==1 then
                assert(job and job.phase=='run' and frame[job.key]>0 and (flags[job.key] or 0)==0)
                assert(o['green/~'..job.data.name]==1 and not job.resume)
                running=running+1
                if job.produced then finishes=finishes+1 end
            end
            if job and job.resume then assert(job.phase=='drain' and not job.resume.resume) end
        end
    end
    check(polls==14400 and stopped>100 and running>9000 and finishes>5000,'wired fault cycles recover and produce')
    print('Wired fault model: '..polls..' polls, '..running..' enabled, '..stopped..' forced stops')
end

-- 同一主控、30 组共享广播。只模拟信号，库存序列独立注入，不假设机器人已经送达。
for _,boxes in ipairs({1,10}) do
    local source=group_source:gsub('REQUEST_BOXES = 1','REQUEST_BOXES = '..boxes,1)
    local master,send=fixture(master_source)
    local groups={}
    for i=1,30 do
        local group,run=fixture(source)
        group.uid=i
        groups[i]={state=group,run=run}
    end
    local stock={['@signal-H']=1,['#iron-plate']=100,['#iron-gear-wheel']=100,
        ['#electronic-circuit']=30,['#stone']=30,['#iron-stick']=10,['#steel-plate']=20}
    local targets={['@signal-E']=1,['#rail']=50,['#inserter']=100,['#slow-item']=5}
    local first={}
    local priming=0
    local changes=0
    local enabled=0
    local frame
    for second=0,3599 do
        local tick=second*60
        local phase=second%300
        -- 交替缺料，撤销并恢复目标，加入持续消耗、负库存和库存信号丢失。
        stock['#electronic-circuit']=phase<50 and 2*boxes or 0
        stock['#stone']=phase<150 and 30 or -1
        stock['#iron-plate']=phase<200 and 100 or 0
        stock['#rail']=(second%40)*2
        stock['#inserter']=math.floor(second/40)%3
        stock['@signal-H']=phase==245 and 0 or 1
        targets['#slow-item']=phase<(boxes==1 and 250 or 30) and 5 or 0
        targets['@signal-E']=phase==258 and 0 or 1
        targets['@signal-R']=phase==273 and 1 or 0
        if phase<110 or phase>130 then frame=to_wire(send(tick,stock,targets),'red') end
        for i,group in ipairs(groups) do
            local state=group.state
            local old=state.var.output_recipe
            local flags={['#rail']=(second+i)%55==0 and -1 or 0,
                ['@signal-S']=(second+i)%167==0 and 1 or 0}
            local output=group.run(tick,frame,flags)
            if second==0 then first[state.var.current.key]=true end
            local job=state.var.current
            local preloading=job and job.phase=='prime'
            if preloading then
                assert(output['green/@signal-A']==0 and state.var.request_crafts==1,'incorrect priming output')
                assert(state.var.output_recipe==(old or '') and frame[job.key]>0,'priming cannot replace machine recipe')
                priming=priming+1
            end
            local recipe_count=0
            for signal,value in pairs(output) do
                if signal:sub(1,7)=='green/~' then recipe_count=recipe_count+1 end
                if signal:sub(1,5)=='red/#' then
                    assert((preloading or output['green/@signal-A']==1) and value>0 and value%1==0,
                        'orphan or partial request')
                    local ingredient=signal:sub(5)
                    assert(value==state.var.current.data.solids[ingredient]*state.var.request_crafts,
                        'ingredient mismatch')
                end
            end
            assert(recipe_count<=1,'overlapping recipes')
            if phase>=120 and phase<=130 or phase==245 or phase==258 or phase==273 or flags['@signal-S']==1 then
                assert(output['green/@signal-A']==0 and state.var.request_crafts==0,'interlock failure')
            end
            if output['green/@signal-A']==1 then
                assert(recipe_count==1 and output['green/~'..job.data.name]==1,'missing recipe')
                assert((flags[job.key] or 0)==0 and frame[job.key]>0,'invalid order')
                assert(state.var.request_crafts<=math.ceil(frame[job.key]/job.data.yield/boxes),'tail overflow')
                if old~=state.var.output_recipe then changes=changes+1 end
                enabled=enabled+1
            end
        end
    end
    if boxes==1 then
        check(first['#rail'] and first['#inserter'] and first['#slow-item'],'uid distributes initial orders')
    else
        check(first['#slow-item'] and not first['#rail'] and not first['#inserter'],'rank full stock first')
        check(priming>0,'multi-box groups reached priming under load')
    end
    check(changes>30 and enabled>10000,'groups recover during repeated fault cycles')
    check(master.counts.recipe_scans==0,'master never traverses recipe catalogue')
    print('Shared bus: 30 groups x '..boxes..' boxes x 3600 polls, '..priming..' priming polls, '..enabled..' enabled polls')
end
print('PASS: '..n..' V3 offline Lua integration assertions')
