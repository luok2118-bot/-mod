-- 在队伍前方取一个横截面。整排比较直行、绕过两侧和越障的时间，
-- 只暂存本队实际使用的出口，不把探测快照和临时预订写进存档。
local ground=require("ground")
local flight=require("flight")
local assignment=require("assignment")
local passage={}
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
local function dist(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function ready(r,tick)
  local nav=r.nav
  return not (r.engaged or r.braced or r.flight or r.solo or r.crossing
    or nav and (nav.attack or nav.request or nav.planning or nav.waypoints or nav.retry)
    or r.watch and r.watch.detached or tick<(r.combat_until or 0))
end

local function penalty(misses,q)
  local cost=0
  for _,m in ipairs(misses) do cost=max(cost,(3-dist(m.p,q))*38) end
  return cost
end

-- 相邻两排可以先后共用同一出口。只有预计同时抵达的成员才互相让位。
local function overlap(book,q,eta)
  local cost=0
  for _,v in ipairs(book) do
    cost=cost+max(0,2.05-dist(q,v.p))*max(0,50-abs(eta-v.eta))*.68
  end
  return cost
end

local function validate(f,r,tick,view,misses,book)
  local path=r.passage
  if not path then return end
  local e,a=r.entity,f.axis
  local p,q=e.position,path.point
  local left=dist(p,q)
  if path.target~=f.target or path.wall and not path.wall.valid or left<1.4
    or (q.x-p.x)*a.x+(q.y-p.y)*a.y<=0 then
    r.passage=nil
    return
  end
  if left<path.best-.25 then path.best,path.moved=left,tick end
  local block=ground.barrier(e,q,nil,left,view)
  if block or r.nav and r.nav.failed or tick-path.moved>=105 then
    if #misses>=8 then table.remove(misses,1) end
    misses[#misses+1]={p=q,expires=tick+360,wall=block and block.object}
    r.passage=nil
    return true
  end
  book[#book+1]={p=q,eta=left/(f.speed*.68)}
end

local function unreserved() return false end

-- 用同一截面的到达时间比较绕行和飞行。起降用真实飞行时长，过早抵达会
-- 拉长队伍，额外计入重新靠拢的时间。中立树石始终由撞击逻辑优先处理。
local function alternative(u,f,view,span,misses,allowance)
  local walk=u.lead/u.speed
  if not u.block then return walk+allowance end
  local r=u.robot
  local shore=r.entity.surface.can_place_entity and ground.landing(r.entity,f.target.position,
    unreserved,r.previous_jump,nil,u.block,view)
  if not shore then return walk+170 end
  local d=dist(u.p,shore)
  local air=flight.duration(d)+3+max(0,u.lead-d)/u.speed
  local expected=(span+u.slot.back)/u.speed
  return air+max(0,expected-air)*1.18+78+penalty(misses,shore)
end

local function distribute(f,records,first,view,tick,book,misses,repair,allowance)
  local head=storage.robots[f.guide].entity.position
  local x,y=f.axis.x,f.axis.y
  local span=(first.x-head.x)*x+(first.y-head.y)*y+3.6
  local center={x=head.x+x*span,y=head.y+y*span}
  local gates,rows={},{}
  local pitch=1.9
  local edge=math.ceil((f.extent+4)/pitch)
  for i=-edge,edge do
    local side=i*pitch
    local q={x=center.x-y*side,y=center.y+x*side}
    gates[#gates+1]={p=q,side=side,after={x=q.x+3*x,y=q.y+3*y}}
  end
  for _,slot in ipairs(f.slots) do
    local r,obs=storage.robots[slot.key],records[slot.key]
    if obs and not r.passage and ready(r,tick) and (not repair or repair[slot.key]) then
      local p,b=r.entity.position,obs.block
      local lead=(center.x-p.x)*x+(center.y-p.y)*y
      if lead>5 and lead<39 and (not b or not b.clear and b.entry<=lead and b.range>36) then
        local row=rows[slot.row] or {}
        rows[slot.row]=row
        row[#row+1]={robot=r,slot=slot,block=b,p=p,speed=min(r.cruise,f.speed)*.68,
          lead=lead,side=(p.y-head.y)*x-(p.x-head.x)*y}
      end
    end
  end
  for k=1,f.depth do
    local row=rows[k]
    if row then
      local costs={}
      for i,u in ipairs(row) do
        local cost,e={},u.robot.entity
        for j,g in ipairs(gates) do
          local shift=abs(g.side-u.side)
          cost[j]=1e7
          if shift<=min(7,u.lead*.4) and not ground.barrier(e,g.p,nil,math.huge,view)
            and not ground.barrier(e,g.after,g.p,3,view) then
            local eta=dist(u.p,g.p)/u.speed
            cost[j]=eta+shift^2*1.4+overlap(book,g.p,eta)+penalty(misses,g.p)
          end
        end
        local fallback=alternative(u,f,view,span,misses,allowance)
        for j=1,#row do cost[#gates+j]=fallback end
        costs[i]=cost
      end
      local choices=assignment.solve(costs)
      for i,u in ipairs(row) do
        local g=gates[choices[i]]
        if g then
          local left=dist(u.p,g.p)
          u.robot.passage={point=g.p,target=f.target,wall=first.object,best=left,moved=tick}
          book[#book+1]={p=g.p,eta=left/u.speed}
        end
      end
    end
  end
end

function passage.plan(f,squad,records,wave,view,tick)
  if not records or not view or not f.depth or f.target.type~="unit-spawner" then return end
  if squad.pass_target~=f.target then squad.pass_target,squad.misses=f.target,{} end
  local misses=squad.misses
  for i=#misses,1,-1 do
    local m=misses[i]
    if tick>=m.expires or m.wall and not m.wall.valid then table.remove(misses,i) end
  end
  local first,nearest,far,near=nil,math.huge,-math.huge,math.huge
  local count,blocked,book,repair=0,0,{}
  for _,slot in ipairs(f.slots) do
    local r,obs=storage.robots[slot.key],records[slot.key]
    if obs and not (f.assault or f.reform_at) and ready(r,tick) then
      count=count+1
      if validate(f,r,tick,view,misses,book) then
        repair=repair or {}
        repair[slot.key]=true
      end
      local b=obs.block
      if b and not b.clear then
        local proj=b.x*f.axis.x+b.y*f.axis.y
        far,near=max(far,proj),min(near,proj)
        if not r.passage then
          blocked=blocked+1
          if b.entry<nearest then first,nearest=b,b.entry end
        end
      end
    else r.passage=nil end
  end
  -- 错列的多道障碍和封闭的正面仍整队并行越过，不挤入下一道墙前的死角。
  local mixed=first and not (wave and wave.catchup) and blocked<count*.76 and far-near<6 and first.range>36
  if mixed and nearest>=4 and nearest<=17 and first.exit-first.entry<8 and (#book==0 or repair) then
    -- 障碍较窄时让相邻的直行列多分担一点横移，给中央受阻的成员留出并行空间。
    distribute(f,records,first,view,tick,book,misses,repair,blocked<count*.35 and 100 or 45)
  end
  if mixed and wave then wave.mixed,wave.speed=true,f.speed*.68 end
  for key,obs in pairs(records) do
    local r=storage.robots[key]
    if r.passage then
      obs.path,obs.block,obs.wave=r.passage,nil,nil
    elseif mixed and obs.block and not obs.block.clear and nearest>6.5 and ready(r,tick) then
      obs.advance,obs.wave=true,nil
    end
  end
end

return passage
