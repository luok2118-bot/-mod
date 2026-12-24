-- 矩形匈牙利算法。第 i 行是一台拦截机甲，每列是一个拦截位置。
-- 所有行同时求解，避免登记靠前的机甲占走别人近在咫尺的目标。
local assignment = {}
function assignment.solve(cost)
  local rows, cols = #cost, #cost[1]
  local u, v, owner, prev = {}, {}, {}, {}
  for j = 0,cols do v[j], owner[j] = 0, 0 end
  for i = 1,rows do
    u[i], owner[0] = 0, i
    local j, used, slack = 0, {}, {}
    repeat
      used[j] = true
      local r, next_j, delta = owner[j], 0, math.huge
      for k = 1,cols do
        if not used[k] then
          local d = cost[r][k]-u[r]-v[k]
          if d < (slack[k] or math.huge) then slack[k],prev[k] = d,j end
          if slack[k] < delta then delta,next_j = slack[k],k end
        end
      end
      for k = 0,cols do
        if used[k] then
          local row = owner[k]
          u[row],v[k] = u[row]+delta,v[k]-delta
        else
          slack[k] = slack[k]-delta
        end
      end
      j = next_j
    until owner[j]==0
    repeat
      local k = prev[j]
      owner[j],j = owner[k],k
    until j==0
  end
  local result = {}
  for j = 1,cols do if owner[j]~=0 then result[owner[j]]=j end end
  return result
end
return assignment
