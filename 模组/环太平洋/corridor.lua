-- 小队的滚动通行图。长途仍由原生寻路器处理；在复杂地段，2 格骨架边用
-- 半格足底逐段验证。D* Lite 从出口反向维护代价，前导移动后复用未受影响的分支。
local navigation=require("navigation")
local corridor={}
local floor,abs,min,max=math.floor,math.abs,math.min,math.max
local R,STEP,INF=16,4,1e12
local W,N=2*R+1,R*STEP
local STRIDE=2*N+5
local directions={{1,0},{0,1},{-1,0},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}}
local function index(x,y) return (y+R)*W+x+R+1 end
local function heuristic(a,b)
  local x,y=abs(a.x-b.x),abs(a.y-b.y)
  return 10*max(x,y)+4*min(x,y)
end
local function less(a,b)
  if a.k~=b.k then return a.k<b.k end
  if a.m~=b.m then return a.m<b.m end
  return a.id<b.id
end
local function key(g,v)
  local m=min(v.g,v.rhs)
  return {k=m+heuristic(g.start,v)+g.km,m=m,id=v.id}
end
local function queue(g,v)
  if v.g==v.rhs then v.pending=nil return end
  local item=key(g,v)
  v.pending=item
  local h=g.heap
  local i=#h+1
  while i>1 do
    local j=floor(i/2)
    if not less(item,h[j]) then break end
    h[i],i=h[j],j
  end
  h[i]=item
end
local function pop(h)
  local last=table.remove(h)
  if #h==0 then return end
  local i=1
  while i*2<=#h do
    local j=i*2
    if h[j+1] and less(h[j+1],h[j]) then j=j+1 end
    if not less(h[j],last) then break end
    h[i],i=h[j],j
  end
  h[i]=last
end
local function update(g,v)
  local rhs,best=v.exit,nil
  for j,other in ipairs(v.adj) do
    local value=v.cost[j]+g.nodes[other].g
    if value<rhs then rhs,best=value,other end
  end
  v.rhs,v.next=rhs,best
  queue(g,v)
end
local function repair(g)
  local h=g.heap
  while h[1] do
    local item=h[1]
    local v=g.nodes[item.id]
    if item==v.pending and not less(item,key(g,g.start)) and g.start.rhs==g.start.g then break end
    pop(h)
    if item==v.pending then
      v.pending=nil
      if less(item,key(g,v)) then
        queue(g,v)
      else
        if v.g>v.rhs then v.g=v.rhs
        else v.g=INF update(g,v) end
        for _,id in ipairs(v.adj) do update(g,g.nodes[id]) end
      end
    end
  end
end
local function create(unit,goal)
  local p=unit.position
  local g={origin={x=floor(p.x*2+.5)/2,y=floor(p.y*2+.5)/2},
    goal=goal,model=unit.name,nodes={},km=0,heap={},revision=0}
  for y=-R,R do
    for x=-R,R do
      local id=index(x,y)
      local v={id=id,x=x,y=y,g=INF,rhs=INF,cost={},adj={},exit=INF,cell=STEP*(x+STRIDE*y)}
      g.nodes[id]=v
      for _,dir in ipairs(directions) do
        local a,b=x+dir[1],y+dir[2]
        if max(abs(a),abs(b))<=R then v.adj[#v.adj+1]=index(a,b) end
      end
    end
  end
  return g
end

-- 同时检查斜角两侧。移动单位的时间冲突由本队通行预约处理，不把车流当永久墙。
local function edge(a,b,solid,clear)
  if solid[a.cell] then return INF end
  local dx,dy=b.x-a.x,(b.y-a.y)*STRIDE
  local cell,margin=a.cell,6
  for _=1,STEP do
    if solid[cell+dx] or solid[cell+dy] or solid[cell+dx+dy] then return INF end
    cell=cell+dx+dy
    margin=min(margin,clear[cell] or 6)
  end
  return (dx*dy==0 and 10 or 14)+max(0,4-margin)*3
end

function corridor.plan(owner,unit,goal)
  local g,p=owner.graph,unit.position
  if not g or g.model~=unit.name or math.abs(goal.x-g.goal.x)+math.abs(goal.y-g.goal.y)>1
    or max(abs(g.origin.x-p.x),abs(g.origin.y-p.y))>20 then
    g=create(unit,goal)
    owner.graph=g
  end
  local start=g.nodes[index(floor((p.x-g.origin.x)/2+.5),floor((p.y-g.origin.y)/2+.5))]
  if g.start then g.km=g.km+heuristic(g.start,start) end
  g.start=start
  local solid,_,clear=navigation.terrain(unit,g.origin,N,STRIDE,nil,true)
  local x,y=goal.x-g.origin.x,goal.y-g.origin.y
  local outside=max(abs(x),abs(y))>R*2
  local changed=0
  for _,v in ipairs(g.nodes) do
    local dx,dy=x-2*v.x,y-2*v.y
    local d=math.sqrt(dx*dx+dy*dy)
    local exit=INF
    if not solid[v.cell] then
      if outside and max(abs(v.x),abs(v.y))==R then exit=floor(d*5)
      elseif not outside and d<=3 then exit=0 end
    end
    local dirty=v.exit~=exit
    v.exit=exit
    for j,id in ipairs(v.adj) do
      local cost=edge(v,g.nodes[id],solid,clear)
      if cost~=v.cost[j] then dirty=true v.cost[j]=cost end
    end
    if dirty then update(g,v) changed=changed+1 end
  end
  if changed>0 then g.revision=g.revision+1 end
  g.changed=changed
  repair(g)
  if start.g>=INF or not start.next then return end
  local v,points=start,{}
  while v.next do
    local b=g.nodes[v.next]
    if b.g>=v.g then return end
    local c=b.next and g.nodes[b.next]
    if not c or (b.x-v.x~=c.x-b.x or b.y-v.y~=c.y-b.y) then
      points[#points+1]={x=g.origin.x+2*b.x,y=g.origin.y+2*b.y}
    end
    v=b
  end
  return points,start.g
end

return corridor
