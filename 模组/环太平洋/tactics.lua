-- 战术黑板的生命周期和所属小队相同。只保存观测、承诺和本队的预计弹着，
-- 不读取其他编队的命令、弹药或目标。所有预测均按游戏 tick 计算。
local balance=require("prototypes.balance")
local upgrades=require("upgrades")
local assignment=require("assignment")
local mobility=require("mobility")
local ground=require("ground")
local tactics={}
local min,max,sqrt=math.min,math.max,math.sqrt
local function dist(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

function tactics.observe(squad,contacts,tick,hostile)
  local board=squad.tactics or {tracks={},rounds={}}
  squad.tactics=board
  board.acid=squad.acid
  local tracks=board.tracks
  for id,t in pairs(tracks) do
    if not t.e.valid or tick-t.seen>90 or not hostile(squad.leader.force,t.e.force) then
      tracks[id]=nil
    end
  end
  for id,e in pairs(contacts) do
    if e.valid and e.surface==squad.leader.surface and hostile(squad.leader.force,e.force) then
      local p=e.position
      local t=tracks[id] or {vx=0,vy=0}
      if t.seen and tick>t.seen then
        local dt=tick-t.seen
        local x,y=(p.x-t.pos.x)/dt,(p.y-t.pos.y)/dt
        -- 传送、读档后跳变不能解释成冲锋。重复受击也不重复积分。
        if x*x+y*y>1 then t.vx,t.vy=0,0
        else t.vx,t.vy=.35*t.vx+.65*x,.35*t.vy+.65*y end
      end
      t.e,t.pos,t.seen=e,p,tick
      t.x,t.y=p.x+t.vx*30,p.y+t.vy*30
      t.radius=e.type=="turret" and 26 or e.name:find("spitter",1,true) and 15 or 6
      tracks[id]=t
    end
  end
  board.reserved={}
  for key,shot in pairs(board.rounds) do
    if tick>=shot.impact or not shot.target.valid then
      board.rounds[key]=nil
    else
      local id=shot.target.unit_number
      board.reserved[id]=(board.reserved[id] or 0)+shot.damage
    end
  end
  return board
end

-- 稀疏影响场按候选位置采样。喷吐虫、虫炮和快速逼近的单位影响未来的阵位。
function tactics.danger(board,p)
  local cost=0
  for _,t in pairs(board and board.tracks or {}) do
    if t.e.valid then
      local x,y=t.x-p.x,t.y-p.y
      local radius=t.radius
      local d=x*x+y*y
      if d<radius*radius then cost=cost+(1-sqrt(d)/radius)^2*12 end
    end
  end
  for _,acid in pairs(board and board.acid or {}) do
    if acid.valid then cost=cost+max(0,1-dist(p,acid.position)/5)*40 end
  end
  return cost
end

-- 求敌人在后排附近的最近接点。对横向掠过和逐渐远离的单位不加冲锋分。
local function predict(t,track,rear)
  t.intercept,t.urgency=t.pos,0
  if not (track and rear) then return end
  local vx,vy=track.vx,track.vy
  local v2=vx*vx+vy*vy
  if v2<.0004 then return end
  local arrival=((rear.x-t.pos.x)*vx+(rear.y-t.pos.y)*vy)/v2
  if arrival<=0 or arrival>150 then return end
  local miss=dist(rear,{x=t.pos.x+vx*arrival,y=t.pos.y+vy*arrival})
  local lead=min(60,.7*arrival)
  t.intercept={x=t.pos.x+vx*lead,y=t.pos.y+vy*lead}
  t.urgency=max(0,1-miss/12)*(1-arrival/150)*90
end

local function number(r) return r.entity.unit_number end
local function by_number(a,b) return number(a)<number(b) end
local function same(r,t) return r.nav and r.nav.target==t.e end
-- 每轮把预测威胁投影到三格网格，同一位置的所有投标共用一次计算。
-- 精确的射程、距离和火力不量化，攻巢入口仍按实际位置检查。
local function risks(board)
  local data={}
  for _,t in pairs(board.tracks) do
    local x,y=t.x/3,t.y/3
    local r=t.radius/3
    for j=math.ceil(y-r),math.floor(y+r) do
      local row=data[j] or {}
      data[j]=row
      for i=math.ceil(x-r),math.floor(x+r) do
        local d=(i-x)^2+(j-y)^2
        if d<r*r then row[i]=(row[i] or 0)+(1-sqrt(d)/r)^2*12 end
      end
    end
  end
  for _,acid in pairs(board.acid or {}) do
    if acid.valid then
      local p=acid.position
      local x,y=p.x/3,p.y/3
      for j=math.ceil(y-2),math.floor(y+2) do
        local row=data[j] or {}
        data[j]=row
        for i=math.ceil(x-2),math.floor(x+2) do
          row[i]=(row[i] or 0)+max(0,1-sqrt((x-i)^2+(y-j)^2)*.6)*40
        end
      end
    end
  end
  return data
end
-- 估算进入武器射程的时刻。只外推一秒，按一次预测后的目标位置修正接近距离。
-- 检查到开火位置为止的地形，射线后半段隔着墙也不影响已经能打到的目标。
local function approach(r,t,track,pos,d,range,field)
  local speed=(r.cruise or balance[r.type].speed)*.68
  local time=min(60,(d-range)/speed)
  local dx,dy=t.pos.x-pos.x,t.pos.y-pos.y
  local edge=sqrt(dx*dx+dy*dy)-d
  if track then dx,dy=dx+track.vx*time,dy+track.vy*time end
  local length=max(.001,sqrt(dx*dx+dy*dy))
  local gap=max(0,length-edge-range)
  local q={x=pos.x+dx*gap/length,y=pos.y+dy*gap/length}
  local row=field[math.floor(q.y/3+.5)]
  local danger=row and row[math.floor(q.x/3+.5)] or 0
  local delay=gap/speed
  if not r.flight and gap>.5 and r.entity.prototype and r.entity.surface.find_tiles_filtered then
    local b=ground.barrier(r.entity,q,pos,gap)
    if b then delay=delay+(b.clear and 5 or 240) end
  end
  return delay*.04+min(100,danger)*(r.type=="gpt" and .12 or .55)
end

local function score(r,t,board,guard,field,pos,d)
  local model=r.type
  local range=balance[model].range
  -- 射程内的有效火力优先于攻击射程外的高价值敌人。
  local value=-d+(d<=range and 2000 or 0)
  if d>range then
    -- 只影响尚未接触的进路排序。已有射界时绝不为躲避危险停火。
    value=value-approach(r,t,board.tracks[t.id],pos,d,range,field)
  end
  if same(r,t) then value=value+19 end
  if t.hit then value=value+12 end
  if model=="gpt" then
    value=value-1.5*dist(pos,t.intercept)+t.urgency
    if t.rear<=7 then value=value+52 end
    if t.hit and t.hit.rear then value=value+(guard and 260 or 64) end
    if guard then value=value-min(t.rear,40)*2 end
  else
    local reserved=board.reserved[t.id] or 0
    local hp=t.hp-reserved
    if t.primary then value=value+10 end
    if hp<=0 then value=value-230 end
    if model=="claude" then
      value=value+.35*t.urgency
      if t.closest<=7 then value=value+24 end
      if hp<=45 then value=value+30 end
      if t.heavy then value=value-12 end
    else
      if t.heavy then value=value+70 end
      if t.ranged then value=value+62 end
      if t.nest then value=value+25 end
      value=value-min(1,max(0,1-hp/200))*78
    end
  end
  return value
end

local raw={gpt=15,claude=5,deepseek=200}
local function reserve(board,r,t,tick)
  local key=number(r)
  local e=t.e
  local d=mobility.range_distance(r.entity.position,t.e)
  if d>balance[r.type].range then return end
  local w=tonumber(r.entity.name:match("%-w(%d+)%-c")) or 0
  local stats=upgrades.stats(r.type,balance[r.type],w,0)
  local amount=raw[r.type]*stats.damage
  local resist=e.prototype and e.prototype.resistances
  local armor=resist and resist[r.type=="deepseek" and "explosion" or "physical"]
  if armor then
    local delta=amount-(armor.decrease or 0)
    -- 运行时的抗性是 0 到 1 的比例。
    amount=(delta>1 and delta or 1/(2-delta))*(1-(armor.percent or 0))
  end
  -- 只估算本队发射窗口。已在飞行的导弹在预计命中前保留配额，绝不脚本扣敌人血。
  if r.type=="deepseek" then
    if tick<(r.salvo_at or 0) then return end
    r.salvo_at=tick+stats.cooldown
    board.rounds[key]={target=e,impact=tick+math.max(1,math.ceil(d*2)),damage=amount}
  elseif r.type=="claude" then
    amount=amount*math.max(1,math.floor(15/stats.cooldown))
  end
  local id=e.unit_number
  board.reserved[id]=(board.reserved[id] or 0)+amount
end

-- 分层匹配。近战的独立席位不能被远程占走。只有没有新目标可拦时才叠加包夹席位。
local function intercept(infantry,threats,board,field)
  local n,k=#infantry,#threats
  if n==0 or k==0 then return {} end
  local cost={}
  for i,r in ipairs(infantry) do
    local row,pos={},r.entity.position
    for j,t in ipairs(threats) do
      row[j]=-score(r,t,board,false,field,pos,mobility.range_distance(pos,t.e))
    end
    for j=k+1,k*math.ceil(n/k) do row[j]=row[j-k]+500 end
    cost[i]=row
  end
  local plan={}
  for i,j in ipairs(assignment.solve(cost)) do plan[number(infantry[i])]=threats[(j-1)%k+1] end
  return plan
end

function tactics.plan(cell,threats,tick)
  local board,battle=cell.tactics,cell.battle
  local infantry,guns,rockets,guard={},{},{}
  local rear,x,y=0,0,0
  for key in pairs(cell.members) do
    local r=storage.robots[key]
    if r.type=="gpt" then
      if key==battle.guard then guard=r else infantry[#infantry+1]=r end
    else
      local list=r.type=="claude" and guns or rockets
      list[#list+1]=r
      rear,x,y=rear+1,x+r.entity.position.x,y+r.entity.position.y
    end
  end
  table.sort(infantry,by_number)
  table.sort(guns,by_number)
  table.sort(rockets,by_number)
  table.sort(threats,function(a,b) return a.e.unit_number<b.e.unit_number end)
  local center=rear>0 and {x=x/rear,y=y/rear}
  for _,t in ipairs(threats) do predict(t,board.tracks[t.e.unit_number],center) end
  local field=risks(board)
  local matches=intercept(infantry,threats,board,field)
  local orders={}
  local objective=cell.target
  local nest=objective and objective.valid and objective.type=="unit-spawner" and
    {e=objective,pos=objective.position,intercept=objective.position,heavy=true,nest=true,
      id=objective.unit_number,hp=objective.health,
      closest=math.huge,rear=math.huge,urgency=0}
  local function select(r,role)
    local key,pos=number(r),r.entity.position
    local best,high,can_fire=nil,-math.huge,false
    local function bid(t)
      local d=mobility.range_distance(pos,t.e)
      local inside=d<=balance[r.type].range
      if can_fire and not inside then return end
      if inside and not can_fire then can_fire,high=true,-math.huge end
      local value=score(r,t,board,r==guard,field,pos,d)
      if t==matches[key] then value=value+450 end
      -- 已预计发射的火箭不能让同一台机甲在装填中反复切换目标。
      if r.type=="deepseek" and same(r,t) and tick<(r.salvo_at or 0) then value=value+620 end
      if value>high then best,high=t,value end
    end
    for _,t in ipairs(threats) do bid(t) end
    if nest and mobility.range_distance(r.entity.position,nest.e)<=balance[r.type].range then bid(nest) end
    -- 本组刚好在追远处敌人，邻组又有可打的目标时，单机先开火，不能拖着本组转向。
    local aid=cell.assist and cell.assist[key]
    if not can_fire and aid and not cell.contacts[aid.e.unit_number] then
      best={e=aid.e,pos=aid.e.position,intercept=aid.e.position}
      role="cover"
    end
    if best then
      reserve(board,r,best,tick)
      orders[key]={target=best.e,role=best.nest and "siege" or role,intercept=best.intercept}
    end
  end
  for _,r in ipairs(infantry) do select(r,"intercept") end
  if guard then select(guard,"guard") end
  for _,r in ipairs(rockets) do select(r,"heavy") end
  for _,r in ipairs(guns) do select(r,"suppress") end
  return orders
end

return tactics
